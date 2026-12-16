using System.Diagnostics;
using System.Reflection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenTelemetry;
using OpenTelemetry.Exporter;
using OpenTelemetry.Logs;
using OpenTelemetry.Resources;
using OpenTelemetry.Trace;

namespace Tether;

/// <summary>
/// OpenTelemetry logs and traces exported over OTLP/HTTP to the willsawyerrrr.dev telemetry relay,
/// which forwards them to Grafana Cloud. Until <see cref="Start"/> runs, and when the
/// <c>TETHER_TELEMETRY_ENDPOINT</c> environment variable is set but empty, loggers and spans are
/// no-ops.
/// </summary>
internal static class Telemetry
{
    private const string DefaultEndpoint = "https://telemetry.willsawyerrrr.dev";

    /// <summary>The source of every span Tether starts.</summary>
    public static readonly ActivitySource Source = new("Tether");

    private static ILoggerFactory _factory = NullLoggerFactory.Instance;
    private static TracerProvider? _tracerProvider;

    /// <summary>Starts exporting logs and traces as <c>service.namespace=tether</c>, <c>service.name=windows</c>.</summary>
    public static void Start()
    {
        var endpoint = Environment.GetEnvironmentVariable("TETHER_TELEMETRY_ENDPOINT") ?? DefaultEndpoint;
        if (string.IsNullOrWhiteSpace(endpoint))
        {
            return;
        }

        var version = typeof(Telemetry).Assembly
            .GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "0.0.0";
#if DEBUG
        const string environment = "development";
#else
        const string environment = "production";
#endif
        ResourceBuilder Resource() => ResourceBuilder.CreateEmpty()
            .AddService("windows", serviceNamespace: "tether", serviceVersion: version)
            .AddAttributes([
                new("deployment.environment", environment),
                new("os.version", Environment.OSVersion.Version.ToString()),
            ]);
        void Configure(OtlpExporterOptions exporter, string signal)
        {
            exporter.Endpoint = new Uri($"{endpoint.TrimEnd('/')}/v1/{signal}");
            exporter.Protocol = OtlpExportProtocol.HttpProtobuf;
        }

        _factory = LoggerFactory.Create(builder => builder.AddOpenTelemetry(options =>
        {
            options.IncludeFormattedMessage = true;
            options.SetResourceBuilder(Resource());
            options.AddOtlpExporter(exporter => Configure(exporter, "logs"));
        }));
        _tracerProvider = Sdk.CreateTracerProviderBuilder()
            .SetResourceBuilder(Resource())
            .AddSource(Source.Name)
            .AddOtlpExporter(exporter => Configure(exporter, "traces"))
            .Build();
    }

    public static ILogger CreateLogger<T>() => _factory.CreateLogger<T>();

    /// <summary>
    /// Runs <paramref name="action"/> in an internal span named <paramref name="name"/>, recording
    /// <c>tether.trigger</c> and the returned outcome as <c>tether.outcome</c>, with error status
    /// when it's <see cref="ActionOutcome.Failed"/>. A thrown exception is recorded with
    /// <see cref="RecordFailure"/> and rethrown. Never pass directory paths or names in
    /// <paramref name="attributes"/>.
    /// </summary>
    public static void Trace(string name, Func<Activity?, ActionOutcome> action, params (string Key, object? Value)[] attributes)
    {
        using var activity = Source.StartActivity(name, ActivityKind.Internal);
        activity?.SetTag("tether.trigger", "ui");
        foreach (var (key, value) in attributes)
        {
            activity?.SetTag(key, value);
        }

        ActionOutcome outcome;
        try
        {
            outcome = action(activity);
        }
        catch (Exception ex)
        {
            RecordFailure(activity, ex);
            throw;
        }

        activity?.SetTag("tether.outcome", outcome.ToString().ToLowerInvariant());
        if (outcome == ActionOutcome.Failed && activity?.Status != ActivityStatusCode.Error)
        {
            activity?.SetStatus(ActivityStatusCode.Error);
        }
    }

    /// <summary>Records <paramref name="ex"/> on <paramref name="activity"/> and sets its error status.</summary>
    public static void RecordFailure(Activity? activity, Exception ex)
    {
        activity?.SetTag("tether.outcome", "failed");
        activity?.SetTag("error.type", ex.GetType().FullName);
        activity?.AddException(ex);
        activity?.SetStatus(ActivityStatusCode.Error, ex.Message);
    }

    /// <summary>
    /// Exports every queued log record and span, blocking until done or timed out, and stops
    /// exporting.
    /// </summary>
    public static void Shutdown()
    {
        var tracerProvider = _tracerProvider;
        _tracerProvider = null;
        tracerProvider?.Dispose();
        var factory = _factory;
        _factory = NullLoggerFactory.Instance;
        factory.Dispose();
    }
}

/// <summary>How a user action turned out, recorded as <c>tether.outcome</c> on its span.</summary>
internal enum ActionOutcome
{
    Succeeded,

    /// <summary>Nothing to do, e.g. adding a directory that's already added.</summary>
    Skipped,

    /// <summary>The user dismissed a dialog without choosing anything.</summary>
    Cancelled,

    Failed,
}
