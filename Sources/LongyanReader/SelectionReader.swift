import AppKit
import ApplicationServices
import Carbon.HIToolbox
import LongyanCore
import PDFKit

/// What a read is for.
struct ReadQuery {
    /// The app to read; nil for the one in front.
    var app: NSRunningApplication? = nil
    var trigger: ReadOrigin.Trigger
    /// Where the mouse let go (the eye) or the pointer is (the shortcut), in CG space. The
    /// shortcut's word-under-the-pointer sources read there, and a position is tested against it.
    var point: CGPoint? = nil
    /// Services: the text the system handed over. A selection that isn't this text is passed.
    var wanted: String? = nil
    /// Read from this element instead of the focused one (the read check, ReadCheck.swift).
    var start: AXUIElement? = nil
    /// Go by this bundle identifier instead of the app's own (the read check, which is neither
    /// Preview nor a Chromium browser).
    var appID: String? = nil
}

/// A source's answer: the text, or why the chain should ask the next source.
enum ReadOutcome { case found(Selection), next(ReadMiss) }

/// One way of getting text from an app. `SelectionReader.read` asks them in order.
protocol TextSource {
    var id: ReadOrigin.Source { get }
    func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome
}

/// What a read gave: the text if a source found it, and every source asked on the way.
struct ReadReport {
    /// The text, its origin carrying `steps`, `tries` and `readMs`. Nil when no source found any.
    let selection: Selection?
    let steps: [ReadStep]
    /// Passes down the chain: 1, or 2 after `readRetrying`'s second.
    let tries: Int
    /// Time spent reading, both passes together (the wait between them is not reading).
    let readMs: Int
    /// Accessibility calls made, both passes together; each pass is held to `AXSession.callBudget`.
    let calls: Int
    /// The focused element's role; nil when the app named none.
    let focusedRole: String?

    /// Nothing is selected: a source reached a text element and it said "empty".
    var nothingSelected: Bool { selection == nil && steps.contains { $0.miss == .emptySelection } }
    /// The app didn't answer in time: it isn't asked anything more about this selection.
    var unanswered: Bool { steps.contains { $0.miss == .timeout } }
    var overBudget: Bool { calls > AXSession.callBudget * tries || readMs > AXSession.msBudget * tries }

    /// A second pass was due and the user pressed, typed or scrolled first: the eye has nothing
    /// to offer for a selection they have left.
    var superseded = false

    /// Whether a second pass a moment later could do better: this one found no text, or the
    /// selection with nothing around it (and Chinese in it: other text gets no card), and a
    /// source passed for a reason that may not last (`ReadMiss.retryable`: no focus yet, the
    /// app busy, the text around a range not ready). For the eye, an empty selection with
    /// nothing found is one too: after a drag it is an app that hasn't set its selection yet.
    /// Not when the pass ended on its call count: the same elements would cost the same again.
    func worthAnotherPass(for trigger: ReadOrigin.Trigger) -> Bool {
        (selection.map { $0.origin.context == .none && $0.hasChinese } ?? true) && calls < AXSession.callBudget
            && steps.contains { $0.miss?.retryable == true || (trigger == .eye && selection == nil && $0.miss == .emptySelection) }
    }

    /// How much text came: none, the selection alone, or the selection with text around it.
    var richness: Int { selection.map { $0.origin.context == .none ? 1 : 2 } ?? 0 }

    /// The same read with its text replaced (the eye drops a position it doesn't trust).
    func with(_ selection: Selection?) -> ReadReport {
        ReadReport(selection: selection, steps: steps, tries: tries, readMs: readMs, calls: calls, focusedRole: focusedRole, superseded: superseded)
    }

    /// This pass and the one after it as one read: every step of both, in order, and the
    /// better text (the one with more around it; this pass's when the second is no better).
    func followed(by second: ReadReport) -> ReadReport {
        let steps = self.steps + second.steps, ms = readMs + second.readMs
        var best = second.richness > richness ? second.selection : selection
        if let s = best {
            var origin = s.origin
            origin.steps = steps; origin.tries = 2; origin.readMs = ms
            best = Selection(passage: s.passage, range: s.range, bounds: s.bounds, origin: origin)
        }
        return ReadReport(selection: best, steps: steps, tries: 2, readMs: ms, calls: calls + second.calls,
                          focusedRole: second.focusedRole ?? focusedRole)
    }
    /// For a log line: "focused:noRange selectedOnly:found, 9 calls, 4 ms".
    var summary: String {
        steps.map { $0.source.rawValue + ":" + ($0.miss?.rawValue ?? "found") }.joined(separator: " ")
            + ", \(calls) calls, \(readMs) ms" + (overBudget ? " (over the budget)" : "")
    }
}

/// One pass down the chain: what several sources need (the app and its focused element), the
/// steps so far, and the cost so far.
final class AXSession {
    /// What a pass may cost: mouse-up happens constantly, in every app, and the read is on the
    /// main thread. Past either number the chain asks no further source that costs more than a
    /// call (`spent`). A question the app doesn't answer within `answerTimeout` ends the pass
    /// where it is (`unanswered`). The focused element's own reads are not cut short by the
    /// count: they are what every read made before there was a budget, and a text view deep in
    /// its window needs them.
    static let callBudget = 40, msBudget = 150
    /// How long one question may wait, on the main thread, for an app that is busy. Set for
    /// the whole process at each pass: a timeout set on the app's element covers only questions
    /// put to that element (measured between two processes: the others waited the process's
    /// own, 1.5 s unless set). A process asking itself is never timed out, which is why the
    /// read check's busy app is a second process.
    static let answerTimeout: Float = 0.3
    /// Accessibility calls the readers have made since launch; a session counts from where it began.
    static var callsMade = 0
    static func count(_ n: Int = 1) { callsMade += n }
    /// Calls that got no answer in time since launch.
    static var callsUnanswered = 0
    /// Every call's result comes through here.
    @discardableResult static func answered(_ error: AXError) -> AXError {
        if error == .cannotComplete { callsUnanswered += 1 }
        return error
    }

    let app: NSRunningApplication?
    /// The app's bundle identifier, or the one the query said to go by.
    let appID: String?
    let focused: AXUIElement?
    let focusedRole: String?
    /// Why there is no focused element to read from: the app named none, or didn't answer.
    let noFocus: ReadMiss
    private(set) var steps: [ReadStep] = []
    private let began = DispatchTime.now().uptimeNanoseconds
    private let callsBefore = AXSession.callsMade
    private let unansweredBefore = AXSession.callsUnanswered

    var calls: Int { Self.callsMade - callsBefore }
    var ms: Int { Int((DispatchTime.now().uptimeNanoseconds - began) / 1_000_000) }
    /// Questions this pass that the app didn't answer in time.
    var unanswered: Int { Self.callsUnanswered - unansweredBefore }
    /// The app isn't answering, or the pass has used its time: no more questions at all.
    var outOfTime: Bool { unanswered > 0 || ms >= Self.msBudget }
    /// The pass has used its budget: nothing more that costs more than a call.
    var spent: Bool { outOfTime || calls >= Self.callBudget }

    /// Whether the app draws its pages with Chromium, where a marker's "paragraph" is one text
    /// node and the reader climbs to the block (`SelectionReader.climb`).
    private(set) lazy var chromium: Bool = SelectionReader.isChromium(app, id: appID)

    /// The focused element's selected text, asked once: two sources read it.
    private(set) lazy var selectedText: String? = focused.flatMap { SelectionReader.attribute($0, kAXSelectedTextAttribute) }

    init(_ q: ReadQuery) {
        appID = q.appID ?? (q.app ?? NSWorkspace.shared.frontmostApplication)?.bundleIdentifier
        guard AXIsProcessTrusted() else {
            SelectionReader.note("not trusted")
            app = q.app; focused = nil; focusedRole = nil; noFocus = .notTrusted
            return
        }
        guard let app = q.app ?? NSWorkspace.shared.frontmostApplication else {
            self.app = nil; focused = nil; focusedRole = nil; noFocus = .noFocus
            return
        }
        self.app = app
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.answerTimeout)
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, Self.answerTimeout)
        SelectionReader.prepare(app)

        // An app that isn't answering is not asked again this pass.
        let prepared = Self.callsUnanswered
        guard prepared == unansweredBefore, let focused: AXUIElement = q.start ?? SelectionReader.attribute(appElement, kAXFocusedUIElementAttribute) else {
            let busy = Self.callsUnanswered > unansweredBefore
            SelectionReader.note((busy ? "no answer from " : "no focused element in ") + (app.localizedName ?? "?"))
            self.focused = nil; focusedRole = nil; noFocus = busy ? .timeout : .noFocus
            return
        }
        let role: String = SelectionReader.attribute(focused, kAXRoleAttribute) ?? "?"
        self.focused = focused; focusedRole = role; noFocus = .noFocus
        SelectionReader.note("focused \(role) in \(app.localizedName ?? "?")")
    }

    /// `source` was asked and passed.
    func passed(_ source: ReadOrigin.Source, _ miss: ReadMiss) { steps.append(ReadStep(source: source, miss: miss)) }

    /// The pass's report. Found text gets the steps, with its own source as the last one.
    func report(_ found: Selection?) -> ReadReport {
        let ms = self.ms
        guard let found else {
            return ReadReport(selection: nil, steps: steps, tries: 1, readMs: ms, calls: calls, focusedRole: focusedRole)
        }
        var origin = found.origin
        origin.steps = steps + [ReadStep(source: origin.source, miss: nil)]
        origin.tries = 1; origin.readMs = ms
        return ReadReport(selection: Selection(passage: found.passage, range: found.range, bounds: found.bounds, origin: origin),
                          steps: origin.steps, tries: 1, readMs: ms, calls: calls, focusedRole: focusedRole)
    }
}

/// The readers, as one ordered chain of sources. Screen points use the global CoreGraphics
/// space: origin at the top-left of the primary display, y growing downward (what
/// Accessibility expects).
///
/// Every source answers "found" or "next, because…", and the chain keeps the answers
/// (design 15 §1). No source can end the read: an element that says "nothing selected", or
/// text the trigger didn't ask for, is one answer, and the next source is asked. What ends a
/// pass early is its budget (`AXSession`). `readRetrying` makes a second pass when the first
/// was too early.
enum SelectionReader {
    /// Why the last read failed, in words; written to the lookup log.
    static var trace: [String] = []

    fileprivate static func note(_ s: String) { trace.append(s) }

    // MARK: The chain (Accessibility only: no side effects)

    /// The sources that read a selection, in order. All start from the focused element; the
    /// selected text alone is the last of them, so it can't stand in for the PDF's sentence.
    /// (3c puts `pointed` first and `window` after `focused`.) The Chromium climb is not a
    /// source of its own: it is a step inside a marker read, which then reports `.climb`.
    private static func selectionSources(_ ax: AXSession) -> [any TextSource] {
        var sources: [any TextSource] = [FocusedSource()]
        if ax.appID == "com.apple.Preview" { sources.append(PDFSource()) }
        sources.append(SelectedOnlySource())
        return sources
    }

    /// The shortcut with nothing selected: the word under the pointer, else a spreadsheet cell.
    private static let pointerSources: [any TextSource] = [PointerSource(), CellSource()]

    /// One pass down the chain.
    static func read(_ q: ReadQuery) -> ReadReport {
        trace = []
        let ax = AXSession(q)
        var found: Selection?
        // The focus already rules text out (a list of files, a row, a control, a window:
        // `EyePolicy.ruledOut`): no source is asked, so a drag in Finder costs the few calls
        // that found the focus, and the miss isn't one a second pass could change. Except in a
        // web page, where a click focuses the nearest list, row or button around the text
        // (chat apps' message rows): there the page's selection is still read.
        var sources = selectionSources(ax)
        if EyePolicy.ruledOut(byFocus: ax.focusedRole) {
            if let focused = ax.focused, inWebPage(focused, ax) {
                note("the focus is no text, in a web page: only the page's selection asked")
                sources = [WebSource()]
            } else {
                note("the focus is no text: nothing asked")
                ax.passed(.focused, .notText)
                sources = []
            }
        }
        for source in sources {
            // An app that isn't answering is asked nothing more. With the budget spent, only the
            // selected text alone is still asked for: it is one call, and going without it
            // would send the user to ⌘C for the same text.
            if ax.unanswered > 0 { note("no answer in time: \(source.id.rawValue) not asked"); ax.passed(source.id, .timeout); break }
            if ax.spent, !(source is SelectedOnlySource) { note("budget spent: \(source.id.rawValue) not asked"); ax.passed(source.id, .overBudget); continue }
            let unanswered = ax.unanswered
            switch source.read(q, ax) {
            case .found(let read):
                let s = checked(read, q, ax)
                // Text the trigger didn't ask for is passed like any other miss.
                if let wanted = q.wanted, s.text.trimmingCharacters(in: .whitespacesAndNewlines) != wanted.trimmingCharacters(in: .whitespacesAndNewlines) {
                    ax.passed(s.origin.source, .notWanted)
                } else if q.trigger == .hotkey, LookupPlan.worth(s) == .noChinese {
                    ax.passed(s.origin.source, .notText)   // the shortcut then tries the word under the pointer
                } else {
                    found = s
                }
            case .next(let miss):
                // A question that got no answer is why, whatever the source made of the silence.
                ax.passed(source.id, ax.unanswered > unanswered ? .timeout : miss)
            }
            if found != nil { break }
        }
        if found == nil, q.trigger == .hotkey {
            // Asked on a key press only, and bounded by their own limits (a page of lines), so
            // neither the call count nor the time a slow selection read took stops them: the
            // shortcut is a request. An app that isn't answering does.
            for source in pointerSources {
                if ax.unanswered > 0 { ax.passed(source.id, .timeout); break }
                switch source.read(q, ax) {
                case .found(let s): found = s
                case .next(let miss): ax.passed(source.id, miss)
                }
                if found != nil { break }
            }
        }
        if found == nil, let wanted = q.wanted {
            // Services: the app hands over only the selected text, so that is all there is.
            let passage = Array(wanted)
            found = Selection(passage: passage, range: 0..<passage.count, bounds: nil,
                              origin: ReadOrigin(source: .service, context: .none, app: q.app?.localizedName))
        }
        // The pointer's sources name their own trigger; everything else was asked for by `q.trigger`.
        if let s = found, s.origin.trigger != .pointer { found = s.triggered(by: q.trigger) }
        return ax.report(found)
    }

    // MARK: Retry

    /// Presses, keys and scrolls since login, from the system's own counters (no event tap).
    static func inputCount() -> UInt32 {
        [CGEventType.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
            .reduce(0) { $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1) }
    }

    /// A pass, and one more a quarter of a second later when the first was too early or the app
    /// was busy (`ReadReport.worthAnotherPass`); the better of the two is kept. For the eye the
    /// first pass is 0.12 s after mouse-up, so the second is at about 0.37 s. Never a third.
    ///
    /// A press, key or scroll in between cancels the second pass, and so does another app
    /// coming forward (a switch of Space, Mission Control): the second pass reads the first's
    /// app or nothing. The shortcut then goes on with the first; the eye gets `superseded`,
    /// since the selection it would sit by is one the user has left.
    ///
    /// Where a second pass has twice given nothing more than the selected text alone (an app
    /// that never gives the text around a range), it isn't waited for again in that app until
    /// the app comes forward again or five minutes pass. A pass that found nothing teaches
    /// nothing: a drag that selected nothing looks the same as a selection read too early.
    ///
    /// `moved`, `front` and `pass` are the read check's way in: it says itself whether the user
    /// acted and which app is in front, and makes its passes off the main thread.
    @MainActor
    static func readRetrying(_ q: ReadQuery, wait: Duration = .milliseconds(250), moved: (() -> Bool)? = nil,
                             front: () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication },
                             pass: (ReadQuery) async -> ReadReport = { SelectionReader.read($0) }) async -> ReadReport {
        let inputBefore = inputCount()
        let app = q.app ?? front()
        let first = await pass(q)
        guard first.worthAnotherPass(for: q.trigger) else { return first }
        let key = first.richness == 1 ? app.map { "\($0.processIdentifier) " + first.steps.map { $0.source.rawValue + ":" + ($0.miss?.rawValue ?? "found") }.joined(separator: " ") } : nil
        let seen = key.flatMap { noBetter[$0] }.flatMap { Date().timeIntervalSince($0.at) < noBetterKept ? $0.count : nil } ?? 0
        if seen >= 2 {
            note("no second pass: twice it gave nothing more here")
            return first
        }
        let firstNotes = trace
        try? await Task.sleep(for: wait)
        let switched = front()?.processIdentifier != app?.processIdentifier
        if moved?() ?? (inputCount() != inputBefore) || switched {
            note(switched ? "no second pass: another app came forward" : "no second pass: a press, key or scroll came first")
            var left = q.trigger == .eye ? first.with(nil) : first
            left.superseded = q.trigger == .eye
            return left
        }
        var again = q
        again.app = app
        let second = await pass(again)
        trace = firstNotes + ["second pass"] + trace
        if let key {
            if noBetter.count > 100 { noBetter = [:] }
            noBetter[key] = second.richness > first.richness ? nil : (seen + 1, Date())
        }
        return first.followed(by: second)
    }

    /// Second passes that gave nothing more than the selected text alone, by the app's process
    /// and the first pass's steps: how many, and when the last was.
    @MainActor private static var noBetter: [String: (count: Int, at: Date)] = [:]
    static let noBetterKept: TimeInterval = 300
    /// The app came forward: its second passes are tried again.
    @MainActor static func appCameForward(_ app: NSRunningApplication) {
        let prefix = "\(app.processIdentifier) "
        noBetter = noBetter.filter { !$0.key.hasPrefix(prefix) }
    }

    // MARK: The eye over a selection no source could read

    /// Whether the eye is worth showing for a read that found no text and no "nothing
    /// selected": `EyePolicy.offer` decides, from the focused element's role and the roles at
    /// `point` (where the mouse let go, CG space). Never where a click on it could only be
    /// refused (`copyAllowed`). The roles at the point are asked only when the focus hasn't
    /// settled it, and not of an app that didn't answer the read.
    static func offersEye(_ read: ReadReport, at point: CGPoint?, in app: NSRunningApplication?, gaveChineseByCopy: Bool) -> Bool {
        guard !EyePolicy.ruledOut(byFocus: read.focusedRole), copyAllowed(in: app) else { return false }
        var roles: [String] = []
        if let point, !read.unanswered {
            roles = self.roles(at: point, in: app)
            note("eye: at the point " + (roles.isEmpty ? "nothing" : roles.joined(separator: " < ")))
        }
        let pointed = EyePolicy.Pointed(roles: roles)
        return EyePolicy.offer(focusedRole: read.focusedRole, pointedRole: pointed.role, inWebArea: pointed.inWebArea, appGaveChineseByCopy: gaveChineseByCopy)
    }

    /// The role of `app`'s element at `point` and of its parents, nearest first, up to
    /// `EyePolicy.pointedLevels` of them and no further than the first that settles it (text,
    /// a web page). Two calls a level. Empty when the app has nothing there or doesn't answer.
    static func roles(at point: CGPoint, in app: NSRunningApplication?) -> [String] {
        guard AXIsProcessTrusted(), let app else { return [] }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, AXSession.answerTimeout)
        var hit: AXUIElement?
        AXSession.count()
        guard AXSession.answered(AXUIElementCopyElementAtPosition(appElement, Float(point.x), Float(point.y), &hit)) == .success else { return [] }
        var roles: [String] = []
        var element = hit
        let unanswered = AXSession.callsUnanswered
        while let e = element, roles.count < EyePolicy.pointedLevels, AXSession.callsUnanswered == unanswered {
            guard let role: String = attribute(e, kAXRoleAttribute) else { break }
            roles.append(role)
            if EyePolicy.isSign(role) { break }
            element = attribute(e, kAXParentAttribute)
        }
        return roles
    }

    /// Whether ⌘C may be sent to `app` (`EyePolicy.copyAllowed`): not into a game, a virtual
    /// machine or a remote desktop. From the app's bundle, so it costs no Accessibility call;
    /// worked out once per process.
    private static var copyAllowedPIDs: [pid_t: Bool] = [:]
    static func copyAllowed(in app: NSRunningApplication?) -> Bool {
        guard let app else { return true }
        if let known = copyAllowedPIDs[app.processIdentifier] { return known }
        let info = app.bundleURL.flatMap { NSDictionary(contentsOf: $0.appendingPathComponent("Contents/Info.plist")) }
        let frameworks = app.bundleURL.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.appendingPathComponent("Contents/Frameworks").path) } ?? []
        let allowed = EyePolicy.copyAllowed(appID: app.bundleIdentifier, category: info?["LSApplicationCategoryType"] as? String, frameworks: frameworks)
        copyAllowedPIDs[app.processIdentifier] = allowed
        return allowed
    }

    // MARK: Positions

    /// How far a selection's position may be from where the mouse let go.
    private static let nearness: CGFloat = 160

    /// Some apps report an empty rectangle at the screen's corner, or one relative to their
    /// window. Such a position is dropped, so the card opens by the pointer instead.
    ///
    /// The eye's point is where the drag ended, which is at the selection: a position far from
    /// it is not the selection's, and is dropped too. The shortcut's point is wherever the
    /// pointer rests, and the focused element's selection may have been made with the keys, so
    /// there a far position proves nothing and is kept. (For 3c's sources that read beyond the
    /// focus, far from the point means another pane's old selection, on the eye and the
    /// shortcut alike: they answer `.notNear`.)
    private static func checked(_ s: Selection, _ q: ReadQuery, _ ax: AXSession) -> Selection {
        guard let b = s.bounds, let focused = ax.focused else { return s }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let onScreen = NSRect(x: b.minX, y: primaryHeight - b.maxY, width: b.width, height: b.height)
        var plausible = b.width >= 1 && b.height >= 1 && NSScreen.screens.contains { $0.frame.intersects(onScreen) }
        if plausible, let window = windowFrame(of: focused), !window.intersects(b) { plausible = false }
        if plausible, q.trigger == .eye, let point = q.point, !b.insetBy(dx: -nearness, dy: -nearness).contains(point) { plausible = false }
        if plausible { return s }
        note("bounds dropped: \(b)")
        return s.withoutBounds()
    }

    /// The focused element's window, in the same space as selection bounds.
    private static func windowFrame(of element: AXUIElement) -> CGRect? {
        guard let window: AXUIElement = attribute(element, kAXWindowAttribute),
              let position: AXValue = attribute(window, kAXPositionAttribute),
              let size: AXValue = attribute(window, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    // MARK: Sources

    /// The focused element: a web page's marker selection, else a text view's range selection.
    /// Web pages first: their text views also answer the plain-text queries, but without context.
    private struct FocusedSource: TextSource {
        let id = ReadOrigin.Source.focused
        func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome {
            guard let focused = ax.focused else { return .next(ax.noFocus) }
            let web = webSelection(focused, ax)
            guard case .next(let webMiss) = web, ax.unanswered == 0 else { return web }
            let native = nativeSelection(focused, ax)
            guard case .next(let miss) = native else { return native }
            // The element's own answer, unless it has no range to ask about: then the page's.
            return .next(miss == .noSelection ? webMiss : miss)
        }
    }

    /// The page's selection alone, from a focus that is no text itself (a list or a row in a
    /// web page): `FocusedSource` without the element's own range, which such an element has none of.
    private struct WebSource: TextSource {
        let id = ReadOrigin.Source.focused
        func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome {
            guard let focused = ax.focused else { return .next(ax.noFocus) }
            return webSelection(focused, ax)
        }
    }

    /// Whether a focus that rules text out sits in a web page. Free in a browser or a Chromium
    /// app (by the bundle: there the selection may be several parents up); elsewhere one call,
    /// since WebKit's elements answer for the page's selection themselves and a native list
    /// (Finder's) has no such attribute.
    private static func inWebPage(_ focused: AXUIElement, _ ax: AXSession) -> Bool {
        if ax.chromium || webKitBrowsers.contains(ax.appID ?? "") { return true }
        let marker: CFTypeRef? = attribute(focused, "AXSelectedTextMarkerRange")
        return marker != nil
    }
    static let webKitBrowsers: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.kagi.kagimacOS"]

    /// Preview: the selected text found again in the PDF's own text. Only asked in Preview.
    /// A word in view more than once: the copy the paragraph holding the selection says.
    private struct PDFSource: TextSource {
        let id = ReadOrigin.Source.pdf
        func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome {
            guard let focused = ax.focused else { return .next(ax.noFocus) }
            return pdfSelection(focused, ax, point: q.point)
        }
    }

    /// Some apps only say what is selected, not where: still better than copying. The last of
    /// the selection's sources, so a source that can read the sentence is asked first.
    private struct SelectedOnlySource: TextSource {
        let id = ReadOrigin.Source.selectedOnly
        func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome {
            guard ax.focused != nil else { return .next(ax.noFocus) }
            guard let selected = ax.selectedText else { return .next(.noSelection) }
            if selected.isEmpty { return .next(.emptySelection) }
            note("selected text only, no context")
            let passage = Array(selected)
            return .found(Selection(passage: passage, range: 0..<passage.count, bounds: nil,
                                    origin: ReadOrigin(source: .selectedOnly, context: .none, app: ax.app?.localizedName)))
        }
    }

    /// The word under the pointer, when the shortcut is pressed with nothing selected.
    /// (After 1.2: WebKit's marker-for-position and the Chromium bounds scan are two more
    /// branches of `TextCapture.word`.)
    private struct PointerSource: TextSource {
        let id = ReadOrigin.Source.pointer
        func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome {
            guard let point = q.point else { return .next(.noElement) }
            TextCapture.trace = []
            return TextCapture.word(at: point)
        }
    }

    /// A spreadsheet cell under the pointer (Numbers): the whole cell, not one word.
    private struct CellSource: TextSource {
        let id = ReadOrigin.Source.cell
        func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome {
            guard let point = q.point else { return .next(.noElement) }
            return TextCapture.cellSelection(at: point)
        }
    }

    /// Chromium browsers build their page accessibility tree only when an assistive app
    /// turns on AXEnhancedUserInterface (the VoiceOver switch); Electron apps use
    /// AXManualAccessibility. Pages, Keynote and Numbers need the switch too: without it their
    /// document is a blank canvas to Accessibility, so only ⌘C worked, with no sentence around
    /// the selection. Called when such an app comes to the front, so the tree is ready by the
    /// time text is selected. The app keeps it on until it quits.
    private static var preparedPIDs: Set<pid_t> = []
    static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
    ]
    static let iWork: Set<String> = ["com.apple.Pages", "com.apple.Keynote", "com.apple.Numbers"]

    /// Whether the app is a Chromium browser or is built on Chromium (Electron: Discord, Claude,
    /// Notion, Slack; CEF: Spotify). By its bundle, so it costs no Accessibility call: a listed
    /// browser, or a renderer helper or the framework itself among its frameworks. Asked once
    /// per process.
    private static var chromiumPIDs: [pid_t: Bool] = [:]
    static func isChromium(_ app: NSRunningApplication?, id: String?) -> Bool {
        if let id, chromiumBrowsers.contains(id) { return true }
        guard let app, id == app.bundleIdentifier else { return false }
        if let known = chromiumPIDs[app.processIdentifier] { return known }
        let frameworks = app.bundleURL.map { $0.appendingPathComponent("Contents/Frameworks").path }
        let names = frameworks.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0) } ?? []
        let found = names.contains { $0 == "Electron Framework.framework" || $0 == "Chromium Embedded Framework.framework" || $0.hasSuffix(" Helper (Renderer).app") }
        chromiumPIDs[app.processIdentifier] = found
        return found
    }
    static func prepare(_ app: NSRunningApplication) {
        guard AXIsProcessTrusted() else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        let id = app.bundleIdentifier ?? ""
        // An app still starting up can accept the switch and then reset it (Pages does), so
        // it's read back every time: one quick query.
        if chromiumBrowsers.contains(id) || iWork.contains(id) {
            AXUIElementSetMessagingTimeout(element, 0.3)
            var value: CFTypeRef?
            let read = AXSession.answered(AXUIElementCopyAttributeValue(element, "AXEnhancedUserInterface" as CFString, &value))
            let on = read == .success && (value as? Bool) == true
            AXSession.count()
            if read == .cannotComplete { return }   // busy: no second question
            if !on { AXSession.answered(AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)); AXSession.count() }
        }
        guard !preparedPIDs.contains(app.processIdentifier) else { return }
        // An app not ready yet (just launched) is tried again next time.
        AXSession.count()
        if AXSession.answered(AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)) == .success {
            preparedPIDs.insert(app.processIdentifier)
        }
    }

    /// Text fields, TextEdit, Notes, Pages, Preview: selection as a character range.
    private static func nativeSelection(_ element: AXUIElement, _ ax: AXSession) -> ReadOutcome {
        guard let rangeValue: AXValue = attribute(element, kAXSelectedTextRangeAttribute) else { return .next(.noSelection) }
        var sel = CFRange()
        guard AXValueGetValue(rangeValue, .cfRange, &sel) else { return .next(.noSelection) }
        if sel.length == 0 { note("native: empty selection"); return .next(.emptySelection) }
        // kCFNotFound (Int.max) or a negative length from a misbehaving app would trap below.
        guard sel.location >= 0, sel.length > 0, sel.location < Int.max / 4, sel.length < Int.max / 4 else {
            note("native: invalid range"); return .next(.noRange)
        }

        // The selection plus up to 300 characters either side, for context.
        var total = 0
        if let n: Int = attribute(element, kAXNumberOfCharactersAttribute) { total = n }
        let start = max(0, sel.location - 300)
        let end = total > 0 ? min(total, sel.location + sel.length + 300) : sel.location + sel.length
        var window = CFRange(location: start, length: end - start)
        // When the text around the range can't be read, the next source is asked: Preview's
        // PDF, and last the selected text alone (`SelectedOnlySource`).
        guard let text: String = parameterized(element, kAXStringForRangeParameterizedAttribute, AXValueCreate(.cfRange, &window)) else {
            note("native: no text for range"); return .next(.noRange)
        }
        let selStart = sel.location - start

        let utf16 = Array(text.utf16)
        guard selStart >= 0, selStart + sel.length <= utf16.count else { note("native: range outside text"); return .next(.rangeOutside) }
        let prefix = String(utf16CodeUnits: Array(utf16[0..<selStart]), count: selStart)
        let selected = String(utf16CodeUnits: Array(utf16[selStart..<(selStart + sel.length)]), count: sel.length)
        let passage = Array(prefix + selected + String(utf16CodeUnits: Array(utf16[(selStart + sel.length)...]), count: utf16.count - selStart - sel.length))
        let lo = prefix.count
        var bounds: CGRect?
        var selCopy = sel
        if let b: AXValue = parameterized(element, kAXBoundsForRangeParameterizedAttribute, AXValueCreate(.cfRange, &selCopy)) {
            var r = CGRect.zero
            if AXValueGetValue(b, .cgRect, &r) { bounds = r }
        }
        note("native: \(selected.count) chars selected")
        return .found(Selection(passage: passage, range: lo..<(lo + selected.count), bounds: bounds,
                                origin: ReadOrigin(source: .focused, context: .block, app: ax.app?.localizedName)))
    }

    /// Web pages (Safari, Chrome): selection as a text-marker range.
    private static func webSelection(_ focused: AXUIElement, _ ax: AXSession) -> ReadOutcome {
        // The selection lives on the web area; walk up from the focused element to find it.
        var element: AXUIElement? = focused
        var markerRange: CFTypeRef?
        var depth = 0   // a buggy app's parent chain can loop
        while let e = element, markerRange == nil, depth < 64, ax.unanswered == 0 {
            markerRange = attribute(e, "AXSelectedTextMarkerRange")
            if markerRange == nil { element = attribute(e, kAXParentAttribute) }
            depth += 1
        }
        guard let e = element, var range = markerRange, CFGetTypeID(range) == AXTextMarkerRangeGetTypeID() else {
            note("web: no text-marker selection")
            return .next(.noSelection)
        }
        var selected: String = parameterized(e, "AXStringForTextMarkerRange", range) ?? ""
        // Only a selection is repaired, never a caret (its two ends are one marker): a caret at
        // the end of a wrapped line stays empty. One character ending there reads as empty too.
        let markers = range as! AXTextMarkerRange
        // WebKit's faults, so WebKit only: Firefox answers the same marker calls by other rules.
        let webKit = !ax.chromium && !(ax.appID ?? "").hasPrefix("org.mozilla")
        if webKit, !CFEqual(AXTextMarkerRangeCopyStartMarker(markers), AXTextMarkerRangeCopyEndMarker(markers)),
           let whole = endAtLineWrap(e, markers),
           let longer: String = parameterized(e, "AXStringForTextMarkerRange", whole), longer.count > selected.count {
            range = whole
            selected = longer
        }
        guard !selected.isEmpty else {
            note("web: empty selection")
            return .next(.emptySelection)   // also when the marker range's text can't be read
        }
        // The list marker WebKit put in front, if any: its length is added to the text before
        // the selection, which has none of it, so the copy is found where it is.
        let marker = webKit ? listMarker(e, range, selected) : 0
        selected.removeFirst(marker)

        // Context: the paragraph (else the line) containing the selection's start.
        var passageText = selected
        var lo = 0
        var context = ReadOrigin.Context.none   // until a paragraph or line is read
        let start = AXTextMarkerRangeCopyStartMarker(range as! AXTextMarkerRange)
        for attr in ["AXParagraphTextMarkerRangeForTextMarker", "AXLineTextMarkerRangeForTextMarker"] {
            guard let around: CFTypeRef = parameterized(e, attr, start), CFGetTypeID(around) == AXTextMarkerRangeGetTypeID(),
                  let text: String = parameterized(e, "AXStringForTextMarkerRange", around) else { continue }
            // The text from the paragraph's start to the selection's says which copy was
            // selected when the same words appear twice (打 in two sentences).
            let paragraphStart = AXTextMarkerRangeCopyStartMarker(around as! AXTextMarkerRange)
            let before = AXTextMarkerRangeCreate(kCFAllocatorDefault, paragraphStart, start)
            let prefix: String? = parameterized(e, "AXStringForTextMarkerRange", before)
            if let found = Passages.placed(selected, in: Array(text), before: prefix.map { $0.count + marker }) {
                passageText = text
                lo = found
                context = .block
                break
            }
        }
        var passage = Array(passageText)
        var source = ReadOrigin.Source.focused
        // In Chromium that paragraph is the one text node the selection starts in; and
        // anywhere it can fail to hold the selection. Then the sentence is further up. Not for
        // a selection with no Chinese: it gets no card, and this runs on every mouse-up.
        if ax.chromium || context == .none, !ax.spent, selected.contains(where: isCJK), let block = climb(e, from: start, selected: selected, paragraph: passageText, spent: { ax.spent }) {
            passage = block.passage
            lo = block.range.lowerBound
            context = .block
            source = .climb
        }
        var bounds: CGRect?
        if let b: AXValue = parameterized(e, "AXBoundsForTextMarkerRange", range) {
            var r = CGRect.zero
            if AXValueGetValue(b, .cgRect, &r) { bounds = r }
        }
        note("web: \(selected.count) chars selected, context \(passage.count)")
        return .found(Selection(passage: passage, range: lo..<(lo + selected.count), bounds: bounds,
                                origin: ReadOrigin(source: source, context: context, app: ax.app?.localizedName)))
    }

    /// WebKit gives a selection that ends where a line wraps one character short (公元 at the
    /// end of a line reads as 公), however it was made, on a page, in a text area or in an
    /// editable element: its end marker sits at the end of the upper line, and WebKit counts
    /// that from the character before. Stepping back a character and forward again gives
    /// WebKit's own marker for where it counts the end; at such an end that marker differs from
    /// the selection's, and only one character is left on its line. Then the whole selection
    /// ends at the next marker. Asks no index: a text area's markers have none on the page.
    /// Two calls a read, four more to repair.
    static func endAtLineWrap(_ page: AXUIElement, _ range: AXTextMarkerRange) -> CFTypeRef? {
        let end = AXTextMarkerRangeCopyEndMarker(range)
        func marker(_ name: String, _ from: CFTypeRef) -> AXTextMarker? {
            guard let m: CFTypeRef = parameterized(page, name, from), CFGetTypeID(m) == AXTextMarkerGetTypeID() else { return nil }
            return (m as! AXTextMarker)
        }
        guard let before = marker("AXPreviousTextMarkerForTextMarker", end),
              let counted = marker("AXNextTextMarkerForTextMarker", before), !CFEqual(counted, end),
              let line: CFTypeRef = parameterized(page, "AXLineTextMarkerRangeForTextMarker", counted),
              CFGetTypeID(line) == AXTextMarkerRangeGetTypeID(),
              let rest: String = parameterized(page, "AXStringForTextMarkerRange",
                                               AXTextMarkerRangeCreate(kCFAllocatorDefault, counted, AXTextMarkerRangeCopyEndMarker(line as! AXTextMarkerRange))),
              rest.count == 1, !rest.contains(where: \.isNewline),
              let next = marker("AXNextTextMarkerForTextMarker", end) else { return nil }
        note("web: end at a line wrap, one more character")
        return AXTextMarkerRangeCreate(kCFAllocatorDefault, AXTextMarkerRangeCopyStartMarker(range), next)
    }

    /// WebKit's text for a selection that starts a list item begins with the item's marker
    /// ("• ", "1. "), which the page does not hold as text and WebKit's own length does not
    /// count. How many leading characters to drop: the difference, when they look like a
    /// marker; else none. One call a read.
    static func listMarker(_ page: AXUIElement, _ range: CFTypeRef, _ selected: String) -> Int {
        // WebKit's length is in UTF-16 units; a marker is all single-unit characters.
        guard let length: Int = parameterized(page, "AXLengthForTextMarkerRange", range), length > 0, length < selected.utf16.count else { return 0 }
        let extra = selected.utf16.count - length
        guard extra < selected.count, isListMarker(selected.prefix(extra)), selected.prefix(extra).utf16.count == extra else { return 0 }
        note("web: list marker dropped")
        return extra
    }

    /// "• ", "◦ ", "1. ", "a. ", "一、", "(3) ": a bullet, or a short number or letter with its
    /// stop, ending in a space or the stop.
    static func isListMarker(_ s: Substring) -> Bool {
        let body = s.trimmingCharacters(in: .whitespaces)
        guard let last = body.last, body.count <= 8, s.last.map({ $0.isWhitespace || "、.)）".contains($0) }) == true else { return false }
        if body.count == 1 { return "•◦▪▫■□●○‣⁃∙·-–—*◆◇➢➤✓✔".contains(last) }
        guard ".、)）:".contains(last) else { return false }
        let numeral = body.dropLast().drop { $0 == "(" || $0 == "（" }
        return !numeral.isEmpty && numeral.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || "一二三四五六七八九十百千零〇".contains($0) }
    }

    /// The Chromium climb (report 07 §2.1). Chromium's "paragraph" at a marker never leaves
    /// the text node the marker is in, so a bold word, a link, a mention or an emoji cuts the
    /// sentence, and a word that is itself bold or a link comes back alone. From the element
    /// at the selection's start this reads each parent's text, up to `Passages.climbLevels`
    /// of them, stopping at the first with a line break (it holds several paragraphs or rows)
    /// and when the pass has spent its budget. `Passages.block` chooses among them.
    ///
    /// Three calls a level, and one for the chosen level's text before the selection. Nil when
    /// nothing above gives more than `paragraph` does.
    static func climb(_ page: AXUIElement, from start: AXTextMarker, selected: String, paragraph: String, spent: () -> Bool) -> Passages.Block? {
        guard var element: AXUIElement = parameterized(page, "AXUIElementForTextMarker", start) else { note("climb: no element at the selection"); return nil }
        var levels = [paragraph]
        var starts: [AXTextMarker] = []
        while starts.count < Passages.climbLevels, !spent() {
            guard let parent: AXUIElement = attribute(element, kAXParentAttribute),
                  let range: CFTypeRef = parameterized(page, "AXTextMarkerRangeForUIElement", parent), CFGetTypeID(range) == AXTextMarkerRangeGetTypeID(),
                  let text: String = parameterized(page, "AXStringForTextMarkerRange", range) else { break }
            levels.append(text)
            starts.append(AXTextMarkerRangeCopyStartMarker(range as! AXTextMarkerRange))
            if Passages.endsClimb(text) { break }
            element = parent
        }
        let block = Passages.block(levels: levels, selected: selected) { level in
            // The text from that element's start to the selection's says which copy was selected.
            let before = AXTextMarkerRangeCreate(kCFAllocatorDefault, starts[level - 1], start)
            return (parameterized(page, "AXStringForTextMarkerRange", before) as String?)?.count
        }
        note("climb: \(starts.count) levels, " + (block.map { "level \($0.level)" } ?? "nothing more"))
        return block
    }

    // MARK: Preview PDFs

    /// Preview reports the selected text but not where it is. It does report the open
    /// file and which page holds the selection, so read the surrounding text from the
    /// PDF itself with PDFKit.
    private static var cachedPDF: (url: URL, doc: PDFDocument)?
    private static func pdfSelection(_ container: AXUIElement, _ ax: AXSession, point: CGPoint?) -> ReadOutcome {
        guard let selected = ax.selectedText else {
            // With nothing selected Preview says nothing about a selection at all; its pages
            // say which holds one. Pages, and none with a selection: nothing is selected (else
            // the eye would show over the page's text, for a click that copies nothing). But
            // only where every page in view has text of its own: on a scanned page Live Text
            // can hold a selection that is not the PDF's, which no page reports. There nothing
            // says that nothing is selected, and the read goes on as before this rule.
            let visible: [AXUIElement] = attribute(container, kAXVisibleChildrenAttribute) ?? []
            let pages = visible.compactMap { page in (attribute(page, "AXPageIndex") as Int?).map { (page, $0) } }
            if !pages.isEmpty, !pages.contains(where: { (attribute($0.0, kAXSelectedTextAttribute) as String?).map { !$0.isEmpty } ?? false }) {
                guard let doc = document(container), pages.allSatisfy({ hasText(doc, page: $0.1) }) else {
                    note("pdf: no page has a selection, but a page in view has no text (Live Text?)")
                    return .next(.noSelection)
                }
                note("pdf: no page has a selection")
                return .next(.emptySelection)
            }
            return .next(.noSelection)
        }
        if selected.isEmpty { return .next(.emptySelection) }
        // No Chinese selected: no card, so the file isn't opened for its sentence.
        guard selected.contains(where: isCJK) else { note("pdf: no Chinese selected"); return .next(.notText) }
        guard let doc = document(container) else { return .next(.noDocument) }

        // The page holding the selection (visible pages first).
        let visible: [AXUIElement] = attribute(container, kAXVisibleChildrenAttribute) ?? []
        let all: [AXUIElement] = visible.isEmpty ? (attribute(container, kAXChildrenAttribute) ?? []) : visible
        // Preview gives every page in view the same selected text, whichever page holds it
        // (seen on macOS 26.6 with two pages in view: both report it). So each page that
        // reports one is tried, and those whose own text has it are kept.
        let reporting = all.filter { (attribute($0, kAXSelectedTextAttribute) as String?).map { !$0.isEmpty } ?? false }
            .compactMap { page in (attribute(page, "AXPageIndex") as Int?).map { (element: page, index: $0) } }
        let indexes = reporting.map(\.index)
        guard !indexes.isEmpty else { note("pdf: no page with the selection"); return .next(.notFound) }
        // The pages in view whose own text has it.
        var pages: [(element: AXUIElement, index: Int, text: [Character])] = []
        for page in reporting {
            guard let pageText = doc.page(at: page.index)?.string else { continue }
            let joined = Array(Passages.joinLines(pageText))
            if Passages.find(selected, in: joined) != nil { pages.append((page.element, page.index, joined)) }
        }
        guard let first = pages.first, let firstFound = Passages.find(selected, in: first.text) else {
            note("pdf: selection not found on page\(indexes.count == 1 ? "" : "s") \(indexes.map(String.init).joined(separator: ", "))")
            // The page that holds it may have scrolled out of view since (a shortcut pressed
            // after scrolling). A selection of four characters or more that is on exactly one
            // page near the view is taken from there; anything less sure stays word-only.
            if let away = pageOutOfView(selected, near: indexes, in: doc) {
                note("pdf: page \(away.index), not in view, the only copy within \(outOfViewPages) pages (\(away.searched) searched)")
                return passage(away.text, away.found, page: away.index, ax)
            }
            return .next(.notFound)
        }
        // A word in view more than once (他们, 的): the copy is the one the paragraph holding
        // the selection says, found on the page by the words around it in that paragraph.
        // Without that, the first copy, as before, which may be in another sentence.
        var match = (index: first.index, text: first.text, found: firstFound)
        let copies = pages.map { Passages.copies(selected, in: $0.text) }
        let total = copies.reduce(0, +)
        if total > 1 {
            if let p = selectedParagraph(selected, pages: pages.map(\.element), point: point, ax) {
                if let at = Passages.locate(p.range, of: p.paragraph, in: pages.map(\.text)) {
                    let page = pages[at.hay]
                    match = (page.index, page.text, at.range)
                    let nth = copies[..<at.hay].reduce(0, +) + Passages.copies(selected, in: Array(page.text[..<at.range.upperBound]))
                    note("pdf: copy \(nth) of \(total), by \(p.how)")
                } else {
                    note("pdf: \(total) copies; the paragraph's words aren't once in the PDF's text: the first taken")
                }
            } else {
                note("pdf: \(total) copies, nothing says which: the first taken")
            }
        }
        return passage(match.text, match.found, page: match.index, ax)
    }

    /// The selection with up to 300 characters of its page either side.
    private static func passage(_ chars: [Character], _ found: Range<Int>, page index: Int, _ ax: AXSession) -> ReadOutcome {
        let lo = max(0, found.lowerBound - 300), hi = min(chars.count, found.upperBound + 300)
        note("pdf: page \(index), \(found.count) chars selected")
        return .found(Selection(passage: Array(chars[lo..<hi]), range: (found.lowerBound - lo)..<(found.upperBound - lo),
                                bounds: nil, origin: ReadOrigin(source: .pdf, context: .block, app: ax.app?.localizedName)))
    }

    /// How far, in pages either side of the view, and how long `pageOutOfView` looks.
    static let outOfViewPages = 3, outOfViewMs = 60, outOfViewMinimum = 4
    /// The page out of view that holds `selected`, nearest the view first: only when the
    /// selection has `outOfViewMinimum` characters or more and is on the pages searched exactly
    /// once. Looks `outOfViewPages` either side (a page's text takes several ms the first time it is
    /// read, on the main thread); past `outOfViewMs` it gives up, since a page not reached may hold a copy.
    private static func pageOutOfView(_ selected: String, near indexes: [Int], in doc: PDFDocument)
        -> (index: Int, text: [Character], found: Range<Int>, searched: Int)? {
        guard selected.filter({ !$0.isWhitespace }).count >= outOfViewMinimum, let lowest = indexes.min(), let highest = indexes.max() else { return nil }
        let began = DispatchTime.now().uptimeNanoseconds
        var only: (index: Int, text: [Character], found: Range<Int>)?
        var searched = 0
        for d in 1...outOfViewPages {
            for i in [lowest - d, highest + d] where i >= 0 && i < doc.pageCount {
                // Out of time before every page was looked at: a copy may be on one not reached,
                // so nothing found so far can be called the only one.
                if DispatchTime.now().uptimeNanoseconds - began > UInt64(outOfViewMs) * 1_000_000 {
                    note("pdf: not in view, and no time to look at every page near it (\(searched) searched)")
                    return nil
                }
                guard let text = doc.page(at: i)?.string else { continue }
                searched += 1
                let joined = Array(Passages.joinLines(text))
                let n = Passages.copies(selected, in: joined)
                if n == 0 { continue }
                if n > 1 || only != nil { note("pdf: not in view, and more than one copy near it"); return nil }
                guard let f = Passages.find(selected, in: joined) else { return nil }
                only = (i, joined, f)
            }
        }
        return only.map { ($0.index, $0.text, $0.found, searched) }
    }

    /// Preview's paragraphs are `AXStaticText` elements, each with its own text. Every one
    /// reports the same selected text, but only the one that holds the selection reports where
    /// it is in its text (`AXSelectedTextRange`; the others say not found). So: the paragraph
    /// under `point` is asked first, then the elements of `pages` in turn, one call each (its
    /// role, children and selected range together), at most `paragraphCalls` calls and
    /// `paragraphMs` from the start, and none after a question goes unanswered. Nil when none
    /// says, or what it says is selected isn't `selected` (a selection over two paragraphs).
    static let paragraphCalls = 40, paragraphMs = 60
    private static func selectedParagraph(_ selected: String, pages: [AXUIElement], point: CGPoint?,
                                          _ ax: AXSession) -> (paragraph: [Character], range: Range<Int>, how: String)? {
        let began = DispatchTime.now().uptimeNanoseconds, callsBefore = ax.calls
        var allowed: Bool {
            ax.unanswered == 0 && ax.calls - callsBefore < paragraphCalls
                && DispatchTime.now().uptimeNanoseconds - began < UInt64(paragraphMs) * 1_000_000
        }
        /// An element's role, children and selected range, in one call.
        func ask(_ e: AXUIElement) -> (role: String?, children: [AXUIElement], range: CFRange?) {
            var out: CFArray?
            AXSession.count()
            let names = [kAXRoleAttribute, kAXChildrenAttribute, kAXSelectedTextRangeAttribute] as CFArray
            guard AXSession.answered(AXUIElementCopyMultipleAttributeValues(e, names, [], &out)) == .success,
                  let values = out as? [AnyObject], values.count == 3 else { return (nil, [], nil) }
            var range: CFRange?
            if CFGetTypeID(values[2]) == AXValueGetTypeID() {
                var r = CFRange()
                if AXValueGetValue(values[2] as! AXValue, .cfRange, &r) { range = r }
            }
            return (values[0] as? String, (values[1] as? [AXUIElement]) ?? [], range)
        }
        /// The paragraph's text and the selection in it, when `r` is a real range that is the
        /// selected text and begins and ends between characters.
        func held(_ e: AXUIElement, _ r: CFRange?) -> (paragraph: [Character], range: Range<Int>)? {
            guard let r, r.length > 0, r.location >= 0, r.location != NSNotFound, allowed,
                  let text: String = attribute(e, kAXValueAttribute), r.location + r.length <= text.utf16.count else { return nil }
            let u = text.utf16
            guard let start = u.index(u.startIndex, offsetBy: r.location).samePosition(in: text),
                  let end = u.index(u.startIndex, offsetBy: r.location + r.length).samePosition(in: text) else {
                note("pdf: the paragraph's range splits a character"); return nil
            }
            guard text[start..<end].filter({ !$0.isWhitespace }) == selected.filter({ !$0.isWhitespace }) else {
                note("pdf: the paragraph's selection isn't all of it"); return nil
            }
            let lo = text.distance(from: text.startIndex, to: start)
            return (Array(text), lo..<(lo + text[start..<end].count))
        }
        if let point, let app = ax.app, allowed {
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(appElement, AXSession.answerTimeout)
            var hit: AXUIElement?
            AXSession.count()
            if AXSession.answered(AXUIElementCopyElementAtPosition(appElement, Float(point.x), Float(point.y), &hit)) == .success,
               let hit, allowed {
                let a = ask(hit)
                if a.role == kAXStaticTextRole, let h = held(hit, a.range) { return (h.paragraph, h.range, "the paragraph under the point") }
            }
        }
        var stack = Array(pages.reversed())
        while allowed, let e = stack.popLast() {
            let a = ask(e)
            if !a.children.isEmpty { stack += a.children.reversed(); continue }
            if a.role == kAXStaticTextRole, let h = held(e, a.range) { return (h.paragraph, h.range, "the paragraph that has it") }
        }
        note("pdf: no paragraph says where the selection is (\(ax.calls - callsBefore) calls"
             + (ax.unanswered > 0 ? ", no answer)" : stack.isEmpty ? ")" : ", stopped)"))
        return nil
    }

    /// The PDF open in the view's window, from the window's document path; the last one is kept.
    private static func document(_ container: AXUIElement) -> PDFDocument? {
        guard let window: AXUIElement = attribute(container, kAXWindowAttribute),
              let path: String = attribute(window, kAXDocumentAttribute),
              let url = URL(string: path), url.isFileURL else { note("pdf: no document path"); return nil }
        if let cached = cachedPDF, cached.url == url { return cached.doc }
        guard let d = PDFDocument(url: url) else { note("pdf: couldn't open the file"); return nil }
        cachedPDF = (url, d)
        pagesWithText = [:]
        return d
    }

    /// Whether a page of the kept PDF has text of its own (a scanned page has none), asked once a page.
    private static var pagesWithText: [Int: Bool] = [:]
    private static func hasText(_ doc: PDFDocument, page index: Int) -> Bool {
        if let known = pagesWithText[index] { return known }
        let has = doc.page(at: index)?.string.map { $0.contains { !$0.isWhitespace } } ?? false
        pagesWithText[index] = has
        return has
    }

    // MARK: Copy fallback (only on an explicit click or hotkey)

    /// Sends ⌘C to the front app, reads the copied text, then puts the previous
    /// clipboard back. Works almost everywhere but gives no surrounding context.
    @MainActor private static var copying = false
    @MainActor private static var lateRestore: Task<Void, Never>?

    /// The chain's last source, and the only one with side effects. `earlier` is the pass
    /// that found nothing to read: its steps come first in the report.
    @MainActor
    static func readByCopying(_ q: ReadQuery, after earlier: ReadReport? = nil) async -> ReadReport {
        let began = DispatchTime.now().uptimeNanoseconds
        let outcome = await copy()
        let ms = (earlier?.readMs ?? 0) + Int((DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
        var steps = earlier?.steps ?? []
        var found: Selection?
        switch outcome {
        case .next(let miss): steps.append(ReadStep(source: .clipboard, miss: miss))
        case .found(let s):
            var origin = s.origin
            steps.append(ReadStep(source: .clipboard, miss: nil))
            origin.trigger = q.trigger; origin.steps = steps; origin.tries = earlier?.tries ?? 1; origin.readMs = ms
            found = Selection(passage: s.passage, range: s.range, bounds: s.bounds, origin: origin)
        }
        return ReadReport(selection: found, steps: steps, tries: earlier?.tries ?? 1, readMs: ms, calls: earlier?.calls ?? 0,
                          focusedRole: earlier?.focusedRole)
    }

    /// Refused with `.copyUnsafe` where ⌘C is not copy (`copyAllowed`), as the Windows app
    /// refuses Ctrl+C in a terminal: nothing is sent and the clipboard isn't touched.
    @MainActor
    private static func copy() async -> ReadOutcome {
        guard copyAllowed(in: NSWorkspace.shared.frontmostApplication) else {
            note("copy: not sent, ⌘C isn't copy in this app")
            return .next(.copyUnsafe)
        }
        // One at a time: two would each save and restore the other's ⌘C. And a newer read ends
        // the last one's wait for a late copy, which would otherwise restore over this one.
        guard !copying else { return .next(.busy) }
        copying = true
        defer { copying = false }
        lateRestore?.cancel(); lateRestore = nil
        let pasteboard = NSPasteboard.general
        // A password manager marks what it copies as concealed and clears it later by its
        // change count; putting it back would leave the password on the clipboard for good.
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pasteboard.pasteboardItems ?? [])
            .filter { !$0.types.contains(concealed) }
            .map { item in item.types.compactMap { t in item.data(forType: t).map { (t, $0) } } }
        func restore() {
            pasteboard.clearContents()
            let items = saved.map { pairs -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (type, data) in pairs { item.setData(data, forType: type) }
                return item
            }
            if !items.isEmpty { pasteboard.writeObjects(items) }
        }
        // Held ⌃⌥ (from the hotkey) would turn ⌘C into a different shortcut.
        for _ in 0..<30 where !CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskControl, .maskAlternate, .maskShift]).isEmpty {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let before = pasteboard.changeCount
        postCommandC()
        for _ in 0..<20 where pasteboard.changeCount == before {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard pasteboard.changeCount != before else {
            note("copy: nothing was copied")
            // A slow app may still copy after we stop waiting: put the clipboard back if it does.
            // Only that one copy: more changes mean someone else copied too, so theirs stays.
            lateRestore = Task { @MainActor in
                for _ in 0..<80 {
                    try? await Task.sleep(for: .milliseconds(20))
                    if Task.isCancelled { return }
                    if pasteboard.changeCount == before + 1 { restore(); return }
                    if pasteboard.changeCount != before { return }
                }
            }
            return .next(.copiedNothing)
        }
        let copied = pasteboard.string(forType: .string)
        restore()

        guard let copied, !copied.isEmpty else { return .next(.copiedNotText) }
        let passage = Array(copied)
        return .found(Selection(passage: passage, range: 0..<passage.count, bounds: nil,
                                origin: ReadOrigin(source: .clipboard, context: .none,
                                                   app: NSWorkspace.shared.frontmostApplication?.localizedName)))
    }

    private static func postCommandC() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }

    // MARK: AX helpers

    static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var out: CFTypeRef?
        AXSession.count()
        guard AXSession.answered(AXUIElementCopyAttributeValue(element, name as CFString, &out)) == .success, let out else { return nil }
        return out as? T
    }

    static func parameterized<T>(_ element: AXUIElement, _ name: String, _ param: CFTypeRef?) -> T? {
        guard let param else { return nil }
        var out: CFTypeRef?
        AXSession.count()
        guard AXSession.answered(AXUIElementCopyParameterizedAttributeValue(element, name as CFString, param, &out)) == .success, let out else { return nil }
        return out as? T
    }
}
