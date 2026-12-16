import Foundation
import OpenTelemetryApi

/// What set off a user action, or Tether's own action on a managed directory.
enum ActionTrigger: String, Sendable {
    /// The user, from the window or menu bar.
    case ui
    /// The user, through `tetherctl`.
    case cli
    /// Tether itself: starting saved directories at launch, or restarting an exited server.
    case automatic
}

/// How an action turned out.
enum ActionOutcome {
    case succeeded
    /// Nothing to do, e.g. adding a directory that's already added.
    case skipped
    /// The user dismissed a dialog without choosing anything.
    case cancelled
    case failed(any Error)
}

/// Why a `tetherctl` request couldn't be carried out.
enum DirectoryActionError: Error {
    case notADirectory
    case notAdded
}

/// Traces user actions, and Tether's own actions on managed directories.
enum UserAction {
    /// Runs `operation` in a `directory.<action>` span; see `trace(_:trigger:attributes:_:)`.
    static func traceDirectory(
        _ action: String, trigger: ActionTrigger, attributes: Log.Attributes = [:],
        _ operation: () -> ActionOutcome
    ) {
        trace("directory.\(action)", trigger: trigger, attributes: attributes, operation)
    }

    /// Runs `operation` in a span named `name` recording `trigger` and the outcome as
    /// `tether.trigger` and `tether.outcome`, with error status on failure.
    ///
    /// Never pass directory paths or names in `attributes`.
    static func trace(
        _ name: String, trigger: ActionTrigger = .ui, attributes: Log.Attributes = [:],
        _ operation: () -> ActionOutcome
    ) {
        var attributes = attributes
        attributes["tether.trigger"] = .string(trigger.rawValue)
        Telemetry.withSpan(name, attributes: attributes) { span in
            record(operation(), on: span)
        }
    }

    /// Sets `tether.outcome` on `span`, recording the error and error status on failure.
    static func record(_ outcome: ActionOutcome, on span: any Span) {
        switch outcome {
        case .succeeded:
            span.setAttribute(key: "tether.outcome", value: "succeeded")
        case .skipped:
            span.setAttribute(key: "tether.outcome", value: "skipped")
        case .cancelled:
            span.setAttribute(key: "tether.outcome", value: "cancelled")
        case .failed(let error):
            span.setAttribute(key: "tether.outcome", value: "failed")
            span.setAttribute(key: "error.type", value: String(reflecting: type(of: error)))
            Telemetry.record(error, on: span)
        }
    }
}
