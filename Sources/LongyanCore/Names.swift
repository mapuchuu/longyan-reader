import Foundation

/// Surnames. The dictionary's senses leave out its "surname X" lines (they would crowd every
/// common character's list), so without this 张 in 张伟 is a "sheet" and 王 in 王老师 a "king".
/// A character counts as a surname here only on strong evidence from the characters around it,
/// never from the tokenizer, so the Mac and Windows give the same answer; when unsure, it doesn't.
/// No model call. The card shows it as a fixed line, as 的 has (`GrammarWords`).
package enum Names {
    /// Common surnames, plus those read differently as a name (单 Shàn, 解 Xiè, 曾 Zēng, 仇 Qiú,
    /// 区 Ōu, 查 Zhā, 朴 Piáo). Left out on purpose: surnames that are mostly prepositions or
    /// function words in running text (和 向 于 从 同 那 成 新 原 全 所 古 文 牛), which a title
    /// after them doesn't settle (向老师请教 is "ask the teacher").
    static let surnames: Set<String> = Set("""
    王李张刘陈杨黄赵吴周徐孙马朱胡郭何高林罗郑梁谢宋唐许韩冯邓曹彭曾肖萧田董袁潘蒋蔡余杜叶程苏魏吕丁任沈姚卢姜崔钟谭陆汪范金石廖贾夏韦付傅方白邹孟熊秦邱江尹薛闫阎段雷侯龙史陶黎贺顾毛郝龚邵万钱严覃武戴莫孔汤单解仇区查朴\
    張劉陳楊黃趙吳孫馬鄭羅謝韓馮鄧彭蕭葉蘇呂鍾譚陸賈韋鄒薛閻賀顧龔萬錢嚴湯單區
    """.filter(isCJK).map(String.init)).union(["欧阳", "司马", "诸葛", "上官", "司徒", "皇甫", "令狐", "慕容", "夏侯", "公孙",
                                              "歐陽", "司馬", "諸葛", "公孫"])

    /// Titles that follow a surname: 王老师, 高先生. Two characters or more; 总 and 老 alone are
    /// left out (高总是, 王老 are too often something else).
    static let titles = ["老师", "先生", "女士", "小姐", "太太", "夫人", "医生", "大夫", "教授", "博士", "师傅", "师父",
                         "同学", "经理", "主任", "校长", "局长", "院长", "部长", "科长", "处长", "队长", "班长", "厂长",
                         "市长", "县长", "书记", "主席", "老板", "董事长", "律师", "警官", "护士", "教练", "导演",
                         "阿姨", "叔叔", "伯伯", "爷爷", "奶奶", "大爷", "大妈", "大叔", "大哥", "大姐",
                         "老師", "醫生", "師傅", "經理", "書記", "律師", "護士", "教練", "導演"]

    /// Characters common in given names, for a full name with no title (张伟说). A given name is
    /// one or two of these; anything else (林中的, 钱多是) isn't read as one.
    static let givenNameChars = Set("""
    伟芳娜敏静丽强磊军洋勇艳杰娟涛明超秀霞平刚桂华英玲红辉峰建晓志海兰云飞鹏宇浩婷雪龙东波斌宁欣佳颖琳晨阳俊鑫丹萍燕梅莉慧倩薇琪瑶怡婧琦璐蕾楠帆凯翔毅健亮坤博德庆春梦美嘉晶思雨菲瑞洁玉珍凤琴芬莹蓉婉辰轩涵睿泽昊铭豪锋鸿森
    偉麗強軍傑濤剛華輝峰曉誌蘭雲飛鵬婷龍東濱寧穎陽鳳瑩
    """.filter(isCJK))

    /// Surnames that are also everyday words or end a common word (高 黄 白 金 马 钟 汤 …), and
    /// those read differently as names. After 老 or 小 these need a follower too (小黄鸭 is a duck);
    /// the others take any next character that doesn't make a word with them (老王推开门).
    static let wordLike = Set("高黄白金马毛石江林方龙万钱田叶雷余段钟汤孔丁姜梁熊戴莫史单解仇区查朴曾黃馬錢葉鍾湯薑單區".map(String.init))

    /// What comes after a person's name in a sentence: speech and common verbs, 是, 的, 和 ….
    /// Punctuation and the end of the text count too.
    static let followers = Set("说问讲告请叫让是和跟与的在也都就还又今昨明已刚去来给对把被不没很笑想要会能先打写看买做回从正才一喜爱觉认带找见")

    /// A character before a surname that makes it a measure word or a number: 一张, 这张, 几张, 每张.
    static let countWords = Set("一二两三四五六七八九十百千万亿几这那哪每某半整多第这個个0123456789０１２３４５６７８９")

    /// The surname reading of `word` in the dictionary ("Zhang1", "Shan4"), or nil.
    static func reading(_ word: String, dict: CEDict) -> String? {
        dict.entries(for: word).first { $0.definitions.contains { $0.lowercased().hasPrefix("surname ") } }?.pinyin
    }

    /// The fixed line for `word` at `index` in `passage` when it is a surname there, else nil.
    package static func surname(_ word: String, in passage: [Character], at index: Int, dict: CEDict? = CEDict.current) -> GrammarWord? {
        guard surnames.contains(word), let dict, passage.indices.contains(index),
              index + word.count <= passage.count, String(passage[index..<(index + word.count)]) == word,
              isSurname(word, in: passage, at: index, dict: dict),
              let reading = reading(word, dict: dict) else { return nil }
        let marked = Pinyin.syllables(reading).map(\.text).joined()
        return GrammarWord(reading: reading, summary: "surname \(marked)", isName: true)
    }

    /// The evidence, in order: 姓 before it; a title after it; 老 or 小 before it as a form of
    /// address; or a given name after it followed by what follows a person (张伟说, 昨天张伟请).
    /// Blocked by: a number or 这/那/几/每 before it (一张, 这张), and a dictionary word it makes with the
    /// character before (国王, 紧张, 提高, 小马) or, outside a title, after (张开, 王子, 高兴).
    static func isSurname(_ word: String, in p: [Character], at i: Int, dict: CEDict) -> Bool {
        let j = i + word.count
        func char(_ k: Int) -> Character? { p.indices.contains(k) ? p[k] : nil }
        func isWord(_ s: String) -> Bool { s.count > 1 && dict.contains(s) }
        func text(_ r: Range<Int>) -> String { String(p[max(0, r.lowerBound)..<min(p.count, r.upperBound)]) }
        let before = char(i - 1)
        if let before, countWords.contains(before) { return false }
        // 我姓王. Not 百姓 or 姓名 (a word with 姓 on either side).
        if before == "姓" {
            return !isWord(text((i - 2)..<i)) && !isWord("姓" + word) && !isWord(text(i..<(j + 1)))
        }
        if let before, isWord(String(before) + word) { return false }
        // 王老师, 高先生.
        let rest = text(j..<min(p.count, j + 3))
        if titles.contains(where: rest.hasPrefix) { return true }
        // Past here a word made with the next character wins: 张开, 王子, 高兴, 黄河.
        if isWord(text(i..<(j + 1))) || isWord(text(i..<(j + 2))) { return false }
        func endsName(_ k: Int) -> Bool {
            guard let c = char(k) else { return true }
            return !isCJK(c) || followers.contains(c)
        }
        // 老王说, 小张，, 老王推开门. Not 古老, 从小 (老 or 小 inside a word).
        if before == "老" || before == "小" {
            return !isWord(text((i - 2)..<i)) && (endsName(j) || !wordLike.contains(word))
        }
        // 张伟说, 王小明和: one or two given-name characters, then a follower.
        guard word.count == 1 else { return false }
        for length in [2, 1] {
            let given = text(j..<(j + length))
            guard given.count == length, given.allSatisfy({ givenNameChars.contains($0) || ($0 == "小" && length == 2 && $0 == given.first) }),
                  endsName(j + length), !isWord(word + given) else { continue }
            return true
        }
        return false
    }
}
