import Foundation
import notify

/// Darwin notifications between the agent and the panel: no polling, no payload. The receiver
/// re-reads the file the signal is about.
public enum Signal: String, Sendable {
    /// `state.json` or `library.json` changed.
    case changed = "com.ybz.tarn.changed"
    /// `status.json` changed.
    case status = "com.ybz.tarn.status"

    public func post() { notify_post(rawValue) }

    /// Calls `handler` on the main queue after each post (posts close together may arrive once).
    /// Keep the token; `cancel(_:)` stops it.
    public func observe(_ handler: @escaping () -> Void) -> Int32 {
        var token: Int32 = 0
        notify_register_dispatch(rawValue, &token, .main) { _ in handler() }
        return token
    }

    public static func cancel(_ token: Int32) { notify_cancel(token) }
}
