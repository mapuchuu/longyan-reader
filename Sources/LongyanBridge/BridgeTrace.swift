import Foundation
import LongyanCore

// The trace (LongyanCore/Trace.swift) for apps on the bridge: a local count of lookups and of
// the eye, never the text. The lookup hooks are in Bridge.swift; these are what only the app
// knows. Until ly_trace_start is called nothing is written, so tools that drive the bridge
// (bridge-check, --show) leave no files.

/// The app a lookup's text is in, as the app last named it.
@MainActor private var traceApp = TraceLine.AppID.none
/// False while lookup history is off: nothing is counted then.
@MainActor private var traceOn = true

/// Turns the trace on, writing lookups.jsonl and counts.json in `folder`
/// (%LOCALAPPDATA%\LongyanReader\Trace). Call once, after ly_start.
@_cdecl("ly_trace_start")
public func ly_trace_start(_ folder: UnsafePointer<CChar>) {
    let url = URL(fileURLWithPath: String(cString: folder), isDirectory: true)
    Task { @MainActor in
        Trace.currentApp = { traceApp }
        Trace.paused = { !traceOn }
        Trace.start(in: url)
    }
}

/// The app the next lookups read from: its exe name (msedge), which keeps only ASCII letters,
/// digits, dots, hyphens and underscores. Pass "" when it isn't known.
@_cdecl("ly_trace_app")
public func ly_trace_app(_ exe: UnsafePointer<CChar>) {
    let id = TraceLine.AppID(String(cString: exe))
    Task { @MainActor in traceApp = id }
}

/// Whether to count at all: 0 while lookup history is off. Call before ly_count and ly_trace_app.
@_cdecl("ly_trace_on")
public func ly_trace_on(_ on: Int32) {
    Task { @MainActor in traceOn = on != 0 }
}

/// An eye event: "eyeShown", "eyeShownUnreadable" (shown for a selection the app wouldn't
/// share), "eyeClicked", "eyeHidden" (gone without a click). Other names count nothing.
@_cdecl("ly_count")
public func ly_count(_ name: UnsafePointer<CChar>) {
    let name = String(cString: name)
    Task { @MainActor in Trace.event(name) }
}

/// Deletes the trace's files, with Clear History.
@_cdecl("ly_trace_clear")
public func ly_trace_clear() {
    Task { @MainActor in Trace.clear() }
}
