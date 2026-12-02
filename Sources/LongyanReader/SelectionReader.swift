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
    /// Where the mouse let go (the eye) or the pointer is (the shortcut), in CG space. Today
    /// only the shortcut's word-under-the-pointer sources use it.
    var point: CGPoint? = nil
    /// Services: the text the system handed over. A selection that isn't this text is passed.
    var wanted: String? = nil
    /// Read from this element instead of the focused one (the read check, ReadCheck.swift).
    var start: AXUIElement? = nil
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
    /// Passes down the chain: 1 until a retry exists (design 15 §1.5).
    let tries: Int
    let readMs: Int
    /// Accessibility calls made, against `AXSession.callBudget`.
    let calls: Int
    /// The focused element's role; nil when the app named none.
    let focusedRole: String?

    /// Nothing is selected: a source reached a text element and it said "empty".
    var nothingSelected: Bool { selection == nil && steps.contains { $0.miss == .emptySelection } }
    /// Whether an unreadable selection may still be text, so the eye is worth showing.
    /// (Step 3f moves this to `EyePolicy` in the core.)
    var unreadableMayBeText: Bool { focusedRole.map { !SelectionReader.notTextRoles.contains($0) } ?? true }
    var overBudget: Bool { calls > AXSession.callBudget || readMs > AXSession.msBudget }

    /// The same read with its text replaced (the eye drops a position it doesn't trust).
    func with(_ selection: Selection?) -> ReadReport {
        ReadReport(selection: selection, steps: steps, tries: tries, readMs: readMs, calls: calls, focusedRole: focusedRole)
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
    /// main thread. Counted and reported for now; step 3c stops a pass that goes over.
    static let callBudget = 40, msBudget = 150
    /// Accessibility calls the readers have made since launch; a session counts from where it began.
    static var callsMade = 0
    static func count(_ n: Int = 1) { callsMade += n }

    let app: NSRunningApplication?
    let focused: AXUIElement?
    let focusedRole: String?
    /// Why there is no focused element to read from.
    let noFocus: ReadMiss
    private(set) var steps: [ReadStep] = []
    private let began = DispatchTime.now().uptimeNanoseconds
    private let callsBefore = AXSession.callsMade

    var calls: Int { Self.callsMade - callsBefore }
    var ms: Int { Int((DispatchTime.now().uptimeNanoseconds - began) / 1_000_000) }

    init(_ q: ReadQuery) {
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
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.3)
        SelectionReader.prepare(app)

        // A busy app's timeout also lands here; step 3b tells the two apart for its retry.
        guard let focused: AXUIElement = q.start ?? SelectionReader.attribute(appElement, kAXFocusedUIElementAttribute) else {
            SelectionReader.note("no focused element in \(app.localizedName ?? "?")")
            self.focused = nil; focusedRole = nil; noFocus = .noFocus
            return
        }
        let role: String = SelectionReader.attribute(focused, kAXRoleAttribute) ?? "?"
        self.focused = focused; focusedRole = role; noFocus = .noFocus
        SelectionReader.note("focused \(role) in \(app.localizedName ?? "?")")
    }

    /// `source` was asked and passed.
    func passed(_ source: ReadOrigin.Source, _ miss: ReadMiss) { steps.append(ReadStep(source: source, miss: miss)) }

    /// The pass's report. Found text gets the steps, with its own source as the last one.
    func report(_ found: Selection?, tries: Int = 1) -> ReadReport {
        let ms = self.ms
        guard let found else {
            return ReadReport(selection: nil, steps: steps, tries: tries, readMs: ms, calls: calls, focusedRole: focusedRole)
        }
        var origin = found.origin
        origin.steps = steps + [ReadStep(source: origin.source, miss: nil)]
        origin.tries = tries; origin.readMs = ms
        return ReadReport(selection: Selection(passage: found.passage, range: found.range, bounds: found.bounds, origin: origin),
                          steps: origin.steps, tries: tries, readMs: ms, calls: calls, focusedRole: focusedRole)
    }
}

/// The readers, as one ordered chain of sources. Screen points use the global CoreGraphics
/// space: origin at the top-left of the primary display, y growing downward (what
/// Accessibility expects).
///
/// This is today's readers in today's order with today's results (design 15 step 3a): what
/// changed is that every source answers "found" or "next, because…" and the chain keeps the
/// answers. Where a reader gives up early today the chain still does, at the places marked
/// "3b" to "3f" below, which are where those steps change it.
enum SelectionReader {
    /// Why the last read failed, in words; written to the lookup log.
    static var trace: [String] = []

    /// Roles that hold things other than text (files, rows, controls). A drag there selects
    /// those, so an unreadable "selection" in one isn't text worth offering to look up.
    fileprivate static let notTextRoles: Set<String> = [
        kAXListRole, kAXOutlineRole, kAXBrowserRole, kAXImageRole, kAXButtonRole, kAXCheckBoxRole,
        kAXRadioButtonRole, kAXSliderRole, kAXScrollBarRole, kAXSplitterRole, kAXToolbarRole,
        kAXMenuRole, kAXMenuBarRole, kAXMenuItemRole, kAXPopUpButtonRole, kAXTabGroupRole,
        kAXWindowRole, "AXDockItem", kAXColumnRole, kAXRowRole,
    ]
    fileprivate static func note(_ s: String) { trace.append(s) }

    // MARK: The chain (Accessibility only: no side effects)

    /// The sources that read a selection, in order. All three start from the focused element.
    /// 3c puts `pointed` first and `window` after `focused`; 3d adds the Chromium climb inside
    /// the marker read; 3b moves `selectedOnly`'s early copy in `FocusedSource` down here.
    private static func selectionSources(_ ax: AXSession) -> [any TextSource] {
        var sources: [any TextSource] = [FocusedSource()]
        if ax.app?.bundleIdentifier == "com.apple.Preview" { sources.append(PDFSource()) }
        sources.append(SelectedOnlySource())
        return sources
    }

    /// The shortcut with nothing selected: the word under the pointer, else a spreadsheet cell.
    private static let pointerSources: [any TextSource] = [PointerSource(), CellSource()]

    /// Whether `miss` ends the reading of a selection, the sources after it unasked. Today an
    /// empty selection does: the focused element said "nothing selected" and nothing else is
    /// asked. 3b deletes this ("no source can end the read").
    private static func endsSelectionRead(_ miss: ReadMiss) -> Bool { miss == .emptySelection }

    /// One pass down the chain.
    static func read(_ q: ReadQuery) -> ReadReport {
        trace = []
        let ax = AXSession(q)
        var found: Selection?
        chain: for source in selectionSources(ax) {
            switch source.read(q, ax) {
            case .found(let read):
                let s = checked(read, ax)
                // Text the trigger didn't ask for. Today that ends the selection sources too
                // (3b: the next source is asked instead).
                if let wanted = q.wanted, s.text.trimmingCharacters(in: .whitespacesAndNewlines) != wanted.trimmingCharacters(in: .whitespacesAndNewlines) {
                    ax.passed(s.origin.source, .notWanted)
                } else if q.trigger == .hotkey, LookupPlan.worth(s) == .noChinese {
                    ax.passed(s.origin.source, .notText)   // the shortcut then tries the word under the pointer
                } else {
                    found = s
                }
                break chain
            case .next(let miss):
                ax.passed(source.id, miss)
                if endsSelectionRead(miss) { break chain }
            }
        }
        if found == nil, q.trigger == .hotkey {
            for source in pointerSources {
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
        // 3b: `readRetrying` runs a second pass here when a miss is `retryable`.
        return ax.report(found)
    }

    /// Some apps report an empty rectangle at the screen's corner, or one relative to their
    /// window. Such a position is dropped, so the card opens by the pointer instead.
    /// (3b adds the test that the position is near `q.point`, which today only the eye makes.)
    private static func checked(_ s: Selection, _ ax: AXSession) -> Selection {
        guard let b = s.bounds, let focused = ax.focused else { return s }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let onScreen = NSRect(x: b.minX, y: primaryHeight - b.maxY, width: b.width, height: b.height)
        var plausible = b.width >= 1 && b.height >= 1 && NSScreen.screens.contains { $0.frame.intersects(onScreen) }
        if plausible, let window = windowFrame(of: focused), !window.intersects(b) { plausible = false }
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
            let web = webSelection(focused, app: ax.app?.localizedName)
            if case .next(let miss) = web, miss != .emptySelection { return nativeSelection(focused, app: ax.app?.localizedName, ax) }
            return web
        }
    }

    /// Preview: the selected text found again in the PDF's own text. Only asked in Preview.
    /// (3e: the page and the match under the point, not the first of each.)
    private struct PDFSource: TextSource {
        let id = ReadOrigin.Source.pdf
        func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome {
            guard let focused = ax.focused else { return .next(ax.noFocus) }
            return pdfSelection(focused, app: ax.app?.localizedName)
        }
    }

    /// Some apps only say what is selected, not where: still better than copying.
    private struct SelectedOnlySource: TextSource {
        let id = ReadOrigin.Source.selectedOnly
        func read(_ q: ReadQuery, _ ax: AXSession) -> ReadOutcome {
            guard let focused = ax.focused else { return .next(ax.noFocus) }
            guard let selected: String = attribute(focused, kAXSelectedTextAttribute) else { return .next(.noSelection) }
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
    static func prepare(_ app: NSRunningApplication) {
        guard AXIsProcessTrusted() else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        let id = app.bundleIdentifier ?? ""
        // An app still starting up can accept the switch and then reset it (Pages does), so
        // it's read back every time: one quick query.
        if chromiumBrowsers.contains(id) || iWork.contains(id) {
            AXUIElementSetMessagingTimeout(element, 0.3)
            var value: CFTypeRef?
            let on = AXUIElementCopyAttributeValue(element, "AXEnhancedUserInterface" as CFString, &value) == .success
                && (value as? Bool) == true
            AXSession.count()
            if !on { AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue); AXSession.count() }
        }
        guard !preparedPIDs.contains(app.processIdentifier) else { return }
        // An app not ready yet (just launched) is tried again next time.
        AXSession.count()
        if AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
            preparedPIDs.insert(app.processIdentifier)
        }
    }

    /// Text fields, TextEdit, Notes, Pages, Preview: selection as a character range.
    private static func nativeSelection(_ element: AXUIElement, app: String?, _ ax: AXSession) -> ReadOutcome {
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
        var text: String? = parameterized(element, kAXStringForRangeParameterizedAttribute, AXValueCreate(.cfRange, &window))
        var selStart = sel.location - start
        var origin = ReadOrigin(source: .focused, context: .block, app: app)
        if text == nil, let selected: String = attribute(element, kAXSelectedTextAttribute) {
            // The text around the range can't be read, so the selected text is given alone,
            // here, before the PDF source is asked (00-known #2). 3b takes this out: the
            // answer becomes `.next(.noRange)` and `SelectedOnlySource`, last, does this.
            text = selected      // no context available, just the selection
            selStart = 0
            origin = ReadOrigin(source: .selectedOnly, context: .none, app: app)
        }
        guard let text else { note("native: no text for range"); return .next(.noRange) }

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
        if origin.source == .selectedOnly { ax.passed(.focused, .noRange) }   // the step the early copy stands in for
        return .found(Selection(passage: passage, range: lo..<(lo + selected.count), bounds: bounds, origin: origin))
    }

    /// Web pages (Safari, Chrome): selection as a text-marker range.
    private static func webSelection(_ focused: AXUIElement, app: String?) -> ReadOutcome {
        // The selection lives on the web area; walk up from the focused element to find it.
        var element: AXUIElement? = focused
        var markerRange: CFTypeRef?
        var depth = 0   // a buggy app's parent chain can loop
        while let e = element, markerRange == nil, depth < 64 {
            markerRange = attribute(e, "AXSelectedTextMarkerRange")
            if markerRange == nil { element = attribute(e, kAXParentAttribute) }
            depth += 1
        }
        guard let e = element, let range = markerRange, CFGetTypeID(range) == AXTextMarkerRangeGetTypeID() else {
            note("web: no text-marker selection")
            return .next(.noSelection)
        }
        guard let selected: String = parameterized(e, "AXStringForTextMarkerRange", range), !selected.isEmpty else {
            note("web: empty selection")
            return .next(.emptySelection)   // also when the marker range's text can't be read
        }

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
            if let found = Passages.nearest(selected, in: Array(text), to: prefix?.count) {
                passageText = text
                lo = found
                context = .block
                break
            }
        }
        var bounds: CGRect?
        if let b: AXValue = parameterized(e, "AXBoundsForTextMarkerRange", range) {
            var r = CGRect.zero
            if AXValueGetValue(b, .cgRect, &r) { bounds = r }
        }
        note("web: \(selected.count) chars selected, context \(passageText.count)")
        return .found(Selection(passage: Array(passageText), range: lo..<(lo + selected.count), bounds: bounds,
                                origin: ReadOrigin(source: .focused, context: context, app: app)))
    }

    // MARK: Preview PDFs

    /// Preview reports the selected text but not where it is. It does report the open
    /// file and which page holds the selection, so read the surrounding text from the
    /// PDF itself with PDFKit.
    private static var cachedPDF: (url: URL, doc: PDFDocument)?
    private static func pdfSelection(_ container: AXUIElement, app: String?) -> ReadOutcome {
        guard let selected: String = attribute(container, kAXSelectedTextAttribute) else { return .next(.noSelection) }
        if selected.isEmpty { return .next(.emptySelection) }
        guard let window: AXUIElement = attribute(container, kAXWindowAttribute),
              let path: String = attribute(window, kAXDocumentAttribute),
              let url = URL(string: path), url.isFileURL else { note("pdf: no document path"); return .next(.noDocument) }

        // The page holding the selection (visible pages first).
        let visible: [AXUIElement] = attribute(container, kAXVisibleChildrenAttribute) ?? []
        let all: [AXUIElement] = visible.isEmpty ? (attribute(container, kAXChildrenAttribute) ?? []) : visible
        let page = all.first { (attribute($0, kAXSelectedTextAttribute) as String?).map { !$0.isEmpty } ?? false }
        guard let page, let index: Int = attribute(page, "AXPageIndex") else { note("pdf: no page with the selection"); return .next(.notFound) }

        let doc: PDFDocument
        if let cached = cachedPDF, cached.url == url { doc = cached.doc }
        else {
            guard let d = PDFDocument(url: url) else { note("pdf: couldn't open the file"); return .next(.noDocument) }
            doc = d
            cachedPDF = (url, d)
        }
        guard let pageText = doc.page(at: index)?.string else { note("pdf: page \(index) has no text"); return .next(.notFound) }
        let text = Passages.joinLines(pageText)
        guard let found = Passages.find(selected, in: Array(text)) else { note("pdf: selection not found on page \(index)"); return .next(.notFound) }

        // Keep up to 300 characters either side.
        let chars = Array(text)
        let lo = max(0, found.lowerBound - 300), hi = min(chars.count, found.upperBound + 300)
        note("pdf: page \(index), \(found.count) chars selected")
        return .found(Selection(passage: Array(chars[lo..<hi]), range: (found.lowerBound - lo)..<(found.upperBound - lo),
                                bounds: nil, origin: ReadOrigin(source: .pdf, context: .block, app: app)))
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

    /// (3f: refused with `.copyUnsafe` where ⌘C is not copy, as the Windows app does.)
    @MainActor
    private static func copy() async -> ReadOutcome {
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
        guard AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success, let out else { return nil }
        return out as? T
    }

    static func parameterized<T>(_ element: AXUIElement, _ name: String, _ param: CFTypeRef?) -> T? {
        guard let param else { return nil }
        var out: CFTypeRef?
        AXSession.count()
        guard AXUIElementCopyParameterizedAttributeValue(element, name as CFString, param, &out) == .success, let out else { return nil }
        return out as? T
    }
}
