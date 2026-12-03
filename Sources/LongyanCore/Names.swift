import Foundation

/// Surnames. The dictionary's senses leave out its "surname X" lines (they would crowd every
/// common character's list), so without this 张 in 张伟 is a "sheet" and 王 in 王老师 a "king".
/// A character counts as a surname here only on strong evidence from the characters around it,
/// never from the tokenizer, so the Mac and Windows give the same answer; when unsure, it doesn't.
/// No model call. The card shows it as a fixed line, as 的 has (`GrammarWords`), and so do the
/// characters of a given name found after one (伟 in 张伟说).
package enum Names {
    /// Common surnames, plus those read differently as a name (单 Shàn, 解 Xiè, 曾 Zēng, 仇 Qiú,
    /// 区 Ōu, 查 Zhā, 朴 Piáo). Left out on purpose: surnames that are mostly prepositions or
    /// function words in running text (和 向 于 从 同 那 成 新 原 全 所 古 文 牛 管 关 常 安 包 …),
    /// which a title after them doesn't settle (向老师请教 is "ask the teacher").
    static let surnames: Set<String> = Set("""
    王李张刘陈杨黄赵吴周徐孙马朱胡郭何高林罗郑梁谢宋唐许韩冯邓曹彭曾肖萧田董袁潘蒋蔡余杜叶程苏魏吕丁任沈姚卢姜崔钟谭陆汪范金石廖贾夏韦付傅方白邹孟熊秦邱江尹薛闫阎段雷侯龙史陶黎贺顾毛郝龚邵万钱严覃武戴莫孔汤单解仇区查朴\
    張劉陳楊黃趙吳孫馬鄭羅謝韓馮鄧彭蕭葉蘇呂鍾譚陸賈韋鄒薛閻賀顧龔萬錢嚴湯單區
    """.filter(isCJK).map(String.init)).union(["欧阳", "司马", "诸葛", "上官", "司徒", "皇甫", "令狐", "慕容", "夏侯", "公孙",
                                              "歐陽", "司馬", "諸葛", "公孫"])

    /// Surnames that are just as often a verb, adverb or noun right before a title (他任校长,
    /// 他曾教授过, 我要查医生的资料, 区经理, 戴医生的口罩, 付老板钱): only 姓 before them counts.
    static let onlyAfterXing = Set("任曾查区戴付區".map(String.init))

    /// Titles that follow a surname: 王老师, 高先生. Two characters or more; 总 and 老 alone are
    /// left out (高总是, 王老 are too often something else).
    static let titles = ["老师", "先生", "女士", "小姐", "太太", "夫人", "医生", "大夫", "教授", "博士", "师傅", "师父",
                         "同学", "经理", "主任", "校长", "局长", "院长", "部长", "科长", "处长", "队长", "班长", "厂长",
                         "市长", "县长", "书记", "主席", "老板", "董事长", "律师", "警官", "护士", "教练", "导演",
                         "阿姨", "叔叔", "伯伯", "爷爷", "奶奶", "大爷", "大妈", "大叔", "大哥", "大姐",
                         "老師", "醫生", "師傅", "經理", "書記", "律師", "護士", "教練", "導演"]

    /// Surnames taken after 老 or 小 (老王, 小张): ones that are not also an everyday word, plus 高
    /// and 马, which the strict follower rule below keeps apart from 老高 "very high" and 老马 "old horse".
    static let addressSurnames = Set("""
    王张李刘陈杨赵吴周徐孙朱胡郭何罗郑谢宋唐许韩冯邓曹彭肖萧潘蒋蔡杜程苏魏吕沈姚卢崔谭陆汪范廖贾夏韦邹孟秦邱尹薛闫侯贺顾郝龚邵高马\
    張劉陳楊趙吳孫鄭羅謝韓馮鄧蕭蔣蘇呂盧譚陸賈韋鄒賀顧龔馬
    """.filter(isCJK).map(String.init))

    /// Characters common in given names, for a full name with no title (张伟说). Left out: ones
    /// that are as often an adverb, verb or adjective right after a surname-like character
    /// (刚 明 亮 红 东 平 宁 美 德 洁 波 龙 文 飞: 钱刚才, 白亮, 叶红, 江东, 马飞也似地).
    static let givenNameChars = Set("""
    伟芳娜敏静丽强磊军洋勇艳杰娟涛超秀霞桂华英玲辉峰建晓志海兰云鹏宇浩婷雪斌欣佳颖琳晨阳俊鑫丹萍燕梅莉慧倩薇琪瑶怡婧琦璐蕾楠帆凯翔毅健坤博庆春梦嘉晶思雨菲瑞玉珍凤琴芬莹蓉婉辰轩涵睿泽昊铭豪锋鸿森
    偉麗強軍傑濤華輝曉誌蘭雲鵬穎陽鳳瑩
    """.filter(isCJK))

    /// The second character of a two-character given name may also be one of the risky ones
    /// (小明, 晓东, 海波): after a first name character they rarely start something else.
    static let secondGivenChars = givenNameChars.union("明亮红东平宁美德洁波龙文飞刚紅東寧龍飛剛")

    /// What a person does right after their name: speech, asking, 和/跟, 也/都/就.
    static let strongFollowers = Set("说說问問告讲講请請叫让讓和跟与與也都就")
    /// After a two-character given name, or 老王 / 小张, more can follow: other verbs of what a
    /// person does (推, 代, 负, 低 …), questions, pronouns.
    static let followers = strongFollowers.union("吗嗎呢吧啊呀是在还還又今昨明已刚剛去来來给給对對把被不没沒很笑哭想要会會能先打写寫看买買做回从從正才喜爱愛觉覺认認带帶找见見他她你我家推拉抬低拿坐站开開关關吃喝穿住代负負管帮幫接送听聽读讀唱睡醒忙干幹拍")

    /// Before a surname: a number or a demonstrative makes it a measure word (一张, 这张, 几张).
    static let countWords = Set("一二两兩三四五六七八九十百千万萬亿億几幾这這那哪每某半整多第0123456789０１２３４５６７８９")
    /// Before 老 or 小: a measure word (一口老钟, 一只小熊, 有个小孔) or a degree word (跳得老高,
    /// 这么小) makes 老/小 an adjective or an adverb, not a form of address.
    static let measureWords = Set("个個口只隻块塊张張条條段本件位头頭匹根支片家间間层層座杯碗双雙对對")
    static let notAddress = countWords.union(measureWords).union("有得很太真挺最更好么麼")
    /// Before a surname, words that take it as an object (喜欢戴玉的, 把钱刚给, 用汤): a given name
    /// then needs a strong follower.
    static let takesObject = ["把", "被", "用", "想", "要", "爱", "愛", "戴", "穿", "买", "買", "卖", "賣", "拿", "吃", "喝", "花", "付", "喜欢", "喜歡"]
    /// Before a surname, words after which a name may end the sentence (我叫黄磊。我见到了张伟。).
    static let namingContext = ["叫", "给", "給", "找", "问", "問", "和", "跟", "对", "對", "见", "見", "让", "讓", "请", "請", "陪", "帮", "幫", "等", "是", "到了", "叫他", "叫她", "叫我", "叫你"]

    /// The surname reading of `word` in the dictionary ("Zhang1", "Shan4", "Ou1 yang2"), or nil.
    static func reading(_ word: String, dict: CEDict) -> String? {
        dict.entries(for: word).first {
            $0.definitions.contains { let d = $0.lowercased(); return d.hasPrefix("surname ") || d.hasPrefix("two-character surname ") }
        }?.pinyin
    }

    /// What the characters around a surname show.
    enum Evidence: Equatable {
        case none
        case surname
        /// A given name follows, over this range of the passage (伟 in 张伟说).
        case given(Range<Int>)
    }

    /// The fixed line for `word` at `index` in `passage` when it is a surname there, or part of a
    /// given name after one; else nil.
    package static func line(_ word: String, in passage: [Character], at index: Int, dict: CEDict? = CEDict.current) -> GrammarWord? {
        guard let dict, passage.indices.contains(index), index + word.count <= passage.count,
              String(passage[index..<(index + word.count)]) == word else { return nil }
        if surnames.contains(word), evidence(word, in: passage, at: index, dict: dict) != .none, let reading = reading(word, dict: dict) {
            return GrammarWord(reading: reading, summary: "surname \(joined(reading))", isName: true)
        }
        // A given name's characters: a surname shortly before whose given name covers this word.
        let end = index + word.count
        for start in stride(from: max(0, index - 3), to: index, by: 1) {
            for length in [1, 2] where start + length <= index {
                let candidate = String(passage[start..<(start + length)])
                guard surnames.contains(candidate),
                      case .given(let given) = evidence(candidate, in: passage, at: start, dict: dict),
                      given.lowerBound <= index, end <= given.upperBound,
                      let reading = dict.senses(for: word).first?.pinyin else { continue }
                return GrammarWord(reading: reading, summary: "part of the name \(candidate)\(String(passage[given]))", isName: true)
            }
        }
        return nil
    }

    private static func joined(_ reading: String) -> String { Pinyin.syllables(reading).map(\.text).joined() }

    /// The evidence, in order: 姓 before it; a title after it (not for 任 曾 查 区 戴 付); 老 or 小
    /// before it as a form of address, followed by what a person does; or a given name after it
    /// followed by what a person does (张伟说, 昨天张伟请).
    /// Blocked by: a number or 这/那/几/每 before it (一张, 这张); a dictionary word it makes with the
    /// character before (国王, 紧张, 提高, 小马) or a longer one it sits inside (满江红); and, outside a
    /// title, a word it starts (张开, 王子, 高兴).
    static func evidence(_ word: String, in p: [Character], at i: Int, dict: CEDict) -> Evidence {
        let j = i + word.count
        func char(_ k: Int) -> Character? { p.indices.contains(k) ? p[k] : nil }
        func isWord(_ s: String) -> Bool { s.count > 1 && dict.contains(s) }
        func text(_ r: Range<Int>) -> String {
            let lo = max(0, r.lowerBound), hi = min(p.count, r.upperBound)
            return lo < hi ? String(p[lo..<hi]) : ""
        }
        func endsBefore(_ list: [String], at k: Int) -> Bool { list.contains { text((k - $0.count)..<k) == $0 } }
        let before = char(i - 1)
        if let before, countWords.contains(before) { return .none }
        // 我姓王, 她随母姓张. Not 百姓 or 姓名 (a word with 姓 on either side).
        if before == "姓" {
            return !isWord(text((i - 2)..<i)) && !isWord("姓" + word) && !isWord(text(i..<(j + 1))) ? .surname : .none
        }
        if let before, isWord(String(before) + word) { return .none }
        // Inside a longer word that starts before it: 满江红, 老百姓.
        for start in stride(from: max(0, i - 3), to: i, by: 1) {
            for end in stride(from: max(j, start + 3), through: min(p.count, start + 6), by: 1) where isWord(text(start..<end)) { return .none }
        }
        // 王老师, 高先生.
        let rest = text(j..<(j + 3))
        if titles.contains(where: rest.hasPrefix) { return onlyAfterXing.contains(word) ? .none : .surname }
        // Past here any word it starts wins: 张开, 王子, 高兴, 黄河.
        for end in stride(from: j + 1, through: min(p.count, i + 4), by: 1) where isWord(text(i..<end)) { return .none }
        func isEnd(_ k: Int) -> Bool { char(k).map { !isCJK($0) } ?? true }
        func clauseStart(_ k: Int) -> Bool { char(k - 1).map { !isCJK($0) } ?? true }
        // 老王说, 小张，你来, 交给小李. Not 跳得老高, 一只小熊, 墙上有个小孔, 这家店用的是老汤, 他老张着嘴.
        if before == "老" || before == "小" {
            guard word.count == 1, addressSurnames.contains(word), !(char(i - 2).map(notAddress.contains) ?? false),
                  !isWord(text((i - 2)..<i)), !isWord(text((i - 3)..<i)) else { return .none }
            if let next = char(j), followers.contains(next) { return .surname }
            return isEnd(j) && char(j) != "的" && (clauseStart(i - 1) || endsBefore(namingContext, at: i - 1)) ? .surname : .none
        }
        // 张伟说, 王小明和, 我叫黄磊。: one or two given-name characters, then what follows a person.
        // 这个钟敏说坏了: after a measure word it is the thing counted.
        guard !onlyAfterXing.contains(word), !(before.map(measureWords.contains) ?? false) else { return .none }
        let strongOnly = endsBefore(takesObject, at: i)
        for length in [2, 1] {
            let given = text(j..<(j + length))
            guard given.count == length,
                  given.enumerated().allSatisfy({ $0 == 0 ? givenNameChars.contains($1) || ($1 == "小" && length == 2) : secondGivenChars.contains($1) }) else { continue }
            let k = j + length
            if let next = char(k), strongFollowers.contains(next) { return .given(j..<k) }
            if strongOnly { continue }
            if length == 2, let next = char(k), followers.contains(next) { return .given(j..<k) }
            // A name that ends the clause, after 叫, 给, 见到了 …: 我叫黄磊。
            if isEnd(k), char(k) != "的", endsBefore(namingContext, at: i) { return .given(j..<k) }
        }
        return .none
    }
}
