# Tether (Windows)

Native Windows system tray app for managing `claude remote-control` server
sessions, one per directory. Built with WinForms
(`System.Windows.Forms.NotifyIcon`) targeting `net10.0-windows`. There's no
main window — everything happens through the tray icon's context menu.

## Requirements

- Windows, with the .NET 10 SDK and the "Windows Desktop" (WinForms) workload.
- The `claude` CLI on `PATH`, logged in, with a Claude subscription.
- Each directory you manage must already have had its Claude Code workspace
  trust dialog accepted (run `claude` in it once, interactively, first).

## Build & run

From `windows/Tether/`:

```
dotnet run
```

or open the `windows/Tether/` folder directly in Visual Studio
(File → Open → Folder) and run/debug from there — no `.sln` is needed.

## Testing

From `windows/Tether.Tests/`:

```
dotnet test
```

The xUnit project covers the pure helpers (`AnsiStripper`, `WslPath`) and
`RemoteControlSession` (with a stand-in `claude.cmd`), and runs in CI.

## Usage

- Left- or right-click the tray icon for the context menu.
- **Add Directory...** opens a folder picker; the directory is added to the
  list (stopped) and persisted.
- Each directory is a submenu showing its status (Stopped / Connecting /
  Ready / Error) with **Start**/**Stop**, **Copy Join URL** (once Ready), and
  **Remove**.
- **Quit** leaves running servers running.

The directory list persists across restarts at
`%APPDATA%\Tether\directories.json`, along with each running
server's process id and join URL. A server still running on the next launch
keeps its join URL and is not started again; if it hadn't reported one yet,
it's marked running and can only be stopped. Servers are never auto-started
on launch.

## Telemetry

`Telemetry.cs` exports `Microsoft.Extensions.Logging` logs and `ActivitySource`
spans over OTLP/HTTP protobuf as `service.namespace=tether`,
`service.name=windows` to the telemetry relay
(`https://telemetry.willsawyerrrr.dev/v1/logs` and `/v1/traces`), which forwards
them to Grafana Cloud; the app holds no credentials. Every tray-menu action runs
in a span (`Telemetry.Trace`): `directory.add` (including a cancelled folder
dialog), `directory.start`, `directory.stop` (with `tether.server.detached` for a
server left running by an earlier launch), `directory.remove`,
`directory.copy_join_url` and `app.quit`. Each records `tether.trigger` (`ui`)
and `tether.outcome` (`succeeded`, `skipped`, `cancelled` or `failed`, with
error status and `error.type`); adding or removing nests the start or stop span.
It logs launch, server launch
failures, readiness, failures and exits, stopping a leftover server,
persistence errors and unhandled exceptions; never directory paths or server
output. Records are flushed when the app exits. Set `TETHER_TELEMETRY_ENDPOINT`
to another relay's base URL to override it, or to an empty string to turn
export off. View the logs in Grafana's Explore → Loki
(`{service_namespace="tether", service_name="windows"}`) and the spans in Tempo
(`{resource.service.namespace="tether" && resource.service.name="windows"}`).
