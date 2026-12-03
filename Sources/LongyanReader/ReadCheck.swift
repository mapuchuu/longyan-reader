import AppKit
import ApplicationServices
import LongyanCore
import PDFKit
import WebKit

/// The readers' test (`LongyanReader --read-check`, scripts/read-check.sh). This process puts
/// up a window of its own, far off screen, with a text view, a web page and a few stand-ins
/// that answer Accessibility the way awkward apps do. It makes scripted selections in them
/// and runs the real `SelectionReader` against itself, printing what each read gave.
///
/// It reads no other app, sends no keys and leaves the clipboard alone. The text is its own,
/// so it prints it. The program that runs it (the terminal) needs the Accessibility permission.
///
/// Not covered, because they need a real app or a point on a real screen: Preview itself (a
/// stand-in answers as its PDF view does, over samples/passages.pdf), a web page's first read
/// (here the focus never reaches the page, so every web read starts from its element), the
/// word under the pointer, the roles under the pointer where the eye is offered for a selection
/// nothing could read, a spreadsheet cell, and copying.
///
/// Chromium is not here either. A stand-in page answers as report 07 measured Chrome, Discord
/// and Claude answering: the "paragraph" at a marker is the one text node it is in. Its
/// trees are made up to the shapes that report describes; the real apps are for a person.
///
/// A process is never timed out asking itself, so the busy app is a second copy of this
/// program (`LONGYAN_READ_CHECK_PART=busy`): one window off screen, one element that takes
/// 0.4 s over its first question, gone when this one ends.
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
    <div id=g role=list tabindex=-1 aria-label=msgs><div id=gi role=listitem>他靠关系找到了工作。</div></div>
    <div id=rw role=row tabindex=-1><span id=rwt>我们明天一起去公园散步。</span></div>
    <p id=w>这是一个很长的句子，它会在窄窄的栏里换行，所以选中的词可能正好跨在两行之间，看看位置对不对。</p>
    <ul><li id=u1>外长城自西向东。</li></ul><ol><li id=o1>城门和城楼都在这里。</li></ol>
    <p id=e style="width:100px">长城是古代中国修建的军事工程。</p>
    </body></html>
    """

    static func run() async -> String {
        let part = ProcessInfo.processInfo.environment["LONGYAN_READ_CHECK_PART"] ?? ""
        if part == "busy" { return await busyApp() }
        if part.hasPrefix("inline:") {
            // Not part of the check: it reads another app. For the hands-on pass (see `inlineProbe`).
            let bundleID = String(part.dropFirst(7))
            guard AXIsProcessTrusted() else { return "inline probe: this program has no Accessibility permission" }
            guard let other = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return "inline probe: \(bundleID) isn't running" }
            return await offMain {
                let element = AXUIElementCreateApplication(other.processIdentifier)
                AXUIElementSetMessagingTimeout(element, 0.5)
                return "inline probe, \(bundleID): " + inlineProbe(SelectionReader.attribute(element, kAXWindowsAttribute) ?? [])
            }
        }
        // The block chooser first: string work, which needs no permission (PassagesCheck.swift).
        let chooser = PassagesCheck.run()
        var out = ["== the block chooser: \(chooser.failures == 0 ? "passed" : "\(chooser.failures) FAILED")"] + chooser.report.map { "  " + $0 }
        // Then the eye policy on recorded roles: also no permission (EyePolicyCheck.swift).
        let policy = EyePolicyCheck.run()
        out += ["== the eye policy: \(policy.failures == 0 ? "passed" : "\(policy.failures) FAILED")"] + policy.report.map { "  " + $0 }
        guard AXIsProcessTrusted() else {
            return (out + ["read check: this program has no Accessibility permission, so nothing can be read"]).joined(separator: "\n")
        }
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
        let deep = FakeHost(frame: NSRect(x: 0, y: 432, width: 40, height: 6))
        deep.top = Fake.chain(levels: 20, innermost: "deep")
        content.addSubview(deep)
        let pdf = FakeHost(frame: NSRect(x: 50, y: 432, width: 40, height: 6))
        pdf.top = Fake.pdfView(in: window, selected: "海禁", identifier: "pdf")
        content.addSubview(pdf)
        let pdfEnglish = FakeHost(frame: NSRect(x: 150, y: 432, width: 40, height: 6))
        pdfEnglish.top = Fake.pdfView(in: window, selected: "Reader", identifier: "pdf-en")
        content.addSubview(pdfEnglish)
        // 海禁 is twice in the file; the selection is the second, in the paragraph that says so.
        let pdfTwice = FakeHost(frame: NSRect(x: 300, y: 432, width: 40, height: 6))
        pdfTwice.top = Fake.pdfView(in: window, selected: "海禁", identifier: "pdf-twice",
                                    paragraphs: [("5. 明朝实行海禁，闭关锁国。", nil), ("明朝实行海禁，闭关锁国，导致中国错过了工业革命。", NSRange(location: 4, length: 2))])
        content.addSubview(pdfTwice)
        // The view shows page 1 (no text); the selection is on page 0, scrolled out of view.
        let pdfAway = FakeHost(frame: NSRect(x: 350, y: 432, width: 40, height: 6))
        pdfAway.top = Fake.pdfView(in: window, selected: "分拣包裹", identifier: "pdf-away", pageIndex: 1)
        content.addSubview(pdfAway)
        let pdfAwayTwice = FakeHost(frame: NSRect(x: 400, y: 432, width: 40, height: 6))
        pdfAwayTwice.top = Fake.pdfView(in: window, selected: "他靠关系", identifier: "pdf-away-twice", pageIndex: 1)
        content.addSubview(pdfAwayTwice)
        let pdfNothing = FakeHost(frame: NSRect(x: 250, y: 432, width: 40, height: 6))
        pdfNothing.top = Fake.pdfView(in: window, selected: nil, identifier: "pdf-none")
        content.addSubview(pdfNothing)
        let chromium = FakeHost(frame: NSRect(x: 100, y: 432, width: 40, height: 6))
        // Finder's list of files: rows of names, a row selected, no selected text anywhere.
        let files = FakeHost(frame: NSRect(x: 200, y: 432, width: 40, height: 6))
        files.top = Fake.fileList(identifier: "files")
        content.addSubview(files)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 430))
        content.addSubview(web)
        window.orderFrontRegardless()
        let loaded = Loaded()
        web.navigationDelegate = loaded
        web.loadHTMLString(html, baseURL: nil)
        for _ in 0..<100 where !loaded.done { try? await Task.sleep(for: .milliseconds(50)) }

        /// One read, off the main thread: this process must be free to answer its own questions.
        /// `retrying` goes through `readRetrying` (a short wait, so the check stays quick);
        /// `acted` says the user pressed, typed or scrolled before the second pass; `switched`,
        /// that another app came forward (a switch of Space).
        func read(_ label: String, from start: AXUIElement? = nil, in app: NSRunningApplication? = nil, trigger: ReadOrigin.Trigger = .eye,
                  wanted: String? = nil, appID: String? = nil, retrying: Bool = false, acted: Bool = false, switched: Bool = false) async {
            try? await Task.sleep(for: .milliseconds(150))
            TextCapture.trace = []   // only the pointer sources reset it; a read that skips them would print the last one's
            // The shortcut's point is far off every screen, where there is no element.
            let q = ReadQuery(app: app ?? NSRunningApplication.current, trigger: trigger, point: trigger == .hotkey ? CGPoint(x: -9000, y: -9000) : nil,
                              wanted: wanted, start: start, appID: appID)
            let report: ReadReport
            let began = DispatchTime.now().uptimeNanoseconds
            if retrying {
                // The app in front is the one read, unless another `switched` in before the second pass.
                var passes = 0
                report = await SelectionReader.readRetrying(q, wait: .milliseconds(250), moved: { acted }, front: { switched && passes > 0 ? nil : q.app }) { q in
                    passes += 1
                    return await Self.offMain { SelectionReader.read(q) }
                }
            } else {
                report = await Self.offMain { SelectionReader.read(q) }
            }
            let took = Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
            // As the eye decides it for a read that found nothing, from the focus alone: the
            // window is off every screen, where the app has nothing at any point (the roles
            // under a pointer are in the eye policy's own cases, above).
            let eye = report.selection == nil ? SelectionReader.offersEye(report, at: nil, in: q.app, gaveChineseByCopy: false) : nil
            out.append("== " + label)
            out.append(contentsOf: Self.shape(report, q, eye: eye))
            if ProcessInfo.processInfo.environment["LONGYAN_READ_TIMES"] == "1" {
                out[out.count - 1] += String(format: " | %.1f ms", took - (report.tries > 1 ? 250 : 0))
            }
        }
        func find(_ role: String, identifier: String? = nil) async -> AXUIElement? {
            for _ in 0..<20 {
                if let e = await Self.offMain({ Self.search(getpid(), role: role, identifier: identifier) }) { return e }
                try? await Task.sleep(for: .milliseconds(200))   // WebKit builds its tree when first asked
            }
            return nil
        }

        func js(_ script: String) async { _ = try? await web.evaluateJavaScript(script) }
        let range = "var s=getSelection();s.removeAllRanges();var r=document.createRange();"
        window.makeMain(); window.makeKey()

        // A text view, as TextEdit has: read through the focused element, the app's own way in.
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
        for kind in StandIn.Kind.plain {
            guard let e = await find(kAXTextAreaRole, identifier: kind.rawValue) else { out.append("== stand-in \(kind.rawValue): not found"); continue }
            await read("stand-in: " + kind.label, from: e)
        }
        if let e = await find(kAXButtonRole) { await read("a button", from: e) } else { out.append("== a button: not found") }
        // The focus rules text out (EyePolicy.ruledOut): the chain isn't walked, nor a second pass made.
        if let e = await find(kAXListRole, identifier: "files") {
            await read("Finder-like: a drag over files in a list (the eye)", from: e, retrying: true)
            await read("Finder-like: the same, by the shortcut", from: e, trigger: .hotkey, retrying: true)
        } else { out.append("== Finder-like: no list") }

        // A web page, as Safari has: selections are text-marker ranges on the web area.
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
            // WebKit puts the item's marker ("• ", "1. ") in front of a selection that starts the item.
            ("web: a list item's first word", range + "var t=document.getElementById('u1').firstChild;r.setStart(t,0);r.setEnd(t,2);s.addRange(r)"),
            ("web: a numbered item's first word", range + "var t=document.getElementById('o1').firstChild;r.setStart(t,0);r.setEnd(t,2);s.addRange(r)"),
            // WebKit counts a selection that ends where a line wraps one character short.
            ("web: the last word of a line", "var s=getSelection();var t=document.getElementById('e').firstChild;s.collapse(t,0);s.modify('extend','forward','lineboundary');"
                + "var k=s.focusOffset;s.removeAllRanges();var r=document.createRange();r.setStart(t,k-2);r.setEnd(t,k);s.addRange(r)"),
            // The same line's end with nothing selected: a caret there stays nothing.
            ("web: the caret at the end of a line", "var s=getSelection();var t=document.getElementById('e').firstChild;s.collapse(t,0);s.modify('move','forward','lineboundary')"),
        ]
        if let area = await find("AXWebArea") {
            for (label, script) in cases {
                await js(script)
                await read(label, from: area)
            }
            // The same page read as a Chromium app's would be: the climb is made and changes
            // nothing, since WebKit's paragraph is already the block.
            await js(cases[1].1)
            await read("web, read as Chromium is: a word in the text after the bold", from: area, appID: "org.chromium.Chromium")
            // Chat and mail pages focus the list or row around a message on a click (review 30
            // N1): a role that rules text out, and the page's selection is still read through it.
            for (id, inner, role) in [("g", "gi", "AXList"), ("rw", "rwt", "AXRow")] {
                await js("document.getElementById('\(id)').focus();" + range + "var t=document.getElementById('\(inner)').firstChild;r.setStart(t,2);r.setEnd(t,4);s.addRange(r)")
                if let e = await find(role, identifier: id) {
                    await read("web: the focus on a \(role), a word selected inside it (the eye)", from: e)
                    await read("web: the same, by the shortcut", from: e, trigger: .hotkey)
                } else { out.append("== web: no \(role)") }
                await read("web: the same, the app's own focus (never reaches the page here)")
            }
            await js("getSelection().removeAllRanges();var i=document.getElementById('i');i.focus();i.setSelectionRange(3,5)")
            if let field = await find(kAXTextFieldRole) { await read("web: in a text field", from: field) } else { out.append("== web: in a text field: not found") }
        } else {
            out.append("== web: no web area")
        }
        // Chromium, by a stand-in (see the top of the file): the paragraph at the selection is
        // one text node, so the reader climbs to the block that holds the sentence.
        content.addSubview(chromium)
        for page in FakePage.cases {
            chromium.top = page.root
            guard let e = await find(page.startRole, identifier: "start") else { out.append("== chromium: \(page.label): no page"); continue }
            await read("chromium: " + page.label, from: e, appID: page.appID)
        }
        // Report 07's count, on a stand-in page with a little of each shape.
        let mixed = FakePage.mixed
        chromium.top = mixed.root
        if let e = await find("AXWebArea", identifier: "start") {
            out.append("== chromium: the inline probe on a stand-in page")
            out.append("  " + (await Self.offMain { Self.inlineProbe([e]) }))
        } else { out.append("== chromium: the inline probe: no page") }
        chromium.removeFromSuperview()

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

        // Nothing ends the read: the focused element saying "empty" is one answer, not the last.
        // The page has a selection and the focus is in another field (07's wk/wkh case): the
        // sources that start from the focus find nothing, and say so one by one.
        await js(range + "r.selectNodeContents(document.getElementById('b'));s.addRange(r)")
        window.makeFirstResponder(textView)
        select(sentence, NSRange(location: 4, length: 0))
        await read("focus elsewhere: the page has a selection, the text view has the focus")
        await read("focus elsewhere: the same, by the shortcut", trigger: .hotkey)
        await js("getSelection().removeAllRanges()")

        // Preview's PDF view gives the range and the selected text, not the text around it. The
        // sentence comes from the file, before the selected text alone is settled for.
        window.representedURL = URL(fileURLWithPath: "samples/passages.pdf").absoluteURL
        if let e = await find(kAXGroupRole, identifier: "pdf") {
            await read("stand-in: Preview's PDF view (the range and the selected text; the pages say which holds it)", from: e, appID: "com.apple.Preview")
            await read("stand-in: the same element in an app that isn't Preview", from: e)
        } else { out.append("== stand-in: no PDF view") }
        if let e = await find(kAXGroupRole, identifier: "pdf-twice") {
            await read("stand-in: Preview's PDF view, a word twice in view: the copy its paragraph says", from: e, appID: "com.apple.Preview")
        } else { out.append("== stand-in: no PDF view with paragraphs") }
        // The selection's page out of view: a file of the sample page and a page with no text
        // after it, the view showing the second.
        let twoPages = FileManager.default.temporaryDirectory.appendingPathComponent("longyan-read-check-two-pages-\(getpid()).pdf")
        let blank = NSImage(size: NSSize(width: 200, height: 100), flipped: false) { r in NSColor.white.setFill(); r.fill(); return true }
        // (Written again by PDFKit, some characters of the sample come back as Kangxi radicals,
        // 工 as ⼯: the selections here avoid them.)
        let both = PDFDocument(url: URL(fileURLWithPath: "samples/passages.pdf")) ?? PDFDocument()
        if let empty = PDFPage(image: blank) { both.insert(empty, at: both.pageCount) }
        if both.pageCount == 2, both.write(to: twoPages), let e = await find(kAXGroupRole, identifier: "pdf-away"),
           let e2 = await find(kAXGroupRole, identifier: "pdf-away-twice") {
            window.representedURL = twoPages
            await read("stand-in: Preview's PDF view, the selection's page out of view and the only copy near it", from: e, appID: "com.apple.Preview")
            await read("stand-in: the same with two copies on that page: as before, the selected text alone", from: e2, appID: "com.apple.Preview")
        } else { out.append("== stand-in: no two-page PDF") }
        try? FileManager.default.removeItem(at: twoPages)
        window.representedURL = URL(fileURLWithPath: "samples/passages.pdf").absoluteURL
        if let e = await find(kAXGroupRole, identifier: "pdf-en") {
            await read("stand-in: Preview's PDF view, an English word selected: the file isn't opened", from: e, appID: "com.apple.Preview")
        } else { out.append("== stand-in: no English PDF view") }
        // Nothing selected: "nothing selected", not "unreadable", or the eye would show over the
        // page's text (the policy's "Preview with a PDF: text on the page" case).
        if let e = await find(kAXGroupRole, identifier: "pdf-none") {
            await read("stand-in: Preview's PDF view with nothing selected: no eye", from: e, appID: "com.apple.Preview")
            // A scanned PDF: its pages have no text, and a selection made on them with Live
            // Text is no page's (review 30, N5). Nothing there says nothing is selected.
            let scanned = FileManager.default.temporaryDirectory.appendingPathComponent("longyan-read-check-scanned-\(getpid()).pdf")
            let picture = NSImage(size: NSSize(width: 200, height: 100), flipped: false) { r in NSColor.white.setFill(); r.fill(); return true }
            let doc = PDFDocument()
            if let page = PDFPage(image: picture) { doc.insert(page, at: 0) }
            if doc.write(to: scanned) {
                window.representedURL = scanned
                await read("stand-in: Preview's PDF view of a scanned page, no page with a selection: as before the rule (Live Text may hold one)", from: e, appID: "com.apple.Preview")
            } else { out.append("== stand-in: no scanned PDF") }
            try? FileManager.default.removeItem(at: scanned)
        } else { out.append("== stand-in: no empty PDF view") }
        window.representedURL = nil

        // One more pass a moment later, when the first was too early or the app was busy.
        for kind in [StandIn.Kind.lateString, .rangeNoString, .emptyRange, .lateSelection] {
            guard let e = await find(kAXTextAreaRole, identifier: kind.rawValue) else { out.append("== retry \(kind.rawValue): not found"); continue }
            standIns[kind.rawValue]?.arm()
            await read("retry: " + kind.retryLabel, from: e, retrying: true)
        }
        // A selection with no Chinese gets no card, so no second pass however it was read.
        func alone(_ text: String) -> ReadReport {
            let s = Selection(passage: Array(text), range: 0..<text.count, bounds: nil, origin: ReadOrigin(source: .selectedOnly, context: .none))
            return ReadReport(selection: s, steps: [ReadStep(source: .focused, miss: .noRange), ReadStep(source: .selectedOnly, miss: nil)],
                              tries: 1, readMs: 1, calls: 12, focusedRole: kAXTextAreaRole)
        }
        out.append("== retry: read alone after a miss that may not last: a second pass for 关系 \(alone("关系").worthAnotherPass(for: .eye) ? "yes" : "no"), for library \(alone("library").worthAnotherPass(for: .eye) ? "yes" : "no")")
        // The busy app: its first question gets no answer in time, and the pass ends there.
        let busy = Process()
        busy.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        busy.arguments = ["--read-check"]
        busy.environment = ProcessInfo.processInfo.environment.merging(["LONGYAN_READ_CHECK_PART": "busy"]) { $1 }
        busy.standardOutput = FileHandle.nullDevice
        var busyElement: AXUIElement?
        if (try? busy.run()) != nil {
            for _ in 0..<50 where busyElement == nil {
                try? await Task.sleep(for: .milliseconds(100))
                let pid = busy.processIdentifier
                busyElement = await Self.offMain { Self.search(pid, role: kAXTextAreaRole, identifier: StandIn.Kind.slowOnce.rawValue) }
            }
        }
        if let e = busyElement, let other = NSRunningApplication(processIdentifier: busy.processIdentifier) {
            await read("retry: " + StandIn.Kind.slowOnce.retryLabel, from: e, in: other, retrying: true)
        } else { out.append("== retry: no busy app") }
        if busy.isRunning { busy.terminate() }
        if let e = await find(kAXTextAreaRole, identifier: StandIn.Kind.lateString.rawValue) {
            standIns[StandIn.Kind.lateString.rawValue]?.arm()
            await read("retry: the user pressed, typed or scrolled before the second pass (the eye)", from: e, retrying: true, acted: true)
            standIns[StandIn.Kind.lateString.rawValue]?.arm()
            await read("retry: the same, by the shortcut", from: e, trigger: .hotkey, retrying: true, acted: true)
            standIns[StandIn.Kind.lateString.rawValue]?.arm()
            await read("retry: another app came forward before the second pass (the eye)", from: e, retrying: true, switched: true)
        }
        if let e = await find(kAXTextAreaRole, identifier: StandIn.Kind.lateSelection.rawValue) {
            standIns[StandIn.Kind.lateSelection.rawValue]?.arm()
            await read("retry: nothing selected yet, by the shortcut: no second pass (it reads the word under the pointer)", from: e, trigger: .hotkey, retrying: true)
            // Drags that select nothing (moving a window by its content, a scroll bar) are
            // not "no better twice": the next slow selection still gets its second pass
            // (review 30, N4).
            for n in 1...2 {
                standIns[StandIn.Kind.lateSelection.rawValue]?.arm(for: 1)
                await read("retry: a drag that selects nothing, \(n) of 2", from: e, retrying: true)
            }
            standIns[StandIn.Kind.lateSelection.rawValue]?.arm()
            await read("retry: after them, a selection the app is slow to set: the eye still looks again", from: e, retrying: true)
        }

        // The budget: a text element twenty levels down costs forty calls to reach. Nothing
        // costly is asked after that (the PDF), the selected text alone still is, and there
        // is no second pass, which would cost the same again.
        if let e = await find(kAXTextAreaRole, identifier: "deep") {
            await read("budget: a text element 20 levels down", from: e, retrying: true)
            await read("budget: the same, where the PDF source would be next", from: e, appID: "com.apple.Preview", retrying: true)
        } else { out.append("== budget: no deep element") }
        // The shortcut is a request: a selection read that went over its time doesn't stop the
        // word under the pointer, and a budget skip isn't taken for an app that didn't answer.
        if let e = await find(kAXTextAreaRole, identifier: StandIn.Kind.slowEmpty.rawValue) {
            await read("budget: the shortcut after a slow selection read: the pointer is still asked", from: e, trigger: .hotkey)
            await read("budget: the same where the PDF source would be next: skipped for the budget, not for no answer", from: e, appID: "com.apple.Preview")
        } else { out.append("== budget: no slow element") }

        // Where a second pass has twice given nothing more after the same misses, it isn't
        // waited for again (the first of the two was "no better the second time", above).
        if let e = await find(kAXTextAreaRole, identifier: StandIn.Kind.rangeNoString.rawValue) {
            await read("retry: no better a second time in the same app", from: e, retrying: true)
            await read("retry: no better twice: one pass now", from: e, retrying: true)
            SelectionReader.appCameForward(NSRunningApplication.current)
            await read("retry: the app came forward again: a second pass again", from: e, retrying: true)
        } else { out.append("== retry: no rangeNoString element") }

        window.orderOut(nil)
        await read("no window, so no focused element")
        await read("retry: no focused element either time", retrying: true)
        await read("Services: no focused element", trigger: .service, wanted: "打电话")
        return out.joined(separator: "\n")
    }

    /// The busy app (see the top of the file): until the check that started it ends it.
    private static func busyApp() async -> String {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let window = FocusWindow(contentRect: NSRect(x: -5000, y: -5000, width: 100, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView!.addSubview(StandIn(kind: .slowOnce, frame: NSRect(x: 0, y: 0, width: 50, height: 30)))
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(30))
        return ""
    }

    /// Report 07's `inline` probe, with the reader's own climb beside it. For each text node
    /// under `roots` that shares its parent with other inline nodes: is the browser's
    /// "paragraph" at the node's start longer than the node (07 measured 0 of 275 in Chrome,
    /// Discord and Claude), and is the passage the climb gives for a selection at the node's
    /// start?
    ///
    /// The check runs it on a stand-in page. On a real app it is for the hands-on pass:
    /// `LONGYAN_READ_CHECK_PART=inline:<bundle id> LongyanReader --read-check`. It only reads,
    /// sets nothing in the app, and prints counts, no text.
    nonisolated private static func inlineProbe(_ roots: [AXUIElement]) -> String {
        func role(_ e: AXUIElement) -> String { SelectionReader.attribute(e, kAXRoleAttribute) ?? "?" }
        // Breadth first, each element with the page it is in.
        var queue: [(AXUIElement, AXUIElement?)] = roots.map { ($0, nil) }
        var candidates: [(node: AXUIElement, page: AXUIElement)] = []
        var seen = 0
        while seen < queue.count, seen < 5000, candidates.count < 120 {
            var (e, page) = queue[seen]
            seen += 1
            if role(e) == "AXWebArea" { page = e }
            let children: [AXUIElement] = SelectionReader.attribute(e, kAXChildrenAttribute) ?? []
            let roles = children.map(role)
            if let page, children.count >= 2, roles.contains(kAXStaticTextRole), roles.allSatisfy({ [kAXStaticTextRole, "AXLink", kAXImageRole, kAXGroupRole].contains($0) }) {
                for (child, r) in zip(children, roles) where r == kAXStaticTextRole { candidates.append((child, page)) }
            }
            queue += children.map { ($0, page) }
        }
        var nodes = 0, paragraphLonger = 0, climbLonger = 0
        var costs: [Int] = []
        for (node, page) in candidates {
            guard let range: CFTypeRef = SelectionReader.parameterized(page, "AXTextMarkerRangeForUIElement", node), CFGetTypeID(range) == AXTextMarkerRangeGetTypeID(),
                  let text: String = SelectionReader.parameterized(page, "AXStringForTextMarkerRange", range), !text.isEmpty else { continue }
            let start = AXTextMarkerRangeCopyStartMarker(range as! AXTextMarkerRange)
            guard let around: CFTypeRef = SelectionReader.parameterized(page, "AXParagraphTextMarkerRangeForTextMarker", start), CFGetTypeID(around) == AXTextMarkerRangeGetTypeID(),
                  let paragraph: String = SelectionReader.parameterized(page, "AXStringForTextMarkerRange", around) else { continue }
            nodes += 1
            if paragraph.count > text.count { paragraphLonger += 1 }
            let before = AXSession.callsMade
            let block = SelectionReader.climb(page, from: start, selected: String(text.prefix(2)), paragraph: paragraph) { AXSession.callsMade - before >= AXSession.callBudget }
            costs.append(AXSession.callsMade - before)
            if let block, block.passage.count > text.count { climbLonger += 1 }
        }
        costs.sort()
        return "\(nodes) text nodes beside other inline nodes | the browser's paragraph longer than the node: \(paragraphLonger) | "
            + "the climb's passage longer than the node: \(climbLonger) | calls a climb: median \(costs.isEmpty ? 0 : costs[costs.count / 2]), most \(costs.last ?? 0)"
    }

    // MARK: Off the main thread

    nonisolated private static func offMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: work()) } }
    }

    /// What one read gave, as lines. Positions on screen are left out: the window is nowhere.
    /// (`LONGYAN_READ_TIMES=1` adds each read's time, less the wait before a second pass; the
    /// expected file leaves it out.)
    /// `eye`: what the eye decided for a read that found nothing (`SelectionReader.offersEye`).
    static func shape(_ read: ReadReport, _ q: ReadQuery, eye: Bool? = nil) -> [String] {
        var lines: [String] = []
        if let s = read.selection {
            let marked = String(s.passage[..<s.range.lowerBound]) + "【" + s.text + "】" + String(s.passage[s.range.upperBound...])
            lines.append("selection: " + marked.replacingOccurrences(of: "\n", with: "⏎"))
            lines.append("  \(s.range.count) of \(s.passage.count) characters, source \(s.origin.source.rawValue), context \(s.origin.context.rawValue), "
                         + "bounds \(s.bounds == nil ? "none" : "yes"), app \(s.origin.app ?? "-")")
        } else if read.superseded {
            lines.append("superseded: the user moved on before the second pass")
        } else if read.nothingSelected {
            lines.append("nothing selected")
        } else {
            lines.append("unreadable, \(eye == true ? "may be text" : "no sign of text")")
        }
        let notes = SelectionReader.trace.map { $0.hasPrefix("bounds dropped") ? "bounds dropped" : $0 }
        lines.append("  notes: " + (notes + (q.trigger == .hotkey ? TextCapture.trace : [])).joined(separator: " | "))
        let steps = read.steps.map { $0.source.rawValue + ":" + ($0.miss?.rawValue ?? "found") }.joined(separator: " ")
        lines.append("  steps: \(steps) | \(read.calls) calls | trigger \(read.selection?.origin.trigger.rawValue ?? "-")"
                     + (read.tries > 1 ? " | \(read.tries) tries" : "")
                     + (read.selection.map { $0.origin.steps != read.steps || $0.origin.tries != read.tries || $0.origin.readMs != read.readMs } == true ? " | ORIGIN DIFFERS" : ""))
        return lines
    }

    /// The first element of this process with `role` (and `identifier`), breadth first.
    nonisolated private static func search(_ pid: pid_t, role: String, identifier: String?) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        var queue: [AXUIElement] = SelectionReader.attribute(app, kAXWindowsAttribute) ?? []
        var seen = 0
        while !queue.isEmpty, seen < 3000 {
            let e = queue.removeFirst()
            seen += 1
            if (SelectionReader.attribute(e, kAXRoleAttribute) as String?) == role,
               identifier == nil || ((SelectionReader.attribute(e, "AXIdentifier") as String?) == identifier || (SelectionReader.attribute(e, "AXDOMIdentifier") as String?) == identifier) { return e }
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
        case lateString, slowOnce, slowEmpty, lateSelection

        /// The ones every read is tried on, in one pass.
        static let plain: [Kind] = [.selectedOnly, .emptySelectedOnly, .rangeNoString, .rangeOnly, .emptyRange, .rangePastEnd]

        var retryLabel: String {
            switch self {
            case .lateString: "the text around the range can be read the second time"
            case .slowOnce: "the app is busy the first time"
            case .lateSelection: "nothing selected yet the first time (the app is slow to set it): the eye looks again"
            case .rangeNoString: "no better the second time"
            default: "no source passed for a reason that may not last, so one pass"
            }
        }

        var label: String {
            switch self {
            case .selectedOnly: "says what is selected and nothing else"
            case .emptySelectedOnly: "says nothing is selected, and nothing else"
            case .rangeNoString: "gives the range and the selected text, not the text around it"
            case .rangeOnly: "gives the range and no text at all"
            case .emptyRange: "gives an empty range"
            case .rangePastEnd: "gives a range past the end of its text"
            case .lateString: "can't give the text around its range the first time it is asked"
            case .slowOnce: "takes 0.4 s over the first question"
            case .slowEmpty: "answers its range in 0.2 s, and nothing is selected"
            case .lateSelection: "says nothing is selected for 0.3 s after a drag"
            }
        }
    }
    let kind: Kind
    let text = "他靠关系找到了工作。" as NSString
    /// Questions since `arm()`: the two kinds that fail once count them.
    private var asks = 0
    /// `lateSelection`: nothing is selected for `seconds` from now (longer than both passes:
    /// a drag that selected nothing).
    func arm(for seconds: TimeInterval = 0.3) { asks = 0; armed = Date(); lateFor = seconds }
    private var armed = Date.distantPast, lateFor: TimeInterval = 0.3
    /// `lateSelection`: the app hasn't set its selection yet.
    private var early: Bool { kind == .lateSelection && Date().timeIntervalSince(armed) < lateFor }

    init(kind: Kind, frame: NSRect) {
        self.kind = kind
        super.init(frame: frame)
        setAccessibilityIdentifier(kind.rawValue)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilitySelectedText() -> String? { kind == .emptySelectedOnly || kind == .slowEmpty || early ? "" : "关系" }
    override func accessibilitySelectedTextRange() -> NSRange {
        if kind == .slowOnce {
            asks += 1
            if asks == 1 { Thread.sleep(forTimeInterval: 0.4) }   // busy: the question gets no answer in time
        }
        // Slow but answering: the pass goes over its time, and no question goes unanswered.
        if kind == .slowEmpty { Thread.sleep(forTimeInterval: 0.2) }
        switch kind {
        case .emptyRange, .slowEmpty: return NSRange(location: 2, length: 0)
        case .lateSelection where early: return NSRange(location: 2, length: 0)
        case .rangePastEnd: return NSRange(location: 8, length: 6)
        default: return NSRange(location: 2, length: 2)
        }
    }
    override func accessibilityNumberOfCharacters() -> Int { text.length }
    override func accessibilityString(for range: NSRange) -> String? {
        if kind == .lateString {
            asks += 1
            if asks == 1 { return nil }
        }
        return range.location + range.length <= text.length ? text.substring(with: range) : nil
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
        case .emptyRange, .rangePastEnd, .lateString, .slowOnce, .slowEmpty, .lateSelection: return [range, selected, string, count].contains(selector)
        }
    }
}

/// An element that is no view and answers exactly what it is given, through the informal
/// protocol WebKit's own elements use. So it can carry what AppKit has no method for: a PDF
/// page's index, text markers.
private final class Fake: NSObject {
    let role: String
    weak var parent: AnyObject?
    var children: [Fake] = []
    var values: [String: () -> Any?]
    var asked: [String: (Any) -> Any?]

    init(role: String, parent: AnyObject? = nil, values: [String: () -> Any?] = [:], asked: [String: (Any) -> Any?] = [:]) {
        self.role = role; self.parent = parent; self.values = values; self.asked = asked
    }

    /// Preview's PDF view: the range and the selected text but not the text around it, its
    /// window (whose document is the file), and its pages, each saying what is selected on it
    /// and which page it is.
    /// With `selected` nil, nothing is selected and the view says nothing about a selection
    /// at all (as Preview does), its pages nothing either. `paragraphs` are the page's text
    /// elements, each with its text and, for the one that holds the selection, where it is
    /// (the others say not found, as Preview's do).
    static func pdfView(in window: NSWindow, selected: String?, identifier: String,
                        paragraphs: [(text: String, range: NSRange?)] = [], pageIndex: Int = 0) -> Fake {
        let view = Fake(role: kAXGroupRole)
        let page = Fake(role: kAXGroupRole, parent: view, values: ["AXPageIndex": { pageIndex }])
        view.children = [page]
        page.children = paragraphs.map { p in
            Fake(role: kAXStaticTextRole, parent: page, values: [
                kAXValueAttribute: { p.text }, kAXSelectedTextAttribute: { selected },
                kAXSelectedTextRangeAttribute: { NSValue(range: p.range ?? NSRange(location: NSNotFound, length: 0)) },
            ])
        }
        view.values = [
            "AXIdentifier": { identifier },
            kAXWindowAttribute: { [weak window] in window }, kAXVisibleChildrenAttribute: { [weak view] in view?.children },
        ]
        if let selected {
            page.values[kAXSelectedTextAttribute] = { selected }
            view.values[kAXSelectedTextAttribute] = { selected }
            view.values[kAXSelectedTextRangeAttribute] = { NSValue(range: NSRange(location: 120, length: (selected as NSString).length)) }
        }
        return view
    }

    /// A list of files as Finder has: rows with a name each, one selected, and no text
    /// selection on any of them.
    static func fileList(identifier: String) -> Fake {
        let list = Fake(role: kAXListRole, values: ["AXIdentifier": { identifier }])
        for name in ["笔记.txt", "照片.jpg", "test.txt"] {
            let row = Fake(role: kAXRowRole, parent: list)
            row.children = [Fake(role: kAXStaticTextRole, parent: row, values: [kAXValueAttribute: { name }])]
            list.children.append(row)
        }
        list.values[kAXSelectedRowsAttribute] = { [weak list] in list.map { [$0.children[1]] } }
        return list
    }

    /// `levels` groups one inside the next, the innermost a text element that gives its range
    /// and its selected text and nothing else. Returns the outermost.
    static func chain(levels: Int, innermost identifier: String) -> Fake {
        let text = Fake(role: kAXTextAreaRole, values: [
            "AXIdentifier": { identifier }, kAXSelectedTextAttribute: { "关系" },
            kAXSelectedTextRangeAttribute: { NSValue(range: NSRange(location: 2, length: 2)) },
        ])
        var top = text
        for _ in 1..<levels {
            let group = Fake(role: kAXGroupRole)
            group.children = [top]; top.parent = group
            top = group
        }
        return top
    }

    override func accessibilityAttributeNames() -> [NSAccessibility.Attribute] {
        ([kAXRoleAttribute, kAXParentAttribute, kAXChildrenAttribute] + values.keys).map { NSAccessibility.Attribute(rawValue: $0) }
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        switch attribute.rawValue {
        case kAXRoleAttribute: role
        case kAXParentAttribute: parent
        case kAXChildrenAttribute: children
        default: values[attribute.rawValue]?()
        }
    }
    override func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool { false }
    override func accessibilityParameterizedAttributeNames() -> [NSAccessibility.ParameterizedAttribute] {
        asked.keys.map { NSAccessibility.ParameterizedAttribute(rawValue: $0) }
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.ParameterizedAttribute, forParameter parameter: Any?) -> Any? {
        parameter.flatMap { asked[attribute.rawValue]?($0) }
    }
    override func accessibilityIsIgnored() -> Bool { false }
}

/// The view a tree of `Fake` elements hangs from.
private final class FakeHost: NSView {
    var top: Fake? { didSet { top?.parent = self } }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityChildren() -> [Any]? { top.map { [$0] } ?? [] }
}

/// A web page as a Chromium app describes it (report 07 §2.1): every element answers through
/// the page's markers, and the "paragraph" at a marker is the one text node it is in.
private final class FakePage {
    indirect enum Node {
        case text(String)
        /// Bold, a link, a mention, a wrapper: its children run on in the same line.
        case inline([Node])
        /// A paragraph, a row, a list item: a line break before and after it.
        case block([Node])
        /// A line break inside a block.
        case br
    }

    let label: String
    /// What the reader is told the app is; nil for an app it has no reason to think is Chromium.
    var appID: String? = "org.chromium.Chromium"
    let root = Fake(role: "AXWebArea")
    var startRole = "AXWebArea"
    private let document = NSMutableString()
    private var spans: [ObjectIdentifier: NSRange] = [:]
    private var leaves: [(element: Fake, range: NSRange)] = []
    private var selection: NSRange?
    /// A marker at the very start of a text node belongs to the node before it (00-known #3).
    private var startsGoBack = false
    /// The question for the text before the selection fails (gets no answer).
    private var failsBefore = false

    /// `selected` is the `occurrence`th copy of that text in the page. The reader starts from
    /// the page's element, or with `focusOnText` from a text node's parent, deep in the page.
    init(_ label: String, _ nodes: [Node], select selected: String, occurrence: Int = 0, focusOnText: Bool = false, startsGoBack: Bool = false,
         failsBefore: Bool = false) {
        self.label = label
        self.startsGoBack = startsGoBack
        self.failsBefore = failsBefore
        spans[ObjectIdentifier(root)] = fill(root, nodes)
        var from = 0
        for _ in 0...occurrence {
            let found = document.range(of: selected, options: [], range: NSRange(location: from, length: document.length - from))
            guard found.location != NSNotFound else { break }
            selection = found
            from = found.location + 1
        }
        let start = focusOnText ? (leaf(at: selection?.location ?? 0)?.parent as? Fake ?? root) : root
        startRole = start.role
        start.values["AXIdentifier"] = { "start" }

        root.values["AXSelectedTextMarkerRange"] = { [unowned self] in self.selection.map(self.markers) }
        root.asked["AXStringForTextMarkerRange"] = { [unowned self] in
            guard let r = self.range($0) else { return nil }
            // The text from a block's start to the selection's: the count that says which copy.
            if self.failsBefore, let s = self.selection, r.length > 0, NSMaxRange(r) == s.location { return nil }
            return self.document.substring(with: r)
        }
        for name in ["AXParagraphTextMarkerRangeForTextMarker", "AXLineTextMarkerRangeForTextMarker"] {
            root.asked[name] = { [unowned self] in self.offset($0).flatMap(self.leaf(at:)).flatMap { self.spans[ObjectIdentifier($0)] }.map(self.markers) }
        }
        root.asked["AXUIElementForTextMarker"] = { [unowned self] in self.offset($0).flatMap(self.leaf(at:)) }
        root.asked["AXTextMarkerRangeForUIElement"] = { [unowned self] in ($0 as? Fake).flatMap { self.spans[ObjectIdentifier($0)] }.map(self.markers) }
    }

    /// Adds `nodes` under `parent`; returns the part of the document they are.
    private func fill(_ parent: Fake, _ nodes: [Node]) -> NSRange {
        let lo = document.length
        var lastWasBlock = false
        for (i, node) in nodes.enumerated() {
            var isBlock = false
            if case .block = node { isBlock = true }
            if i > 0, isBlock || lastWasBlock { document.append("\n") }
            lastWasBlock = isBlock
            switch node {
            case .br: document.append("\n")
            case .text(let text):
                let element = Fake(role: kAXStaticTextRole, parent: parent)
                let range = NSRange(location: document.length, length: (text as NSString).length)
                document.append(text)
                spans[ObjectIdentifier(element)] = range
                leaves.append((element, range))
                parent.children.append(element)
            case .inline(let children), .block(let children):
                let element = Fake(role: kAXGroupRole, parent: parent)
                parent.children.append(element)
                spans[ObjectIdentifier(element)] = fill(element, children)
            }
        }
        return NSRange(location: lo, length: document.length - lo)
    }

    private func leaf(at offset: Int) -> Fake? {
        // (The line break between two blocks is one character.)
        if startsGoBack, let before = leaves.last(where: { $0.range.location < offset && offset <= NSMaxRange($0.range) + 1 }) { return before.element }
        return (leaves.first { NSLocationInRange(offset, $0.range) } ?? leaves.first { $0.range.location >= offset } ?? leaves.last)?.element
    }

    // Markers hold an offset into the document.
    private func marker(_ offset: Int) -> AXTextMarker {
        var value = Int32(offset)
        return withUnsafeBytes(of: &value) { AXTextMarkerCreate(kCFAllocatorDefault, $0.bindMemory(to: UInt8.self).baseAddress!, 4) }
    }
    private func markers(_ range: NSRange) -> AXTextMarkerRange {
        AXTextMarkerRangeCreate(kCFAllocatorDefault, marker(range.location), marker(NSMaxRange(range)))
    }
    private func offset(_ marker: Any) -> Int? {
        let value = marker as CFTypeRef
        guard CFGetTypeID(value) == AXTextMarkerGetTypeID() else { return nil }
        let m = value as! AXTextMarker
        guard AXTextMarkerGetLength(m) == 4 else { return nil }
        return Int(UnsafeRawPointer(AXTextMarkerGetBytePtr(m)).loadUnaligned(as: Int32.self))
    }
    private func range(_ markers: Any) -> NSRange? {
        let value = markers as CFTypeRef
        guard CFGetTypeID(value) == AXTextMarkerRangeGetTypeID() else { return nil }
        let r = value as! AXTextMarkerRange
        guard let lo = offset(AXTextMarkerRangeCopyStartMarker(r)), let hi = offset(AXTextMarkerRangeCopyEndMarker(r)),
              lo <= hi, hi <= document.length else { return nil }
        return NSRange(location: lo, length: hi - lo)
    }

    /// A page with a little of each shape, for the inline probe.
    static var mixed: FakePage {
        FakePage("mixed", [
            .block([.text("第一段在这里。")]),
            .block([.text("我今天去"), .inline([.text("图书馆")]), .text("看书，然后"), .inline([.text("回家")]), .text("吃饭。")]),
            .block([.block([.text("第一条")]), .block([.text("他工作很"), .inline([.text("努力")]), .text("，所以升职了。")])]),
            .block([.inline([.text("北京")]), .text("是"), .inline([.text("中华人民共和国")]), .text("的"), .inline([.text("首都")]), .text("。")]),
            .block([.block([.text("小王")]), .block([.text("今天 12:31")]), .block([.inline([.text("@小李")]), .text(" 好的，"), .inline([.text("火锅")]), .text("我来订，你带饮料")])]),
        ], select: "图书馆")
    }

    /// Pages in the shapes report 07 describes.
    static var cases: [FakePage] {
        let before = Node.block([.text("第一段在这里。")]), after = Node.block([.text("第二段从这里开始，后面还有很多字。")])
        // <p>我今天去<b>图书馆</b>看书，然后<a>回家</a>吃饭。</p>, the page WebKit is read on above.
        var sentence: Node { .block([.text("我今天去"), .inline([.text("图书馆")]), .text("看书，然后"), .inline([.text("回家")]), .text("吃饭。")]) }
        let unknown = FakePage("the bold word, in an app not known to be Chromium", [before, sentence, after], select: "图书馆")
        unknown.appID = nil
        // A chat: each row a name, a time and a message. The first message is one text node
        // inside three wrappers (Discord's measured 7, 7, 7, 7, 84); the second has a mention.
        var chat: [Node] {
            [.block([.block([.text("小李")]), .block([.text("今天 12:30")]), .block([.inline([.inline([.inline([.text("明天一起吃火锅")])])])])]),
             .block([.block([.text("小王")]), .block([.text("今天 12:31")]),
                     .block([.inline([.text("@小李")]), .text(" 好的，"), .inline([.text("火锅")]), .text("我来订，你带饮料")])])]
        }
        return [
            FakePage("a bold word (a whole inline node)", [before, sentence, after], select: "图书馆"),
            FakePage("a word in the text after the bold", [before, sentence, after], select: "看书"),
            FakePage("a link's word", [before, sentence, after], select: "回家"),
            FakePage("across the bold's edge", [before, sentence, after], select: "去图书馆看"),
            FakePage("the focus on an element deep in the page", [before, sentence, after], select: "回家", focusOnText: true),
            unknown,
            FakePage("the start of a paragraph, which the browser places in the one before", [before, after], select: "第二", startsGoBack: true),
            FakePage("a selection over two paragraphs", [before, sentence, after], select: "吃饭。\n第二段"),
            FakePage("a bold word in a list item", [.block([.block([.text("第一条")]), .block([.text("他工作很"), .inline([.text("努力")]), .text("，所以升职了。")]),
                                                         .block([.text("第三条")])])], select: "努力"),
            FakePage("a link every few words", [.block([.text("条目")]), .block([.inline([.block([.inline([.text("北京")]), .text("是"), .inline([.text("中华人民共和国")]),
                                                                                      .text("的"), .inline([.text("首都")]), .text("。")])])]),
                                                 .block([.text("参见")])], select: "首都"),
            FakePage("a chat message that is one text node", chat, select: "火锅"),
            FakePage("a chat message with a mention", chat, select: "饮料"),
            FakePage("the second of two 火锅 in a chat", chat, select: "火锅", occurrence: 1),
            FakePage("lines in one block, the same words on two of them", [.block([.text("这一行有字。"), .br, .text("这一行有"), .inline([.text("粗体字")]),
                                                                              .text("和别的。"), .br, .text("下一行。")])], select: "一行", occurrence: 1),
            FakePage("lines in one block, the same words twice, the count before it fails: not the first copy",
                     [.block([.text("这一行有字。"), .br, .text("这一行有"), .inline([.text("粗体字")]), .text("和别的。"), .br, .text("下一行。")])],
                     select: "一行", occurrence: 1, failsBefore: true),
            FakePage("an English word: no climb (no card for it, and this is every mouse-up)", [.block([.text("We went to the "), .inline([.text("library")]),
                                                                                                      .text(" after school.")])], select: "library"),
            FakePage("nine wrappers before the paragraph: the climb stops at eight", [.block([.text("前面"), .inline([.inline([.inline([.inline([.inline([.inline([.inline([.inline([
                .inline([.text("很深")])])])])])])])])]), .text("的地方。")])], select: "很深"),
        ]
    }
}
