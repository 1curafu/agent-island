/// Whether anybody can see the screen, from what the system says about the session.
public enum SessionState {
    /// - Parameter session: `CGSessionCopyCurrentDictionary`; `nil` when there is none, and then nobody is there to look
    /// - Parameter saverIsRunning: asked only when the session does not decide, because macOS writes every question into its log
    public static func isAway(session: [String: Any]?, displayIsAsleep: Bool, saverIsRunning: @autoclosure () -> Bool) -> Bool {
        guard let session else { return true }
        // The first key is only there while the screen is locked. The second is false while another user is in front.
        return displayIsAsleep || session["CGSSessionScreenIsLocked"] as? Bool == true || session["kCGSSessionOnConsoleKey"] as? Bool == false || saverIsRunning()
    }
}
