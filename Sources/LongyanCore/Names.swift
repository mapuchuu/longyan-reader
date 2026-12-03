import Foundation

/// Surnames. The dictionary's senses leave out its "surname X" lines (they would crowd every
/// common character's list), so without this 王 in 他姓王 is a "king". Only 姓 right before a
/// surname counts (他姓王, 我姓单, 她姓欧阳); everything else behaves as before (names found from
/// other context wait for 1.3). It reads only the characters, never the tokenizer, so the Mac and
/// Windows agree. No model call. The card shows a fixed line, as 的 has (`GrammarWords`).
package enum Names {
    /// Common surnames, plus those read differently as a name (单 Shàn, 解 Xiè, 曾 Zēng, 仇 Qiú,
    /// 区 Ōu, 查 Zhā, 朴 Piáo), and two-character ones.
    static let surnames: Set<String> = Set("""
    王李张刘陈杨黄赵吴周徐孙马朱胡郭何高林罗郑梁谢宋唐许韩冯邓曹彭曾肖萧田董袁潘蒋蔡余杜叶程苏魏吕丁任沈姚卢姜崔钟谭陆汪范金石廖贾夏韦付傅方白邹孟熊秦邱江尹薛闫阎段雷侯龙史陶黎贺顾毛郝龚邵万钱严覃武戴莫孔汤单解仇区查朴\
    張劉陳楊黃趙吳孫馬鄭羅謝韓馮鄧彭蕭葉蘇呂鍾譚陸賈韋鄒薛閻賀顧龔萬錢嚴湯單區
    """.filter(isCJK).map(String.init)).union(["欧阳", "司马", "诸葛", "上官", "司徒", "皇甫", "令狐", "慕容", "夏侯", "公孙",
                                              "歐陽", "司馬", "諸葛", "公孫"])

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

    /// 姓 right before it. Not after 百姓 or 贵姓 (老百姓王大爷), not when it starts a word with what
    /// follows (姓高兴, 姓方便面, 姓白天), and not 何 asking a question (不知姓何名谁, 你姓何？).
    static func isSurname(_ word: String, in p: [Character], at i: Int, dict: CEDict) -> Bool {
        let j = i + word.count
        func text(_ lo: Int, _ hi: Int) -> String {
            let lo = max(0, lo), hi = min(p.count, hi)
            return lo < hi ? String(p[lo..<hi]) : ""
        }
        guard text(i - 1, i) == "姓", !["百姓", "贵姓", "貴姓", "异姓", "異姓", "外姓"].contains(text(i - 2, i)) else { return false }
        if j < p.count, isCJK(p[j]), dict.contains(text(i, j + 1)) { return false }
        if word == "何", j == p.count || "名？?".contains(p[j]) { return false }
        return true
    }
}
