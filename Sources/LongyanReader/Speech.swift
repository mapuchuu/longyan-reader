import AVFoundation
import Foundation
import LongyanCore

/// Reads Chinese aloud with the best Mandarin voice installed (Tingting ships with macOS;
/// an Enhanced or Premium voice downloaded in System Settings is preferred). Nothing to
/// bundle, nothing sent anywhere. Only ever on a click, and it stops when the card goes.
@MainActor
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()

    /// The text being read, while it's being read.
    @Published private(set) var speaking: String?
    /// 0 for the usage simulation, which presses Listen without making a sound.
    var volume: Float = 1
    private let synth = AVSpeechSynthesizer()

    /// Picked on first use, so a voice downloaded meanwhile is found next launch.
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let mandarin = voices.filter { $0.language == "zh-CN" }
        let pool = mandarin.isEmpty ? voices.filter { $0.language.hasPrefix("zh") && $0.language != "zh-HK" } : mandarin
        // Among equal quality, the system's own (Tingting) over the novelty voices.
        return pool.max { a, b in
            a.quality.rawValue != b.quality.rawValue ? a.quality.rawValue < b.quality.rawValue
                                                     : (a.name != "Tingting" && b.name == "Tingting")
        }
    }()

    var available: Bool { voice != nil }

    /// Whether the voice reads numbered pinyin ("gei3") as that syllable, as Apple's Mandarin
    /// voices do (Tingting, Meijia, the Eloquence voices: the same audio as 给). Nil until checked.
    private var readsPinyin: Bool?
    /// Counts presses, so a check that finishes after a later press says nothing.
    private var press = 0
    /// The last phrase worked out by `corrected`, so a second press doesn't wait again.
    private var lastCorrected: (pieces: [SpeechPiece], said: String)?
    /// The utterance being read, to know which one finished.
    private var current: ObjectIdentifier?

    override init() {
        super.init()
        synth.delegate = self
    }

    /// The Listen tooltip: the pinyin one when the pinyin will be said.
    func help(for plan: SpeechPlan) -> String {
        plan.pinyin != nil && readsPinyin != false ? plan.pinyinHelp ?? plan.help : plan.help
    }

    /// Reads `text`, or stops if it's the text already being read. With `pinyin` (numbered
    /// syllables) the voice says that instead; with `pieces`, see `corrected`, if it passes the check.
    func toggle(_ text: String, pinyin: String? = nil, pieces: [SpeechPiece] = []) {
        if speaking == text { stop(); return }
        stop()
        guard let voice else { return }
        speaking = text
        press += 1
        let mine = press
        Task {
            // Only a real verdict is kept: after a timeout this press reads in context and the next one checks again.
            if pinyin != nil || !pieces.isEmpty, readsPinyin == nil { readsPinyin = await Self.readsPinyin(voice) }
            var said = readsPinyin == true ? pinyin ?? text : text
            if readsPinyin == true, pinyin == nil, !pieces.isEmpty {
                if let last = lastCorrected, last.pieces == pieces { said = last.said }
                else if let made = await Self.corrected(pieces, voice) { said = made; lastCorrected = (pieces, made) }
            }
            guard speaking == text, press == mine else { return }   // stopped, or pressed again, while checking
            let utterance = AVSpeechUtterance(string: said)
            utterance.voice = voice
            utterance.volume = volume
            // A touch slower than conversation: these are words someone is learning.
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
            current = ObjectIdentifier(utterance)
            synth.speak(utterance)
        }
    }

    func stop() {
        guard speaking != nil || synth.isSpeaking else { return }
        synth.stopSpeaking(at: .immediate)
        speaking = nil
        current = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in if self.current == id { self.speaking = nil; self.current = nil } }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in if self.current == id { self.speaking = nil; self.current = nil } }
    }

    /// Renders "gei3" and 给, "lv4" and 绿 to memory (never played, a few milliseconds) and
    /// compares their lengths: a voice that reads pinyin says the same syllable for both; one
    /// that spells the letters out takes two or three times as long. Nil if a rendering takes
    /// more than a second: no verdict.
    private static func readsPinyin(_ voice: AVSpeechSynthesisVoice) async -> Bool? {
        let checker = AVSpeechSynthesizer()
        for (pinyin, hanzi) in [("gei3", "给"), ("lv4", "绿")] {
            let a = await samples(pinyin, voice, checker), b = await samples(hanzi, voice, checker)
            guard a >= 0, b >= 0 else { return nil }
            guard b > 0, abs(a - b) <= b / 50 else { return false }
        }
        return true
    }

    /// A phrase as the voice should be given it: each piece's pinyin in place of its characters
    /// where the voice reads the characters another way here, found by rendering the phrase to
    /// memory with and without it (never played; about 10 ms a rendering, 60 for a long
    /// sentence) and comparing lengths: the same reading gives the same length to the sample.
    /// Words not reached in 0.4 s stay as written. Nil (say the text as written, and try
    /// again next time) for a phrase over 80 characters or when a rendering gives no answer.
    private static func corrected(_ pieces: [SpeechPiece], _ voice: AVSpeechSynthesisVoice) async -> String? {
        let plain = pieces.map(\.text).joined()
        guard plain.count <= 80 else { return nil }
        let checker = AVSpeechSynthesizer()
        let base = await samples(plain, voice, checker)
        guard base > 0 else { return nil }
        var use: Set<Int> = []
        let started = Date()
        func text(_ chosen: Set<Int>) -> String {
            pieces.enumerated().map { i, p in chosen.contains(i) ? " \(p.pinyin ?? p.text) " : p.text }.joined().trimmingCharacters(in: .whitespaces)
        }
        for (i, p) in pieces.enumerated() where p.pinyin != nil {
            guard Date().timeIntervalSince(started) < 0.4 else { break }
            let n = await samples(text([i]), voice, checker)
            guard n > 0 else { return nil }
            if n != base { use.insert(i) }
        }
        return use.isEmpty ? plain : text(use)
    }

    private static func samples(_ text: String, _ voice: AVSpeechSynthesisVoice, _ synth: AVSpeechSynthesizer) async -> Int {
        final class Count: @unchecked Sendable {
            let lock = NSLock(); var n = 0; var resumed = false
            var continuation: CheckedContinuation<Int, Never>?
            func finish(_ value: Int) {
                lock.lock(); defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true; continuation?.resume(returning: value)
            }
        }
        let count = Count()
        return await withCheckedContinuation { continuation in
            count.continuation = continuation
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice
            synth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 { count.lock.lock(); let n = count.n; count.lock.unlock(); count.finish(n) }
                else { count.lock.lock(); count.n += Int(pcm.frameLength); count.lock.unlock() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { count.finish(-1) }
        }
    }
}
