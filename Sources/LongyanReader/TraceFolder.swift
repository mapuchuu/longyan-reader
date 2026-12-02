import AppKit
import LongyanCore

/// The Mac's side of the trace (LongyanCore/Trace.swift): where its two files go, and which
/// app a lookup's text was in.
@MainActor
enum TraceFolder {
    /// ~/Library/Application Support/LongyanReader/Trace: beside History, not in it, and not in
    /// Logs, which is where diagnostics go and what people attach to reports.
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LongyanReader/Trace", isDirectory: true)
    }

    /// The last app in front that wasn't this one: a service call brings this app forward.
    private static var lastOther: String?

    /// Turns the trace on for the running app. Command-line modes never call this, so they
    /// write nothing. `-trace off` (or the same in defaults) leaves it off.
    static func start() {
        guard UserDefaults.standard.string(forKey: "trace") != "off" else { return }
        let own = Bundle.main.bundleIdentifier
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if let id, id != own { lastOther = id } }
        }
        // The app's identifier, never its window's title. Left out with lookup history off:
        // off means no record of where you read.
        Trace.currentApp = {
            guard Log.keep != .off else { return nil }
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            return TraceLine.AppID((front == own ? lastOther : front) ?? "")
        }
        Trace.paused = { Log.paused }
        Trace.start(in: url)
    }
}
