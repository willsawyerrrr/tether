using Microsoft.Extensions.Logging;

namespace Tether;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        Telemetry.Start();
        var log = Telemetry.CreateLogger<TrayApplicationContext>();
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            log.LogCritical(e.ExceptionObject as Exception, "Unhandled exception");
            Telemetry.Shutdown();
        };

        try
        {
            ApplicationConfiguration.Initialize();
            Application.Run(new TrayApplicationContext());
        }
        finally
        {
            Telemetry.Shutdown();
        }
    }
}
