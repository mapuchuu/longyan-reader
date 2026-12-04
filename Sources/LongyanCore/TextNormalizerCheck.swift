import Foundation

/// The normaliser's test (`LongyanReader --normalize-check`, and one line of longyan-core-check
/// so every platform runs it): fixed cases for each rule, and the property the range mapping
/// must keep on random text. No dictionary and no model.
package enum TextNormalizerCheck {
    /// The lines it printed, and how many checks failed.
    /// `timed`: also the checks that time the cleaning (`--normalize-check` only; core-check's
    /// lines must be the same on every machine).
    /// `readings`: each character's readings, from the dictionary (`CEDict.readings`), for the
    /// ruby rule: pinyin goes only where it is the reading of the characters before it.
    package static func run(timed: Bool = false, readings: @escaping (Character) -> [String]) -> (report: [String], failures: Int) {
        var report: [String] = [], failures = 0
        func check(_ ok: Bool, _ what: String) {
            report.append((ok ? "ok    " : "FAIL  ") + what)
            if !ok { failures += 1 }
        }
        /// "前面【选中】后面" → the passage without the marks, and the marked range.
        func marked(_ text: String) -> (passage: [Character], range: Range<Int>) {
            var passage: [Character] = [], lo = 0, hi = -1
            for c in text {
                if c == "【" { lo = passage.count } else if c == "】" { hi = passage.count } else { passage.append(c) }
            }
            return (passage, hi < 0 ? 0..<passage.count : lo..<hi)
        }
        func clean(_ text: String, _ origin: ReadOrigin.Source = .focused) -> CleanText {
            let m = marked(text)
            return TextNormalizer.normalize(m.passage, range: m.range, origin: origin, readings: readings)
        }
        func selected(_ t: CleanText) -> String { String(t.passage[t.range]) }
        /// A fixed case: what is selected after cleaning, and the passage when it is given.
        func expect(_ text: String, _ want: String, passage: String? = nil, origin: ReadOrigin.Source = .focused, _ what: String) {
            let t = clean(text, origin)
            let ok = selected(t) == want && (passage == nil || String(t.passage) == passage)
            check(ok, what + (ok ? "" : " (got “\(selected(t))” in “\(String(t.passage))”)"))
        }

        // 1. Line wraps and the trim: the two rules every selection has had (Selection.swift before 1.2).
        expect("【是跟着师\n父看看学学】", "是跟着师父看看学学", "a line break inside a word is removed")
        expect("前面的话。【跟着师\n父学，】后面", "跟着师父学", passage: "前面的话。跟着师父学，后面", "the selection stays on the same words after unwrapping")
        expect("【第一段。\n\n第二段。】", "第一段。\n\n第二段", "a blank line stays a paragraph break")
        expect("【今天天气\r\n很好】", "今天天气很好", "a Windows line break is one break")
        expect("他跟着师 \n 【父】学了三年。", "父", passage: "他跟着师父学了三年。", "spaces around a removed break go with it")
        expect("the first line\n【second】 line", "second", passage: "the first line\nsecond line", "a break between two lines of English stays")
        expect("，【，研究生。】", "研究生", passage: "，，研究生。", "the range moves in past punctuation and nothing is deleted")
        expect("【2023年】", "2023年", "digits stay in the selection")
        expect("【股市今天高开低走，收盘时下跌了1.5%。】", "股市今天高开低走，收盘时下跌了1.5%", "a percent sign after a number stays at the end")
        expect("【上涨了３％，】", "上涨了３％", "a full-width percent sign after a full-width digit stays")
        expect("【气温30℃】", "气温30℃", "℃ after a number stays")
        expect("【零下5°】", "零下5°", "a degree sign after a number stays")
        expect("【利率3‰】", "利率3‰", "‰ after a number stays")
        expect("【跑了3′20″】", "跑了3′20″", "minutes and seconds signs stay")
        expect("【￥200元】", "￥200元", "a yuan sign before a number stays")
        expect("【¥50】", "¥50", "a half-width yen or yuan sign stays")
        expect("【$100】", "$100", "a dollar sign before a number stays")
        expect("【€30和£20】", "€30和£20", "euro and pound signs stay")
        expect("【＄5】", "＄5", "a full-width dollar sign stays")
        expect("【%的人】", "的人", "a percent sign at the start goes")
        expect("【-5℃】", "-5℃", "a minus sign before a number stays")
        expect("【零下−5℃】", "零下−5℃", "a Unicode minus inside the selection stays")
        expect("【−10】", "−10", "a Unicode minus before a number stays")
        expect("【+5】", "+5", "a plus sign before a number stays")
        expect("【±0.5】", "±0.5", "a plus-minus sign before a number stays")
        expect("【－3】", "－3", "a full-width minus before a number stays")
        expect("【- 5】", "5", "a minus sign apart from the number goes")
        expect("【-你好】", "你好", "a dash before a word goes")
        expect("【价格$】", "价格", "a dollar sign at the end goes")
        expect("【。，！】", "", "a selection of punctuation is empty")
        expect("他跟着师【\n】父", "", passage: "他跟着师父", "a selection of only the break is empty")
        expect("【他跟着师\n】　　父学了三年。", "他跟着师", passage: "他跟着师父学了三年。", "a selection that ends inside a removed break keeps its words")
        expect("他跟着师\n　【　父学】了三年。", "父学", passage: "他跟着师父学了三年。", "a selection that starts inside a removed break starts at the next word")

        // 2. Invisible characters (report 06, the c6 lines), written as escapes.
        expect("【经\u{200B}济】", "经济", passage: "经济", "a zero-width space inside a word goes")
        expect("我们的【经\u{200B}济】发展很快", "经济", passage: "我们的经济发展很快", "and inside a sentence")
        expect("【你\u{200D}好】", "你好", passage: "你好", "a zero-width joiner after a Chinese character goes")
        expect("【\u{FEFF}你好世界】", "你好世界", passage: "你好世界", "a byte-order mark at the start goes")
        expect("【中\u{00AD}国】", "中国", passage: "中国", "a soft hyphen goes")
        expect("【经\u{2060}济发展】", "经济发展", passage: "经济发展", "a word joiner goes")
        expect("【经\u{200C}济】", "经济", passage: "经济", "a zero-width non-joiner goes")
        expect("\u{200B}我们的【经济】\u{200B}发展", "经济", passage: "我们的经济发展", "outside the selection too, and the selection stays on its word")
        expect("我们【\u{200B}】的", "", passage: "我们的", "a selection of only an invisible character is empty")
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        expect("【他们一家\(family)很好】", "他们一家\(family)很好", "the joiners inside an emoji stay")
        let cleanedOf = { (text: String) in clean(text).cleaned }
        check(cleanedOf("【经\u{200B}济】") == [.invisible] && cleanedOf("【你\u{200D}好】") == [.invisible], "the invisible rule is the one named")

        // 3. Spaced characters (c6, and the splitter corpus's formatting lines).
        expect("【经 济 发 展】", "经济发展", passage: "经济发展", "a space between every character goes")
        expect("【我 们 今 天 去 公 园】", "我们今天去公园", "seven spaced characters")
        expect("【中 国 人 民 银 行】", "中国人民银行", "six spaced characters")
        expect("【经\u{3000}济\u{3000}发\u{3000}展】", "经济发展", passage: "经济发展", "full-width spaces the same")
        expect("这 是 一 个 很 好 的 【机 会】 ， 你 应 该 试 试 。\n今日は図書館で本を読みました。", "机会", passage: "这是一个很好的机会，你应该试试。今日は図書館で本を読みました。",
               "the full stop of a spaced line closes up when the next line follows it (report 26, F3)")
        expect("【他 是 研 究 生 ， 学 的 是 人 工 智 能 。】", "他是研究生，学的是人工智能", passage: "他是研究生，学的是人工智能。", "spaced punctuation goes with them")
        expect("他 是 【研 究 生】 ， 学 的", "研究生", passage: "他是研究生，学的", "the selection stays on its characters")
        expect("【中 国】", "中 国", passage: "中 国", "two characters with a space stay apart")
        expect("【在吗 我到了 你在哪】", "在吗 我到了 你在哪", "words set apart by spaces keep them")
        expect("【经  济  发  展】", "经  济  发  展", "two spaces between is not this layout")
        expect("【经-济发展】", "经-济发展", "a hyphen is not a space")
        expect("【姓名\t张三\t年龄\t二十】", "姓名\t张三\t年龄\t二十", "tabs between cells stay")
        expect("【A B C 和 D】", "A B C 和 D", "letters with spaces stay")
        check(cleanedOf("【经 济 发 展】") == [.spaced], "the spacing rule is the one named")

        // 4. Ruby: pinyin an app reads after each character (report 07's page), and in brackets.
        expect("【你nǐ好hǎo】世界真大。", "你好", passage: "你好世界真大。", "pinyin over the characters goes (07's page, the two characters selected)")
        expect("你nǐ好hǎo【世界】真大。", "世界", passage: "你好世界真大。", "and from the sentence around another word")
        expect("【中国zhōng guó人rén】", "中国人", passage: "中国人", "a run of two syllables")
        expect("【学xué 生shēng】", "学生", passage: "学生", "the space after a run goes with it")
        expect("【我wǒ的de书shū】", "我的书", passage: "我的书", "a syllable with no tone mark, in text that has pinyin over it")
        expect("【我(wǒ)是(shì)学(xué)生(shēng)】", "我是学生", passage: "我是学生", "pinyin in brackets after each character")
        expect("【银行（yín háng）在哪里】", "银行在哪里", passage: "银行在哪里", "pinyin in full-width brackets, once")
        expect("【他说nǐ就走了】", "他说nǐ就走了", "pinyin that isn't the reading of the character before it stays")
        expect("【我用app看书，他用wifi上网】", "我用app看书，他用wifi上网", "English words stay")
        expect("【他叫José，她叫Zoë】", "他叫José，她叫Zoë", "one accented name is not pinyin")
        expect("【价格(USD)和重量(kg)。】", "价格(USD)和重量(kg", passage: "价格(USD)和重量(kg)。", "brackets without pinyin stay")
        expect("【漢字かんじ】", "漢字かんじ", "kana is not pinyin")
        expect("【你nǐ】好hǎo", "你", passage: "你好", "a selection that ends in pinyin ends at its character")
        expect("你【nǐ】好hǎo", "", passage: "你好", "a selection of only the pinyin is empty")
        expect("【你好nǐhǎo，我们wǒmen今天jīntiān去qù公园gōngyuán散步sànbù。】", "你好，我们今天去公园散步", passage: "你好，我们今天去公园散步。",
               "pinyin after each word, a word of two syllables too (report 26, F2)")
        expect("今天jīntiān我们wǒmen去qù【公园】gōngyuán", "公园", passage: "今天我们去公园", "and the word selected in it")
        expect("【我wǒ的de朋友péngyou】", "我的朋友", passage: "我的朋友", "a word with a toneless syllable")
        expect("【我Wǒ是shì学xué生shēng】", "我是学生", passage: "我是学生", "a capital that starts the ruby goes with the rest")
        // Names and places written in pinyin are content, not ruby (review 23, finding 2), and so
        // is pinyin a sentence talks about (review 30, N3): none of it is the reading of the
        // characters right before it.
        for line in ["他叫Lǐ Míng，她叫Wáng Fāng。", "我们在Chóngqìng吃了火锅，然后去Chéngdū。", "我的老师是Zhāng老师，他教我们Hànyǔ。",
                     "我姓Wáng，他姓Lǐ。", "我们学了lǎoshī和tóngxué。",
                     "“妈”读mā，“马”读mǎ。", "这个字读shì，那个字读shí。", "他说的是nǐ hǎo，不是nín hǎo。", "我在café工作，他在café吃饭。",
                     "我喜欢Pokémon，也喜欢Pokémon卡。"] {
            let ends = { (c: Character) in isCJK(c) || c.isLetter }
            let want = line.drop { !ends($0) }.reversed().drop { !ends($0) }.reversed()
            expect("【\(line)】", String(want), passage: line, "pinyin that isn't the reading before it stays: \(line)")
        }
        expect("【我去了Běijīng和Shànghǎi，在北京Běijīng住de很好】", "我去了Běijīng和Shànghǎi，在北京住de很好",
               "a place stays; the same place written after its characters is their reading and goes")
        expect("【王老师Wáng lǎoshī来了。】", "王老师来了", passage: "王老师来了。", "a name after a title is the reading of both, and goes")
        expect("【王Wáng老师lǎoshī好hǎo。】", "王老师好", passage: "王老师好。", "pinyin after a name and a title")
        // In text that has ruby, pinyin that is not a reading still stays.
        expect("【你nǐ好hǎo，我叫Mǎlì，她是de。】", "你好，我叫Mǎlì，她是de", "beside ruby, a name and a syllable that read no character before them stay")
        expect("【你nǐ好hǎo，这是a，那是iPhone。】", "你好，这是a，那是iPhone", "beside ruby, English stays")
        expect("【火锅huǒguō很好吃hǎochī，我们在Chóngqìng吃。】", "火锅很好吃，我们在Chóngqìng吃", "words read, a place kept")
        expect("【学生xuésheng们men好hǎo】", "学生们好", passage: "学生们好", "a neutral tone and an unmarked syllable")
        expect("【请问qǐngwèn，你叫什么名字míngzi？】", "请问，你叫什么名字", "readings of two-character words")
        expect("【女nǚ儿ér，绿lǜ色sè】", "女儿，绿色", "ü as written")
        expect("【女nv3儿er】", "女nv3儿er", "numbered pinyin is not ruby")
        expect("【绿lv色sè，去qù哪儿nǎr】", "绿色，去哪儿", "ü written as v, and a syllable with -r read over 儿")
        expect("【银行yínháng，行xíng不行bùxíng】", "银行，行不行", "a character with two readings, either one")
        expect("【一yī二èr三sān】", "一二三", passage: "一二三", "pinyin before a numeral")
        let none = TextNormalizer.normalize(Array("你nǐ好hǎo世界"), range: 0..<9, origin: .focused)
        check(String(none.passage) == "你nǐ好hǎo世界", "with no readings to compare with, no pinyin goes")
        check(cleanedOf("【你nǐ好hǎo】") == [.ruby], "the ruby rule is the one named")
        let overRuby = TextNormalizer.normalize(Array("你nǐ好hǎo世界"), range: 2..<2, origin: .pointer, readings: readings)
        check(overRuby.range == 1..<1 && overRuby.passage[1] == "好", "pointing at pinyin lands on the next character")

        // 5. The citation Books and Kindle add to copied text. Only copied text is looked at.
        let books = "“活着”\n\nExcerpt From\n活着\n余华\nThis material may be protected by copyright."
        expect("【\(books)】", "活着", passage: "“活着”", origin: .clipboard, "Books' block is cut from copied text")
        check(String(clean("【\(books)】", .focused).passage).contains("Excerpt From"), "and stays in text that was not copied")
        expect("【“他笑了。”\n\n摘录来自\n活着\n余华\n此材料可能受版权保护。】", "他笑了", passage: "“他笑了。”", origin: .clipboard, "the same block in Chinese")
        expect("【“他笑了。”\n\nExcerpt From: 余华. “活着.” Apple Books. 】", "他笑了", passage: "“他笑了。”", origin: .clipboard, "the older one-line form")
        expect("【他笑了。\n\n余华. 活着 (Kindle Locations 12-13). Kindle Edition. 】", "他笑了", passage: "他笑了。", origin: .clipboard, "Kindle's paragraph")
        expect("【第一段。\n\n第二段。】", "第一段。\n\n第二段", origin: .clipboard, "copied paragraphs without a citation stay")
        check(TextNormalizer.normalize(Array(books), range: 0..<books.count, origin: .clipboard).cleaned.contains(.citation), "the citation rule is the one named")

        // 6. What the text is. Report 06's Japanese and Cantonese selections (its c5 lines), then
        // Mandarin text that must stay Mandarin: unsure says Mandarin (or mixed, which cards treat the same).
        func kind(_ text: String, _ want: TextKind, _ what: String) {
            let got = clean(text).kind
            check(got == want, "\(want.rawValue): \(what)" + (got == want ? "" : " (got \(got.rawValue))"))
        }
        kind("【今日は天気がいいですね】", .japanese, "a Japanese sentence")
        kind("【私は学生です】", .japanese, "a short Japanese sentence")
        kind("【東京大学に行きます】", .japanese, "mostly Chinese characters, kana endings")
        kind("彼は【先生】です。", .japanese, "a word of Chinese characters in a Japanese sentence")
        kind("【勉強】します。", .japanese, "勉強 before します")
        kind("【大丈夫】ですか", .japanese, "大丈夫 before ですか")
        kind("【手紙】を書く", .japanese, "手紙 before を書く")
        kind("【我哋聽日去邊度食飯呀】", .cantonese, "a Cantonese sentence (哋)")
        kind("【佢冇嚟】", .cantonese, "佢冇嚟")
        kind("我食【咗】飯喇。", .cantonese, "咗 selected")
        kind("呢個係我【嘅】。", .cantonese, "嘅 selected")
        kind("【你做乜嘢啊】", .cantonese, "乜嘢")
        kind("【唔該晒】", .cantonese, "唔該晒")
        kind("我食咗【飯】喇。", .cantonese, "another word of a Cantonese sentence")
        kind("【我們覺得這個問題很複雜】", .mandarin, "traditional characters are Mandarin")
        kind("【學而時習之，不亦說乎】", .mandarin, "classical Chinese")
        kind("【大韓民國】", .mandarin, "Chinese characters alone say nothing")
        kind("【yyds】", .noChinese, "no Chinese character selected")
        kind("【かんじ】", .noChinese, "kana alone is not Chinese text")
        kind("我喜欢吃【たこ焼き】。", .japanese, "a Japanese word selected in a Mandarin sentence")
        kind("我【喜欢】吃たこ焼き。", .mixed, "a Mandarin word beside a Japanese one")
        kind("【我喜欢吃たこ焼き】", .mixed, "a Mandarin sentence with a Japanese word in it")
        kind("今天去看【电影】『千と千尋の神隠し』，人很多。", .mixed, "a Japanese title quoted in a Mandarin sentence")
        kind("【优の良品】", .mixed, "の in a shop name")
        kind("这是我の【最爱】", .mixed, "の used for 的")
        kind("【今天好开心】(ノへ￣、)", .mandarin, "kana in an emoticon is not written text")
        kind("【今天好开心ヾ(≧▽≦*)o】", .mandarin, "an emoticon in the selection")
        kind("【乔治・华盛顿】", .mandarin, "the name dot is not kana")
        kind("【唔，我知道了】", .mandarin, "唔 as a sound")
        kind("他【乜斜】着眼睛看人。", .mandarin, "乜斜 is a Mandarin word")
        kind("第一句是日文です。【第二句是中文】。", .mandarin, "kana in another sentence")
        kind("彼は【先生】です。这是中文。", .japanese, "and the other way round")
        let pointedKind = TextNormalizer.normalize(Array("手紙を書く"), range: 0..<0, origin: .pointer).kind
        check(pointedKind == .japanese, "a pointed character is judged by its sentence too")
        // Mandarin with a loanword in kana (review 23, finding 1): never Japanese, as a whole
        // line or at any of its characters pointed at.
        let loanwords = ["他喜欢カラオケ。", "我们去唱カラオケ吧。", "朋友送我一本マンガ。", "妹妹买了ポケモン卡片。", "日本的おでん真好吃。", "他在家里看アニメ。",
                         "这家店叫すき家。", "她最近迷上了コスプレ。", "他喜歡カラオケ。", "朋友送我一本漫畫和一些グッズ。", "下班后去居酒屋喝ビール。", "我買了一台ソニー的電視。"]
        let calledJapanese = loanwords.filter { line in
            let p = Array(line)
            return TextNormalizer.normalize(p, range: 0..<p.count, origin: .focused).kind == .japanese
                || p.indices.contains { isCJK(p[$0]) && TextNormalizer.normalize(p, range: $0..<$0, origin: .pointer).kind == .japanese }
        }
        check(calledJapanese.isEmpty, "Mandarin with a word in kana is not Japanese, selected or pointed at (\(calledJapanese.count) of \(loanwords.count) wrong\(calledJapanese.isEmpty ? "" : ": " + calledJapanese.joined(separator: " ")))")
        kind("他喜欢【カラオケ】。", .noChinese, "a katakana word alone is not Chinese text")
        kind("【東京の天気は晴れです】", .japanese, "Japanese with katakana and hiragana")

        // In title marks.
        func titled(_ text: String, _ want: Bool, _ what: String) { check(clean(text).inTitleMarks == want, what) }
        titled("【《三体》】", true, "a title selected with its marks")
        titled("我在看《【三体】》。", true, "a title selected without them")
        titled("《【流浪】地球》很好看", true, "part of a title")
        titled("《三体》【很好看】", false, "text after a title")
        titled("【《三体》和《流浪地球》】", false, "two titles and the word between")
        titled("《三体》【和】《流浪地球》", false, "the word between two titles")
        titled("【三体】", false, "no marks")
        check(String(clean("【《三体》】").passage) == "《三体》", "the marks stay in the passage")

        // 7. A pointed character (an empty range) lands on the same character.
        let pointed = TextNormalizer.normalize(Array("他跟着师\n父学了三年。"), range: 5..<5, origin: .pointer)
        check(pointed.range == 4..<4 && pointed.passage[4] == "父", "a pointed character after a removed break is still the one pointed at")
        let onBreak = TextNormalizer.normalize(Array("他跟着师\n父学了三年。"), range: 4..<4, origin: .pointer)
        check(onBreak.range == 4..<4, "pointing at a removed break lands on the next character")
        let atEnd = TextNormalizer.normalize(Array("师\n父"), range: 3..<3, origin: .pointer)
        check(atEnd.range == 2..<2, "pointing past the end stays past the end")

        // 8. The property, on random text: Chinese, Latin, punctuation and what the rules remove,
        // with a random selection (one in six is a pointed character).
        var seed: UInt64 = 0x1A2B3C4D5E6F7788
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        let ordinary: [Character] = Array("我们的经济发展很快跟着师父学了三年研究生命起源abcXYZ12，。！？“”《》()-")
        let removable: [Character] = ["\n", "\n", "\n", " ", " ", "\r\n", "\t", "\u{3000}"]
        var signs = 0
        var wrongOld = 0, oldLost = 0, spaced = 0, wrongSource = 0, wrongLost = 0, wrongAlone = 0, wrongTwice = 0, trials = 0
        var firstFailure: String?
        for _ in 0..<4000 {
            let length = 1 + next(24)
            let passage: [Character] = (0..<length).map { _ in next(3) == 0 ? removable[next(removable.count)] : ordinary[next(ordinary.count)] }
            let a = next(length + 1), b = next(6) == 0 ? a : next(length + 1)
            let range = min(a, b)..<max(a, b)
            let t = TextNormalizer.normalize(passage, range: range, origin: .focused)
            trials += 1
            var failed: [String] = []
            // The rules as they were written before the normaliser, tracking the range by hand.
            // (Spaced characters are closed up now; those texts are counted apart.)
            let old = OldRules.trimmed(passage, range)
            let alone = TextNormalizer.normalize(Array(passage[range]), range: 0..<range.count, origin: .focused)
            let closedUp = t.cleaned.contains(.spaced) || alone.cleaned.contains(.spaced)
            if closedUp { spaced += 1 }
            // (An empty selection has no place: the old rules left one after a kept break, not in it.)
            if !closedUp, old.passage != t.passage || (old.range != t.range && !(old.range.isEmpty && t.range.isEmpty)) {
                // The old rules never set an end that fell inside a removed break (师⏎|　父, after the
                // break and before the next line's indent): the start went to the passage's start,
                // the end to 0. Those are counted apart; anything else is a difference.
                let kept = Set(t.source)
                let insideRemoved = [range.lowerBound, range.upperBound].contains { $0 > 0 && $0 < passage.count && !kept.contains($0 - 1) && !kept.contains($0) }
                // The trim now keeps a sign on a number (-5, +3): one character more at the start.
                let signKept = old.passage == t.passage && old.range.upperBound == t.range.upperBound && t.range.lowerBound == old.range.lowerBound - 1
                    && "-+".contains(t.passage[t.range.lowerBound]) && t.passage[old.range.lowerBound].isNumber
                if old.passage == t.passage, insideRemoved { oldLost += 1 } else if signKept { signs += 1 } else { wrongOld += 1; failed.append("old rules") }
            }
            // Mapped back, every selected character is one the reader selected, unchanged.
            if !t.range.allSatisfy({ range.contains(t.source[$0]) && passage[t.source[$0]] == t.passage[$0] }) { wrongSource += 1; failed.append("source") }
            // No selected word character is lost.
            func word(_ c: Character) -> Bool { isCJK(c) || c.isLetter || c.isNumber }
            if passage[range].filter(word) != t.passage[t.range].filter(word) { wrongLost += 1; failed.append("lost") }
            // The same as cleaning the selected text on its own (but for the spaces of spaced
            // characters: whether those go depends on the characters around the selection).
            func unspaced(_ c: Character) -> Bool { !closedUp || !c.isWhitespace }
            if alone.passage[alone.range].filter(unspaced) != t.passage[t.range].filter(unspaced) { wrongAlone += 1; failed.append("alone") }
            // Cleaning what is already clean changes nothing.
            let twice = TextNormalizer.normalize(t.passage, range: t.range, origin: .focused)
            if twice.passage != t.passage || twice.range != t.range { wrongTwice += 1; failed.append("twice") }
            if !failed.isEmpty, firstFailure == nil {
                firstFailure = "\(failed.joined(separator: ", ")): \(String(passage).debugDescription) \(range) → \(String(t.passage).debugDescription) \(t.range), before \(old.range)"
            }
        }
        check(wrongOld == 0, "the same passage and range as the rules had before, on \(trials - spaced) random texts (\(wrongOld) differ; \(oldLost) more where the old rules lost an end inside a removed break; \(signs) where a sign on a number is kept; \(spaced) texts with spaced characters left out)")
        check(wrongSource == 0, "every selected character maps back to one the reader selected (\(wrongSource) wrong)")
        check(wrongLost == 0, "no selected character, letter or digit is lost (\(wrongLost) wrong)")
        check(wrongAlone == 0, "the selection reads the same as when cleaned on its own (\(wrongAlone) wrong)")
        check(wrongTwice == 0, "cleaning clean text changes nothing (\(wrongTwice) wrong)")
        if let firstFailure { report.append("      first: " + firstFailure) }

        // 9. The same on random text with what the new rules remove in it: invisible characters,
        // single spaces, pinyin after characters and in brackets.
        let pieces: [[Character]] = [
            ["\u{200B}"], ["\u{200C}"], ["\u{200D}"], ["\u{2060}"], ["\u{FEFF}"], ["\u{00AD}"], [" "], [" "], [" "], ["\u{3000}"], ["\n"],
            Array("nǐ"), Array("hǎo"), Array("zhōng guó"), Array("de"), Array("(shì)"), Array("（xué）"), Array("app"), Array("é"),
        ]
        let hidden: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD]
        /// A character as the invisible rule leaves it.
        func bare(_ c: Character) -> String { String(String.UnicodeScalarView(c.unicodeScalars.filter { !hidden.contains($0.value) })) }
        var fired: Cleaned = [], newSource = 0, newLost = 0, newTwice = 0, newTrials = 0
        var firstNew: String?
        for _ in 0..<4000 {
            var text = ""
            for _ in 0..<(1 + next(16)) {
                if next(5) < 2 { text.append(String(pieces[next(pieces.count)])) } else { text.append(ordinary[next(ordinary.count)]) }
            }
            // As an app hands it over: a joiner is part of the character before it.
            let passage = Array(text)
            let a = next(passage.count + 1), b = next(6) == 0 ? a : next(passage.count + 1)
            let range = min(a, b)..<max(a, b)
            let t = TextNormalizer.normalize(passage, range: range, origin: .focused, readings: readings)
            newTrials += 1
            fired.formUnion(t.cleaned)
            var failed: [String] = []
            // Every selected character is one the reader selected, with at most a joiner taken off it.
            if !t.range.allSatisfy({ range.contains(t.source[$0]) && bare(passage[t.source[$0]]) == bare(t.passage[$0]) }) { newSource += 1; failed.append("source") }
            // No Chinese character is lost, in the selection or anywhere else.
            func chinese(_ text: some Sequence<Character>) -> String { text.filter(isCJK).map(bare).joined() }
            if chinese(passage[range]) != chinese(t.passage[t.range]) || chinese(passage) != chinese(t.passage) { newLost += 1; failed.append("lost") }
            let twice = TextNormalizer.normalize(t.passage, range: t.range, origin: .focused, readings: readings)
            if twice.passage != t.passage || twice.range != t.range { newTwice += 1; failed.append("twice") }
            if !failed.isEmpty, firstNew == nil {
                firstNew = "\(failed.joined(separator: ", ")): \(String(passage).debugDescription) \(range) → \(String(t.passage).debugDescription) \(t.range)"
            }
        }
        check(fired.isSuperset(of: [.invisible, .unwrapped, .spaced, .ruby]), "\(newTrials) random texts with invisible characters, spaces and pinyin: every rule ran")
        check(newSource == 0, "every selected character maps back to one the reader selected (\(newSource) wrong)")
        check(newLost == 0, "no Chinese character is lost, selected or not (\(newLost) wrong)")
        check(newTwice == 0, "cleaning clean text changes nothing (\(newTwice) wrong)")
        if let firstNew { report.append("      first: " + firstNew) }

        // 10. Long copied text (review 23, finding 4): 200,000 characters in 3,000 paragraphs,
        // with Books' citation after them, clean in one pass over the text, and once per read.
        // The eye's length test comes before the dictionary, so pinyin over the characters is
        // still in the text: an annotated passage the card takes must not be refused for it.
        var annotated = ""
        while annotated.count < 420 { annotated += "我们 wǒmen 今天 jīntiān 去 qù 公园 gōngyuán 散步 sànbù。" }
        let annotatedRead = Selection(passage: Array(annotated), range: 0..<annotated.count, bounds: nil, origin: ReadOrigin(source: .focused))
        check(annotated.count > LookupPlan.maxSelection && LookupPlan.worth(annotatedRead) == nil,
              "\(annotated.count) characters with pinyin over them are offered the eye (about a third are Chinese)")
        let plain = String(repeating: "我们今天去公园散步。", count: 60)
        check(LookupPlan.worth(Selection(passage: Array(plain), range: 0..<plain.count, bounds: nil, origin: ReadOrigin(source: .focused))) == .tooLong,
              "\(plain.count) Chinese characters are still too long for the eye")
        let paragraph = "他们在会议上讨论了经济发展的问题，大家都很认真地听着，也提出了很多不同的想法和意见。会议一直开到很晚才结束。"
        var long = ""
        while long.count < 200_000 { long += paragraph + "\n\n" }
        long += "Excerpt From\n活着\n余华\nThis material may be protected by copyright."
        let longRead = Selection(passage: Array(long), range: 0..<long.count, bounds: nil, origin: ReadOrigin(source: .clipboard))
        let clock = ContinuousClock()
        var longClean: CleanText?
        let once = clock.measure { longClean = TextNormalizer.normalize(longRead.passage, range: longRead.range, origin: .clipboard) }
        check(longClean.map { !String($0.passage).contains("Excerpt From") && $0.passage.count > 199_000 } ?? false,
              "the citation is cut after \(long.count) copied characters, and nothing before it")
        _ = LookupPlan.cleaned(longRead)
        let again = clock.measure { for _ in 0..<3 { _ = LookupPlan.worth(longRead) } }
        if timed {
            let ms = { (d: Duration) in Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
            check(ms(once) < 50, String(format: "%d copied characters clean in under 50 ms (%.1f ms on this machine)", long.count, ms(once)))
            check(ms(again) < 1, String(format: "the same read asked about three more times is not cleaned again (%.2f ms)", ms(again)))
        }
        return (report, failures)
    }
}

/// `Selection.trimmed()` and `unwrapped()` as they were before the normaliser (release-1.2 at
/// fd5c15f, Selection.swift), kept only to compare with.
private enum OldRules {
    static func trimmed(_ passage: [Character], _ range: Range<Int>) -> (passage: [Character], range: Range<Int>) {
        let s = unwrapped(passage, range)
        var lo = s.range.lowerBound, hi = s.range.upperBound
        func keep(_ c: Character) -> Bool { isCJK(c) || c.isLetter || c.isNumber }
        while lo < hi, !keep(s.passage[lo]) { lo += 1 }
        while hi > lo, !keep(s.passage[hi - 1]) { hi -= 1 }
        return (s.passage, lo..<hi)
    }

    static func unwrapped(_ passage: [Character], _ range: Range<Int>) -> (passage: [Character], range: Range<Int>) {
        var out: [Character] = []
        var lo = 0, hi = 0
        var i = 0
        while i <= passage.count {
            if i == range.lowerBound { lo = out.count }
            if i == range.upperBound { hi = out.count }
            guard i < passage.count else { break }
            guard passage[i].isNewline else { out.append(passage[i]); i += 1; continue }
            var end = i
            var breaks = 0
            while end < passage.count, passage[end].isWhitespace {
                if passage[end].isNewline { breaks += 1 }
                end += 1
            }
            var kept = out.count
            while kept > 0, out[kept - 1].isWhitespace { kept -= 1 }
            let prev = kept > 0 ? out[kept - 1] : nil, next = end < passage.count ? passage[end] : nil
            guard breaks == 1, let prev, let next, !prev.isASCII || !next.isASCII else {
                out.append(contentsOf: passage[i..<end])
                for j in i...end where j == range.lowerBound || j == range.upperBound {
                    if j == range.lowerBound { lo = out.count }
                    if j == range.upperBound { hi = out.count }
                }
                i = end
                continue
            }
            out.removeSubrange(kept...)
            if range.lowerBound >= kept, range.lowerBound <= end { lo = min(lo, kept) }
            if range.upperBound >= kept, range.upperBound <= end { hi = min(hi, kept) }
            i = end
        }
        // As `Selection.init` clamped it.
        let a = min(max(0, lo), out.count)
        return (out, a..<min(max(a, max(lo, hi)), out.count))
    }
}
