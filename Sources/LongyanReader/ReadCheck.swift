import AppKit
import ApplicationServices
import LongyanCore
import WebKit

/// The readers' test (`LongyanReader --read-check`, scripts/read-check.sh). This process puts
/// up a window of its own, far off screen, with a text view, a web page and a few stand-ins
/// that answer Accessibility the way awkward apps do. It makes scripted selections in them
/// and runs the real `SelectionReader` against itself, printing what each read gave.
///
/// It reads no other app, sends no keys and leaves the clipboard alone. The text is its own,
/// so it prints it. The program that runs it (the terminal) needs the Accessibility permission.
///
/// Not covered, because they need a real app or a point on a real screen: Preview's PDFs, the
/// word under the pointer, a spreadsheet cell, and copying.
@MainActor
enum ReadCheck {
    static let sentence = "他靠关系找到了工作。我等一下再给你打电话，好吗？"
    static let html = """
    <html><body style="font-size:18px;width:360px">
    <p id=a>我今天去<b id=b>图书馆</b>看书，然后<a id=l href="#">回家</a>吃饭。</p>
    <p id=p2>第二段从这里开始，后面还有很多字。</p>
    <p id=d>打车去机场要一个小时。他打电话说不来了。</p>
    <p id=r><ruby>你<rt>nǐ</rt></ruby><ruby>好<rt>hǎo</rt></ruby>世界真大。</p>
    <input id=i value="我想喝咖啡再走" style="font-size:18px">
    <div id=v style="writing-mode:vertical-rl;height:120px">竖排的文字也能读吗我们试试看。</div>
    <p id=w>这是一个很长的句子，它会在窄窄的栏里换行，所以选中的词可能正好跨在两行之间，看看位置对不对。</p>
    </body></html>
    """

    static func run() async -> String {
        guard AXIsProcessTrusted() else { return "read check: this program has no Accessibility permission, so nothing can be read" }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()   // until then the process answers no Accessibility questions
        let window = FocusWindow(contentRect: NSRect(x: -5000, y: -5000, width: 420, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        let content = window.contentView!
        let textView = NSTextView(frame: NSRect(x: 0, y: 480, width: 420, height: 220))
        content.addSubview(textView)
        let button = NSButton(title: "OK", target: nil, action: nil)
        button.frame = NSRect(x: 0, y: 440, width: 80, height: 30)
        content.addSubview(button)
        var standIns: [String: StandIn] = [:]
        for (i, kind) in StandIn.Kind.allCases.enumerated() {
            let v = StandIn(kind: kind, frame: NSRect(x: 90 + i * 60, y: 440, width: 50, height: 30))
            content.addSubview(v)
            standIns[kind.rawValue] = v
        }
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 430))
        content.addSubview(web)
        window.orderFrontRegardless()
        let loaded = Loaded()
        web.navigationDelegate = loaded
        web.loadHTMLString(html, baseURL: nil)
        for _ in 0..<100 where !loaded.done { try? await Task.sleep(for: .milliseconds(50)) }

        var out: [String] = []
        /// One read, off the main thread: this process must be free to answer its own questions.
        func read(_ label: String, from start: AXUIElement? = nil, trigger: ReadOrigin.Trigger = .eye, wanted: String? = nil) async {
            try? await Task.sleep(for: .milliseconds(150))
            // The shortcut's point is far off every screen, where there is no element.
            let q = ReadQuery(app: NSRunningApplication.current, trigger: trigger, point: trigger == .hotkey ? CGPoint(x: -9000, y: -9000) : nil,
                              wanted: wanted, start: start)
            let lines = await Self.offMain { Self.shape(q) }
            out.append("== " + label)
            out.append(contentsOf: lines)
        }
        func find(_ role: String, identifier: String? = nil) async -> AXUIElement? {
            for _ in 0..<20 {
                if let e = await Self.offMain({ Self.search(role: role, identifier: identifier) }) { return e }
                try? await Task.sleep(for: .milliseconds(200))   // WebKit builds its tree when first asked
            }
            return nil
        }

        // A text view, as TextEdit has: read through the focused element, the app's own way in.
        window.makeMain(); window.makeKey()
        window.makeFirstResponder(textView)
        func select(_ text: String, _ range: NSRange) { textView.string = text; textView.setSelectedRange(range) }
        select(sentence, NSRange(location: 2, length: 2))
        await read("text view: a word in its sentence")
        select(sentence, NSRange(location: 0, length: (sentence as NSString).length))
        await read("text view: all of the text")
        select(sentence, NSRange(location: 4, length: 0))
        await read("text view: nothing selected")
        select("👨‍👩‍👧 一家人🙂都很高兴。", NSRange(location: 16, length: 2))
        await read("text view: after emoji (offsets are UTF-16)")
        let long = String(repeating: "前面的话说了很多。", count: 50) + "他终于明白了这个道理。" + String(repeating: "后面还有不少话。", count: 50)
        select(long, NSRange(location: 450 + 3, length: 2))
        await read("text view: long text, 300 characters kept either side")
        select("第一行\n第二行有一个词语\n第三行", NSRange(location: 9, length: 2))
        await read("text view: several lines")
        select("Nothing here is Chinese.", NSRange(location: 0, length: 7))
        await read("text view: no Chinese")

        // Elements that give less than a text view does.
        for kind in StandIn.Kind.allCases {
            guard let e = await find(kAXTextAreaRole, identifier: kind.rawValue) else { out.append("== stand-in \(kind.rawValue): not found"); continue }
            await read("stand-in: " + kind.label, from: e)
        }
        if let e = await find(kAXButtonRole) { await read("a button", from: e) } else { out.append("== a button: not found") }

        // A web page, as Safari has: selections are text-marker ranges on the web area.
        func js(_ script: String) async { _ = try? await web.evaluateJavaScript(script) }
        let range = "var s=getSelection();s.removeAllRanges();var r=document.createRange();"
        let cases: [(String, String)] = [
            ("web: a bold word (a whole inline node)", range + "r.selectNodeContents(document.getElementById('b'));s.addRange(r)"),
            ("web: a word in the text after the bold", range + "var t=document.getElementById('a').childNodes[2];r.setStart(t,0);r.setEnd(t,2);s.addRange(r)"),
            ("web: a link's word", range + "r.selectNodeContents(document.getElementById('l'));s.addRange(r)"),
            ("web: across the bold's edge", range + "var p=document.getElementById('a');r.setStart(p.childNodes[0],3);r.setEnd(p.childNodes[2],1);s.addRange(r)"),
            ("web: the start of the second paragraph", range + "var t=document.getElementById('p2').firstChild;r.setStart(t,0);r.setEnd(t,2);s.addRange(r)"),
            ("web: the second of two 打 in a paragraph", range + "var t=document.getElementById('d').firstChild;var k=t.data.lastIndexOf('打');r.setStart(t,k);r.setEnd(t,k+1);s.addRange(r)"),
            ("web: ruby text", range + "var p=document.getElementById('r');r.setStart(p,0);r.setEnd(p,2);s.addRange(r)"),
            ("web: a word after ruby text", range + "var t=document.getElementById('r').childNodes[2];r.setStart(t,0);r.setEnd(t,2);s.addRange(r)"),
            ("web: vertical text", range + "var t=document.getElementById('v').firstChild;r.setStart(t,3);r.setEnd(t,5);s.addRange(r)"),
            ("web: a word on a wrapped line", range + "var t=document.getElementById('w').firstChild;var k=t.data.indexOf('换行');r.setStart(t,k);r.setEnd(t,k+2);s.addRange(r)"),
            ("web: two paragraphs", range + "r.setStart(document.getElementById('p2').firstChild,10);r.setEnd(document.getElementById('d').firstChild,4);s.addRange(r)"),
            ("web: nothing selected", "getSelection().removeAllRanges()"),
        ]
        if let area = await find("AXWebArea") {
            for (label, script) in cases {
                await js(script)
                await read(label, from: area)
            }
            await js("getSelection().removeAllRanges();var i=document.getElementById('i');i.focus();i.setSelectionRange(3,5)")
            if let field = await find(kAXTextFieldRole) { await read("web: in a text field", from: field) } else { out.append("== web: in a text field: not found") }
        } else {
            out.append("== web: no web area")
        }
        // What the chain does with what a source found: the shortcut and Services each turn
        // some text down.
        window.makeFirstResponder(textView)
        select(sentence, NSRange(location: 2, length: 2))
        await read("shortcut: a word in its sentence", trigger: .hotkey)
        await read("Services: handed the selected word", trigger: .service, wanted: " 关系\n")
        await read("Services: handed other text than is selected", trigger: .service, wanted: "打电话")
        select(sentence, NSRange(location: 4, length: 0))
        await read("shortcut: nothing selected, and no element under the pointer", trigger: .hotkey)
        await read("Services: nothing selected", trigger: .service, wanted: "打电话")
        select("Nothing here is Chinese.", NSRange(location: 0, length: 7))
        await read("shortcut: a selection with no Chinese", trigger: .hotkey)
        window.orderOut(nil)
        await read("no window, so no focused element")
        await read("Services: no focused element", trigger: .service, wanted: "打电话")
        return out.joined(separator: "\n")
    }

    // MARK: Off the main thread

    nonisolated private static func offMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: work()) } }
    }

    /// What one read gave, as lines. Positions on screen are left out: the window is nowhere.
    nonisolated private static func shape(_ q: ReadQuery) -> [String] {
        var lines: [String] = []
        let read = SelectionReader.read(q)
        if let s = read.selection {
            let marked = String(s.passage[..<s.range.lowerBound]) + "【" + s.text + "】" + String(s.passage[s.range.upperBound...])
            lines.append("selection: " + marked.replacingOccurrences(of: "\n", with: "⏎"))
            lines.append("  \(s.range.count) of \(s.passage.count) characters, source \(s.origin.source.rawValue), context \(s.origin.context.rawValue), "
                         + "bounds \(s.bounds == nil ? "none" : "yes"), app \(s.origin.app ?? "-")")
        } else if read.nothingSelected {
            lines.append("nothing selected")
        } else {
            lines.append("unreadable, \(read.unreadableMayBeText ? "may be text" : "not text")")
        }
        let notes = SelectionReader.trace.map { $0.hasPrefix("bounds dropped") ? "bounds dropped" : $0 }
        lines.append("  notes: " + (notes + (q.trigger == .hotkey ? TextCapture.trace : [])).joined(separator: " | "))
        let steps = read.steps.map { $0.source.rawValue + ":" + ($0.miss?.rawValue ?? "found") }.joined(separator: " ")
        lines.append("  steps: \(steps) | \(read.calls) calls | trigger \(read.selection?.origin.trigger.rawValue ?? "-")"
                     + (read.selection.map { $0.origin.steps != read.steps || $0.origin.tries != read.tries || $0.origin.readMs != read.readMs } == true ? " | ORIGIN DIFFERS" : ""))
        return lines
    }

    /// The first element of this process with `role` (and `identifier`), breadth first.
    nonisolated private static func search(role: String, identifier: String?) -> AXUIElement? {
        let app = AXUIElementCreateApplication(getpid())
        AXUIElementSetMessagingTimeout(app, 1)
        var queue: [AXUIElement] = SelectionReader.attribute(app, kAXWindowsAttribute) ?? []
        var seen = 0
        while !queue.isEmpty, seen < 3000 {
            let e = queue.removeFirst()
            seen += 1
            if (SelectionReader.attribute(e, kAXRoleAttribute) as String?) == role,
               identifier == nil || (SelectionReader.attribute(e, "AXIdentifier") as String?) == identifier { return e }
            queue += (SelectionReader.attribute(e, kAXChildrenAttribute) as [AXUIElement]?) ?? []
        }
        return nil
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    }
}

/// A window with no title bar can't hold the focus unless it says it can.
private final class FocusWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// A text element that answers only some of Accessibility's questions, as some apps do.
private final class StandIn: NSView {
    enum Kind: String, CaseIterable {
        case selectedOnly, emptySelectedOnly, rangeNoString, rangeOnly, emptyRange, rangePastEnd

        var label: String {
            switch self {
            case .selectedOnly: "says what is selected and nothing else"
            case .emptySelectedOnly: "says nothing is selected, and nothing else"
            case .rangeNoString: "gives the range and the selected text, not the text around it"
            case .rangeOnly: "gives the range and no text at all"
            case .emptyRange: "gives an empty range"
            case .rangePastEnd: "gives a range past the end of its text"
            }
        }
    }
    let kind: Kind
    let text = "他靠关系找到了工作。" as NSString

    init(kind: Kind, frame: NSRect) {
        self.kind = kind
        super.init(frame: frame)
        setAccessibilityIdentifier(kind.rawValue)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilitySelectedText() -> String? { kind == .emptySelectedOnly ? "" : "关系" }
    override func accessibilitySelectedTextRange() -> NSRange {
        switch kind {
        case .emptyRange: NSRange(location: 2, length: 0)
        case .rangePastEnd: NSRange(location: 8, length: 6)
        default: NSRange(location: 2, length: 2)
        }
    }
    override func accessibilityNumberOfCharacters() -> Int { text.length }
    override func accessibilityString(for range: NSRange) -> String? {
        range.location + range.length <= text.length ? text.substring(with: range) : nil
    }
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        let range = #selector(NSAccessibilityProtocol.accessibilitySelectedTextRange)
        let selected = #selector(NSAccessibilityProtocol.accessibilitySelectedText)
        let string = #selector(NSAccessibilityProtocol.accessibilityString(for:))
        let count = #selector(NSAccessibilityProtocol.accessibilityNumberOfCharacters)
        let textual = [range, selected, string, count, #selector(NSAccessibilityProtocol.accessibilityFrame(for:)),
                       #selector(NSAccessibilityProtocol.accessibilityValue), #selector(NSAccessibilityProtocol.accessibilityVisibleCharacterRange)]
        guard textual.contains(selector) else { return super.isAccessibilitySelectorAllowed(selector) }
        switch kind {
        case .selectedOnly, .emptySelectedOnly: return selector == selected
        case .rangeNoString: return selector == range || selector == selected
        case .rangeOnly: return selector == range
        case .emptyRange, .rangePastEnd: return [range, selected, string, count].contains(selector)
        }
    }
}
