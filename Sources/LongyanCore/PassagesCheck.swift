import Foundation

/// The block chooser's test (`Passages.block`), printed at the top of the read check
/// (`LongyanReader --read-check`). No Accessibility, no dictionary, no model.
///
/// The level texts are made up to the shapes report 07 measured in Chrome, Discord and Claude
/// (a "paragraph" that is one text node in 275 of 275 cases; wrappers that repeat the node's
/// text; a chat row whose text has line breaks). That probe kept lengths, not text, so there
/// are no recorded strings to replay.
package enum PassagesCheck {
    /// The lines it printed, and how many checks failed.
    package static func run() -> (report: [String], failures: Int) {
        var report: [String] = [], failures = 0
        /// "前面【选中】后面", or nil for "keep what the browser gave".
        func expect(_ levels: [String], _ selected: String, before: [Int: Int] = [:], _ want: String?, level: Int? = nil, _ what: String) {
            let block = Passages.block(levels: levels, selected: selected) { before[$0] }
            let got = block.map { String($0.passage[..<$0.range.lowerBound]) + "【" + String($0.passage[$0.range]) + "】" + String($0.passage[$0.range.upperBound...]) }
            let ok = got == want && (level == nil || block?.level == level)
            report.append((ok ? "ok    " : "FAIL  ") + what + (ok ? "" : " (got \(got?.replacingOccurrences(of: "\n", with: "⏎") ?? "nil"), level \(block.map { String($0.level) } ?? "-"))"))
            if !ok { failures += 1 }
        }
        let sentence = "我今天去图书馆看书，然后回家吃饭。"
        let page = "第一段在这里。\n" + sentence + "\n第二段从这里开始，后面还有很多字。"

        // A paragraph with a bold word and a link: text, <b>, text, <a>, text.
        expect(["图书馆", "图书馆", sentence, page], "图书馆", before: [2: 4], "我今天去【图书馆】看书，然后回家吃饭。", level: 2,
               "a bold word: the paragraph, not the word alone")
        expect(["看书，然后", sentence, page], "看书", before: [1: 7], "我今天去图书馆【看书】，然后回家吃饭。", level: 1,
               "a word after the bold: the whole sentence, not the piece between the bold and the link")
        expect(["回家", "回家", sentence, page], "回家", before: [2: 12], "我今天去图书馆看书，然后【回家】吃饭。", "a link's word")
        expect(["我今天去", sentence, page], "去图书馆看", before: [1: 3], "我今天【去图书馆看】书，然后回家吃饭。", level: 1,
               "a selection across the bold's edge: the node at its start doesn't hold it, the paragraph does")
        expect(["北京", "北京", "北京是中华人民共和国的首都。", "北京是中华人民共和国的首都。", "条目\n北京是中华人民共和国的首都。\n参见"], "北京",
               before: [3: 0], "【北京】是中华人民共和国的首都。", level: 3, "a link every few words, and a wrapper that repeats the paragraph: the outermost without a line break")

        // A list item with a bolded word, as an assistant's answer has.
        expect(["努力", "努力", "他工作很努力，所以升职了。", "第一条\n他工作很努力，所以升职了。\n第三条"], "努力", before: [2: 4],
               "他工作很【努力】，所以升职了。", "a bold word in a list item")

        // A chat row. Discord's ancestors measured 7, 7, 7, 7, 84 characters: wrappers that
        // repeat the message, then the row, whose text has line breaks.
        let message = "明天一起吃火锅"
        let row = "小李\n今天 12:30\n" + message + "\n小王\n今天 12:31\n好的，几点？"
        expect([message, message, message, message, row], "火锅", before: [4: 16], nil, "a message that is one text node: its row adds nothing on its line, so nothing changes")
        expect(["明天", "@小王 明天一起吃火锅吧", "小李\n今天 12:30\n@小王 明天一起吃火锅吧"], "明天", before: [1: 4], "@小王 【明天】一起吃火锅吧", level: 1,
               "a message with a mention: the message, without the name and the time")
        expect(["一起吃火锅吧", "小李\n今天 12:30\n@小王 明天一起吃火锅吧\n小王\n好的"], "火锅", before: [1: 19], "@小王 明天一起吃【火锅】吧", level: 1,
               "the first element that adds anything already has line breaks: the line that holds the selection")
        expect(["我今天去图书馆", "小李 12:30 我今天去图书馆"], "图书馆", before: [1: 12], "小李 12:30 我今天去【图书馆】",
               "a row that puts the name, the time and the message on one line is taken whole (the sentence is cut later)")

        // Line breaks inside a block, and words that appear twice.
        let poem = "这一行有字。\n这一行有粗体字和别的。\n下一行。"
        expect(["这一行有", poem], "一行", before: [1: 8], "这【一行】有粗体字和别的。", "the same words on two lines: the count of characters before says which")
        expect(["这一行有", poem], "一行", nil, "with no count (the question failed), not the first of two: what the browser gave")
        expect(["他", "他打了我，我也打了他"], "打", nil, "the same with 打 twice in one sentence")
        expect(["打了", "他打了我。"], "打", "他【打】了我。", "with no count and the word there once: placed")
        expect(["他", "打车去机场要一个小时。他打电话说不来了。"], "打", before: [1: 12], "打车去机场要一个小时。他【打】电话说不来了。",
               "the second of two 打 in one block")
        expect(["第二行\r\n", "第一行\r\n第二行有一个词语\r\n第三行"], "词语", before: [1: 9], "第二行有一个【词语】", "Windows line breaks")

        // The selection's start resolved to the paragraph before it (00-known #3), and a
        // selection over two paragraphs: the "paragraph" doesn't hold the selection.
        expect(["第一段在这里。", "第一段在这里。", page], "第二", before: [2: 26], "【第二】段从这里开始，后面还有很多字。", level: 2,
               "the browser gave the paragraph before: the line that does hold the selection")
        expect(["还有很多字。\n\n打车去", "第二段从这里开始，后面还有很多字。", "第一段。\n第二段从这里开始，后面还有很多字。\n\n打车去机场要一个小时。\n第四段。"], "还有很多字。\n\n打车去",
               before: [2: 16], "第二段从这里开始，后面【还有很多字。\n\n打车去】机场要一个小时。", level: 2, "a selection over two paragraphs: both, and no more")

        // Nothing to gain, and limits.
        expect(["图书馆", "图书馆", "图书馆", "图书馆"], "图书馆", nil, "wrappers that all repeat the word: nothing changes")
        expect(["图书馆"], "图书馆", nil, "no levels above the paragraph")
        expect([sentence, sentence, page], "图书馆", before: [2: 12], nil, "the paragraph is already the block (WebKit): nothing changes")
        expect(["看书", "别的文字", "也没有"], "图书馆", nil, "the selection is in none of the levels")
        expect(["看书", sentence], "", nil, "an empty selection")
        let long = String(repeating: "前面的话说了很多。", count: 300) + "他终于明白了这个道理。" + String(repeating: "后面还有不少话。", count: 300)
        let cut = Passages.block(levels: ["明白", long], selected: "明白") { _ in 2704 }
        let cutOK = cut.map { $0.passage.count == Passages.blockLimit && String($0.passage[$0.range]) == "明白" && abs($0.range.lowerBound - 999) <= 1 } ?? false
        report.append((cutOK ? "ok    " : "FAIL  ") + "a block of 5,111 characters with no line break: 2,000 kept, the selection in the middle")
        if !cutOK { failures += 1 }
        let ends = Passages.endsClimb("一行\n两行") && Passages.endsClimb(long) && !Passages.endsClimb(sentence)
        report.append((ends ? "ok    " : "FAIL  ") + "the climb ends at a line break or past 2,000 characters, not at a sentence")
        if !ends { failures += 1 }

        // Placing the paragraph's copy of a selection in the PDF's text (`Passages.locate`).
        func place(_ paragraph: String, _ at: Int, _ length: Int, in hays: [String], _ want: (hay: Int, at: Int)?, _ what: String) {
            let got = Passages.locate(at..<(at + length), of: Array(paragraph), in: hays.map { Array($0) })
            let ok = got?.hay == want?.hay && got?.range == want.map { $0.at..<($0.at + length) }
            report.append((ok ? "ok    " : "FAIL  ") + what + (ok ? "" : " (got \(got.map { "\($0.hay) \($0.range)" } ?? "nil"))"))
            if !ok { failures += 1 }
        }
        let pdfPage = "他们说明天下雨。\n我们不去了，他们\n也不去。"
        place("我们不去了，他们也不去。", 6, 2, in: [pdfPage], (0, 15), "a word twice on the page: the second, by the words around it, over a line break")
        place("他们说明天下雨。", 0, 2, in: [pdfPage], (0, 0), "a selection at the very start of its paragraph")
        place("我们不去了，他们也不去。", 11, 1, in: [pdfPage], (0, 21), "a selection at the very end of its paragraph")
        place("他们说明天下雨。", 0, 2, in: ["今天很好。", pdfPage], (1, 0), "the copy on the second of two pages")
        place("她们说明天下雪。", 0, 2, in: [pdfPage], nil, "the paragraph's words aren't in the PDF's text: not placed")
        place("一二三四五六七八九十甲乙丙丁戊己庚辛壬癸", 10, 2, in: ["一二三四五六七八九十甲乙丙丁戊己XXXX", "子丑寅卯辰巳午未申酉甲乙丙丁戊己庚辛壬癸"], nil,
              "found once, but the characters beyond the context differ there (parallel lines): not placed")
        return (report, failures)
    }
}
