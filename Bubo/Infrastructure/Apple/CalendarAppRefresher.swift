import AppKit
import os

private let calendarRefreshLogger = Logger(subsystem: "com.avpv.Bubo", category: "CalendarAppRefresh")

/// Makes macOS fetch the latest events from the calendar servers — the
/// thing the user otherwise does by opening Calendar and refreshing.
///
/// EventKit gives an app no way to force that fetch:
/// `refreshSourcesIfNecessary()` is a polite request the system is free
/// to skip, and for some server accounts it effectively always does, so
/// the local database only catches up once Calendar itself runs. This
/// asks Calendar to do its own refresh («reload calendars», the scripted
/// form of View ▸ Refresh Calendars). If Calendar isn't running it is
/// started hidden, without taking focus, and quit again afterwards —
/// unless the user has brought it forward in the meantime.
///
/// User-initiated only (the Sync button): launching another app on a
/// timer would be rude. The first use shows macOS's one-time «Bubo wants
/// to control Calendar» consent; if it is declined, the request simply
/// does nothing and the ordinary EventKit sync still runs.
final class CalendarAppRefresher {
    static let shared = CalendarAppRefresher()

    private static let calendarBundleId = "com.apple.iCal"
    /// How long a Calendar we started is left alone to finish talking
    /// to the servers before it is quit again.
    private static let settleSeconds: TimeInterval = 45

    /// Main-thread only.
    private var inFlight = false

    private init() {}

    /// Ask Calendar to refresh from its servers. Returns immediately;
    /// new data arrives through the usual `EKEventStoreChanged` push.
    /// Call on the main thread.
    func reloadFromServers() {
        guard !inFlight else { return }
        inFlight = true

        let running = NSRunningApplication
            .runningApplications(withBundleIdentifier: Self.calendarBundleId)
        if !running.isEmpty {
            runReloadScript { [weak self] in self?.inFlight = false }
            return
        }

        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: Self.calendarBundleId
        ) else {
            calendarRefreshLogger.warning("calendar_app_not_found")
            inFlight = false
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let app, error == nil else {
                    calendarRefreshLogger.warning("calendar_launch_failed")
                    self.inFlight = false
                    return
                }
                self.runReloadScript {
                    // Give the refresh time to complete, then put things
                    // back the way they were: quit the Calendar we
                    // started, but only if it is still tucked away.
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleSeconds) {
                        if app.isHidden, !app.isActive, !app.isTerminated {
                            app.terminate()
                        }
                        self.inFlight = false
                    }
                }
            }
        }
    }

    /// Run the one-line script out of process so a slow Calendar or the
    /// consent prompt never blocks Bubo's main thread. `completion` runs
    /// on the main thread.
    private func runReloadScript(completion: @escaping () -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e",
            "tell application id \"\(Self.calendarBundleId)\" to reload calendars",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            if status == 0 {
                calendarRefreshLogger.info("calendar_reload_requested")
            } else {
                // Typically: the user declined the consent prompt.
                calendarRefreshLogger.warning("calendar_reload_failed status=\(status)")
            }
            DispatchQueue.main.async(execute: completion)
        }
        do {
            try process.run()
        } catch {
            calendarRefreshLogger.warning("calendar_reload_not_started")
            DispatchQueue.main.async(execute: completion)
        }
    }
}
