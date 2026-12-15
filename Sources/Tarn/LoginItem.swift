import ServiceManagement

/// Open at Login, kept in step with what the person chose in the panel.
enum LoginItem {
    /// Returns what went wrong, in words for the panel.
    static func apply(_ enabled: Bool) -> String? {
        // Only the installed app can be a login item: not a bare executable, nor a test run.
        guard Bundle.main.bundleIdentifier == "com.ybz.tarn",
              ProcessInfo.processInfo.environment["TARN_HOME"] == nil else { return nil }
        let service = SMAppService.mainApp
        do {
            if enabled, service.status != .enabled { try service.register() }
            if !enabled, service.status == .enabled { try service.unregister() }
        } catch {
            // Turned off in System Settings: registering again fails, and the next lines say what to do.
            if service.status != .requiresApproval { return "Couldn't change Open at Login: \(error.localizedDescription)" }
        }
        return enabled && service.status == .requiresApproval
            ? "Allow Tarn in System Settings › General › Login Items" : nil
    }
}
