import AppKit
import ApplicationServices
import LongyanCore

/// `--read-app <bundle id> [eye|hotkey] [x,y] [--show-text]`: a developer's look at what the
/// real reader gets from a running app. It makes the read the eye or the shortcut makes (the
/// chain, with its second pass), then `LookupPlan.make` on what came, and prints how it went:
/// source, context, steps, tries, Accessibility calls, time, the eye policy's verdict, the plan.
///
/// The app is read as if it were in front, whether or not it is. The point is where the mouse
/// let go (the eye) or rests (the shortcut), in CoreGraphics space; without one, the eye has
/// none and the shortcut takes the pointer's place now. Nothing is copied: where the app would
/// fall back to ⌘C, it says so. Only lengths are printed, unless `--show-text`. The program
/// running it (the terminal) needs the Accessibility permission.
@MainActor
enum ReadApp {
    static func run(_ args: [String]) async throws {
        let showText = args.contains("--show-text"), fromWebArea = args.contains("--from-web-area")
        let rest = args.dropFirst(2).filter { !$0.hasPrefix("--") }
        guard let bundleID = rest.first else { print("usage: --read-app <bundle id> [eye|hotkey] [x,y] [--show-text]"); return }
        let trigger: ReadOrigin.Trigger = rest.contains("hotkey") ? .hotkey : .eye
        var point: CGPoint? = rest.compactMap { arg -> CGPoint? in
            let xy = arg.split(separator: ",").compactMap { Double($0) }
            return xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : nil
        }.first
        if point == nil, trigger == .hotkey { point = AppDelegate.mouseInCGSpace() }
        guard AXIsProcessTrusted() else { print("read-app: this program has no Accessibility permission"); return }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { print("read-app: \(bundleID) isn't running"); return }
        let dict = try CEDict.load()

        // A browser in the background keeps its focus on the window, not the page, so the chain
        // would never reach the page. `--from-web-area` starts the read at the focused window's
        // page instead, standing in for the focus the page has when the browser is in front.
        var start: AXUIElement?
        if fromWebArea {
            SelectionReader.prepare(app)
            start = webArea(in: app)
            guard start != nil else { print("read-app: no web page in the focused window"); return }
        }
        let q = ReadQuery(app: app, trigger: trigger, point: point, start: start)
        let began = DispatchTime.now().uptimeNanoseconds
        // As the app reads it, with this app taken as the one in front.
        let report = await SelectionReader.readRetrying(q, front: { app })
        let wall = Int((DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
        let notes = SelectionReader.trace + (trigger == .hotkey ? TextCapture.trace : [])

        var out: [String] = []
        out.append("app: \(bundleID) | trigger \(trigger.rawValue) | point " + (point.map { "\(Int($0.x)),\(Int($0.y))" } ?? "none")
                   + (fromWebArea ? " | started at the page, not the focus" : ""))
        out.append("steps: " + report.steps.map { $0.source.rawValue + ":" + ($0.miss?.rawValue ?? "found") }.joined(separator: " "))
        out.append("tries \(report.tries) | calls \(report.calls) | read \(report.readMs) ms | wall \(wall) ms"
                   + (report.tries > 1 ? " (incl. 250 ms wait)" : "") + (report.overBudget ? " | OVER BUDGET" : "")
                   + " | focused \(report.focusedRole ?? "none")")
        out.append("notes: " + notes.map { $0.hasPrefix("bounds dropped") ? "bounds dropped" : $0 }.joined(separator: " | "))

        if let s = report.selection {
            out.append("source \(s.origin.source.rawValue) | context \(s.origin.context.rawValue) | selection \(s.range.count) of \(s.passage.count) chars at \(s.range.lowerBound)"
                       + " | bounds \(s.bounds == nil ? "none" : "yes") | chinese \(s.hasChinese ? "yes" : "no")")
            if showText {
                out.append("selected: " + s.text.debugDescription)
                out.append("passage: " + String(s.passage).debugDescription)
                // The same read as an input line for `--edge`, to see the card it opens.
                let marked = String(s.passage[..<s.range.lowerBound]) + "【" + s.text + "】" + String(s.passage[s.range.upperBound...])
                if let json = try? JSONSerialization.data(withJSONObject: ["p": marked, "src": s.origin.source.rawValue]), let line = String(data: json, encoding: .utf8) {
                    out.append("edge: " + line)
                }
            }
            // What the app does next: the eye offers itself only for text worth a card, then
            // its click opens the plan; the shortcut opens the plan at once.
            let worth = LookupPlan.worth(s)
            if trigger == .eye {
                let near = point.flatMap { p in s.bounds.map { $0.insetBy(dx: -160, dy: -160).contains(p) } }
                out.append("eye: " + (worth == nil ? "shown" : "not shown (\(worth!.rawValue))")
                           + (near == false ? ", bounds far from the point: placed by the pointer" : ""))
            }
            out.append(plan(s, dict: dict, showText: showText))
        } else if report.superseded {
            out.append("superseded: input came before the second pass")
        } else if report.nothingSelected {
            out.append("nothing selected: " + (trigger == .eye ? "no eye" : "the shortcut would copy (⌘C), not sent here"))
        } else {
            let copyOK = SelectionReader.copyAllowed(in: app)
            if trigger == .eye {
                let before = AXSession.callsMade, t = DispatchTime.now().uptimeNanoseconds
                let learned = EyePolicy.givesTextByCopying(bundleID, learned: [])
                let offer = SelectionReader.offersEye(report, at: point, in: app, gaveChineseByCopy: learned)
                let ms = Int((DispatchTime.now().uptimeNanoseconds - t) / 1_000_000)
                out.append("unreadable | eye policy: " + (offer ? "eye shown (its click would copy)" : "no eye")
                           + " | policy cost \(AXSession.callsMade - before) calls, \(ms) ms | "
                           + SelectionReader.trace.filter { $0.hasPrefix("eye:") }.joined(separator: " "))
            } else {
                out.append("unreadable | the shortcut would " + (copyOK ? "copy (⌘C), not sent here" : "refuse to copy: \"can't be read\""))
            }
        }
        print(out.joined(separator: "\n"))
    }

    /// The first page (AXWebArea) in the app's focused window, breadth first.
    private static func webArea(in app: NSRunningApplication) -> AXUIElement? {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1)
        var queue: [AXUIElement] = (SelectionReader.attribute(element, kAXFocusedWindowAttribute) as AXUIElement?).map { [$0] } ?? []
        var seen = 0
        while seen < queue.count, seen < 3000 {
            let e = queue[seen]
            seen += 1
            if (SelectionReader.attribute(e, kAXRoleAttribute) as String?) == "AXWebArea" { return e }
            queue += (SelectionReader.attribute(e, kAXChildrenAttribute) as [AXUIElement]?) ?? []
        }
        return nil
    }

    /// The plan, as lengths: what card would open, and why.
    private static func plan(_ s: Selection, dict: CEDict, showText: Bool) -> String {
        let clean = LookupPlan.cleaned(s, dict: dict)
        let changed = clean.passage != s.passage ? " | cleaned passage \(s.passage.count)→\(clean.passage.count)" : ""
        let made = LookupPlan.make(s, dict: dict)
        let kind = "kind \(made.kind?.rawValue ?? clean.origin.kind.rawValue)" + (made.inTitleMarks ? " (in title marks)" : "")
        switch made {
        case .word(let c, let origin):
            let why = origin.context == .block ? "with its sentence" : origin.context == .whole ? "the word is all the text" : "no sentence: word only"
            return "plan: word (\(why)) | word \(c.word.count) chars, sentence \(c.sentence.count) chars | \(kind)\(changed)"
                + (showText ? "\n  word: \(c.word.debugDescription)\n  sentence: \(c.sentence.debugDescription)" : "")
        case .phrase(let p):
            return "plan: phrase (more than one word) | \(p.range.count) of \(p.passage.count) chars | \(kind)\(changed)"
                + (showText ? "\n  phrase: \(p.text.debugDescription)" : "")
        case .refused(let why):
            return "plan: refused (\(why.rawValue)) | \(kind)\(changed)"
        }
    }
}
