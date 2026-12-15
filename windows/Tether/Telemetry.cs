using System.Reflection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenTelemetry.Exporter;
using OpenTelemetry.Logs;
using OpenTelemetry.Resources;

namespace Tether;

/// <summary>
/// OpenTelemetry logs exported over OTLP/HTTP to the willsawyerrrr.dev telemetry relay, which
/// forwards them to Grafana Cloud. Until <see cref="Start"/> runs, and when the
/// <c>TETHER_TELEMETRY_ENDPOINT</c> environment variable is set but empty, loggers are no-ops.
/// </summary>
internal static class Telemetry
{
    private const string DefaultEndpoint = "https://telemetry.willsawyerrrr.dev";

    private static ILoggerFactory _factory = NullLoggerFactory.Instance;

    /// <summary>Starts exporting logs as <c>service.namespace=tether</c>, <c>service.name=windows</c>.</summary>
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
        _factory = LoggerFactory.Create(builder => builder.AddOpenTelemetry(options =>
        {
            options.IncludeFormattedMessage = true;
            options.SetResourceBuilder(ResourceBuilder.CreateEmpty()
                .AddService("windows", serviceNamespace: "tether", serviceVersion: version)
                .AddAttributes([
                    new("deployment.environment", environment),
                    new("os.version", Environment.OSVersion.Version.ToString()),
                ]));
            options.AddOtlpExporter(exporter =>
            {
                exporter.Endpoint = new Uri($"{endpoint.TrimEnd('/')}/v1/logs");
                exporter.Protocol = OtlpExportProtocol.HttpProtobuf;
            });
        }));
    }

    public static ILogger CreateLogger<T>() => _factory.CreateLogger<T>();

    /// <summary>Exports every queued log record, blocking until done or timed out, and stops exporting.</summary>
    public static void Shutdown()
    {
        var factory = _factory;
        _factory = NullLoggerFactory.Instance;
        factory.Dispose();
    }
}
