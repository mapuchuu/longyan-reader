import Foundation

/// Surnames. The dictionary's senses leave out its "surname X" lines (they would crowd every
/// common character's list), so without this 王 in 王老师 is a "king". Only the two cases that
/// are near certain count: 姓 right before the surname (他姓王), or a title right after it
/// (王老师, 张经理). Everything else behaves as before. It reads only the characters, never the
/// tokenizer, so the Mac and Windows agree. No model call. The card shows a fixed line, as 的
/// has (`GrammarWords`).
package enum Names {
    /// Common surnames, plus those read differently as a name (单 Shàn, 解 Xiè, 曾 Zēng, 仇 Qiú,
    /// 区 Ōu, 查 Zhā, 朴 Piáo). Left out: surnames that are mostly prepositions or function words
    /// (和 向 于 从 同 那 成 新 原 全 所 古 文 牛 …): 向老师请教 is "ask the teacher".
    static let surnames: Set<String> = Set("""
    王李张刘陈杨黄赵吴周徐孙马朱胡郭何高林罗郑梁谢宋唐许韩冯邓曹彭曾肖萧田董袁潘蒋蔡余杜叶程苏魏吕丁任沈姚卢姜崔钟谭陆汪范金石廖贾夏韦付傅方白邹孟熊秦邱江尹薛闫阎段雷侯龙史陶黎贺顾毛郝龚邵万钱严覃武戴莫孔汤单解仇区查朴\
    張劉陳楊黃趙吳孫馬鄭羅謝韓馮鄧彭蕭葉蘇呂鍾譚陸賈韋鄒薛閻賀顧龔萬錢嚴湯單區
    """.filter(isCJK).map(String.init)).union(["欧阳", "司马", "诸葛", "上官", "司徒", "皇甫", "令狐", "慕容", "夏侯", "公孙",
                                              "歐陽", "司馬", "諸葛", "公孫"])

    /// Surnames that are as often a verb, adverb or noun right before a title (他任校长, 他曾教授过,
    /// 我要查医生的资料, 区经理, 戴医生的口罩, 付老板钱): only 姓 before them counts.
    static let onlyAfterXing = Set("任曾查区戴付區".map(String.init))

    /// Titles that follow a surname: 王老师, 高先生. Two characters or more; 总 and 老 alone are
    /// left out (高总是, 王老 are too often something else).
    static let titles = ["老师", "先生", "女士", "小姐", "太太", "夫人", "医生", "大夫", "教授", "博士", "师傅", "师父",
                         "同学", "经理", "主任", "校长", "局长", "院长", "部长", "科长", "处长", "队长", "班长", "厂长",
                         "市长", "县长", "书记", "主席", "老板", "董事长", "律师", "警官", "护士", "教练", "导演",
                         "阿姨", "叔叔", "伯伯", "爷爷", "奶奶", "大爷", "大妈", "大叔", "大哥", "大姐",
                         "老師", "醫生", "師傅", "師父", "同學", "經理", "校長", "局長", "院長", "部長", "科長",
                         "處長", "隊長", "班長", "廠長", "市長", "縣長", "書記", "老闆", "董事長", "律師", "護士",
                         "教練", "導演", "爺爺", "大媽", "大爺"]

    /// Before a surname, a number or a demonstrative makes it a measure word: 一张, 这张, 几张.
    static let countWords = Set("一二两兩三四五六七八九十百千万萬亿億几幾这這那哪每某半整多第0123456789０１２３４５６７８９")

    /// The surname reading of `word` in the dictionary ("Zhang1", "Shan4", "Ou1 yang2"), or nil.
    static func reading(_ word: String, dict: CEDict) -> String? {
        dict.entries(for: word).first {
            $0.definitions.contains { let d = $0.lowercased(); return d.hasPrefix("surname ") || d.hasPrefix("two-character surname ") }
        }?.pinyin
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

    /// 姓 right before it (not inside 百姓, 贵姓, 姓名), or a title right after it. Blocked by a
    /// number or 这/那/几/每 before it (一张老师的照片) and by a dictionary word it makes with the
    /// character before (国王, 紧张, 提高, 对方).
    static func isSurname(_ word: String, in p: [Character], at i: Int, dict: CEDict) -> Bool {
        let j = i + word.count
        func isWord(_ s: String) -> Bool { s.count > 1 && dict.contains(s) }
        func text(_ lo: Int, _ hi: Int) -> String {
            let lo = max(0, lo), hi = min(p.count, hi)
            return lo < hi ? String(p[lo..<hi]) : ""
        }
        let before = p.indices.contains(i - 1) ? p[i - 1] : nil
        if let before, countWords.contains(before) { return false }
        if before == "姓" {
            return !isWord(text(i - 2, i)) && !isWord("姓" + word) && !isWord(text(i, j + 1))
        }
        if let before, isWord(String(before) + word) { return false }
        return !onlyAfterXing.contains(word) && titles.contains(where: text(j, j + 3).hasPrefix)
    }
}
