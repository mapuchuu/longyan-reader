import Foundation
import Observation
#if os(Windows)
import ucrt   // localtime_s, for the reader's local day
#endif

/// One line of the trace: what kind of lookup it was, where its text came from, how big it
/// was and how long it took. Never what was read.
///
/// That holds by the type, not by care: every stored value is a whole number, a true/false,
/// or one of a closed list of names. There is no String here, so no selected text, sentence,
/// word, pinyin, meaning or translation can be put in a line. The one open value is the
/// app's identifier (`AppID`), which keeps only the ASCII letters, digits, dots, hyphens and
/// underscores of a bundle id or exe name. No clock time either: the day, and the lookup's
/// number within it.
///
/// `--trace-check` (TraceCheck.swift) walks an instance and fails if a String ever appears,
/// then reads back what real Chinese lookups wrote.
package struct TraceLine: Codable, Equatable {
    /// What asked for the lookup.
    package enum Trigger: String, Codable, CaseIterable { case eye, hotkey, service, partOf, unknown }
    /// How the text was read.
    package enum Source: String, Codable, CaseIterable { case accessibility, pointer, clipboard, service, none }
    /// How much text came with the selection: a passage around it, the selection being all the
    /// text there was, or the selection only (copied, or handed over by Services).
    package enum Context: String, Codable, CaseIterable { case block, whole, none }
    package enum Card: String, Codable, CaseIterable { case word, phrase, hint }
    /// Why a hint was shown in a card's place.
    package enum Refusal: String, Codable, CaseIterable {
        case loading, tooLong, noChinese, nothingToRead, other

        /// From the hint's wording, which is the app's own and never the reader's text.
        package init(message: String) {
            if message.hasPrefix("Dictionary still loading") || message.hasPrefix("The dictionary didn't load") { self = .loading }
            else if message.hasPrefix("That's a lot of text") { self = .tooLong }
            else if message.hasPrefix("No Chinese text") { self = .noChinese }
            else if message.hasPrefix("Highlight Chinese text") { self = .nothingToRead }
            else { self = .other }
        }
    }
    /// What settled a word card's meaning.
    package enum Pick: String, Codable, CaseIterable {
        case model          // the model's pick
        case translation    // the model refused; matched to a translation instead
        case rule           // a fixed line (的, 了)
        case one            // one meaning and nothing asked
        case reader         // the reader picked before the model answered
        case none
    }
    /// Why nothing picked.
    package enum NoPick: String, Codable, CaseIterable {
        case wordOnly           // no sentence came with the word
        case noModel
        case notInDictionary
        case noFit              // the model said none of the meanings fit
        case failed
        case unsettled          // no answer before the next lookup, or within a minute
    }
    /// Which kind of note a word card showed once its meaning settled: a sense's own note, or
    /// a usage note (usage-notes.json). Absent when it showed none. Never the note's text.
    package enum Note: String, Codable, CaseIterable { case sense, usage }
    package struct Day: Codable, Equatable, Comparable {
        package var year: Int, month: Int, day: Int

        package init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }
        /// The day `date` falls on where the reader is: the C library's local time, which follows
        /// the system's zone on both platforms. Not `Calendar.current`: Swift's Foundation on
        /// Windows can miss the system's zone and say UTC (at 01:39 on the 3rd in UTC+8 it gave
        /// the 2nd). Only the day is kept, never the time or the zone.
        package init(_ date: Date) {
            var t = time_t(date.timeIntervalSince1970.rounded(.down))
            var local = tm()
            #if os(Windows)
            let ok = localtime_s(&local, &t) == 0
            #else
            let ok = localtime_r(&t, &local) != nil
            #endif
            guard ok else { self.init(date, calendar: .current); return }
            self.init(year: Int(local.tm_year) + 1900, month: Int(local.tm_mon) + 1, day: Int(local.tm_mday))
        }
        package init(_ date: Date, calendar: Calendar) {
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            self.init(year: c.year ?? 0, month: c.month ?? 0, day: c.day ?? 0)
        }
        /// "2026-12-02".
        package init?(key: Substring) {
            let p = key.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3, key.utf8.count == 10 else { return nil }
            self.init(year: p[0], month: p[1], day: p[2])
        }
        package var key: [UInt8] {
            func digits(_ n: Int, _ width: Int) -> [UInt8] {
                var out = [UInt8](repeating: UInt8(ascii: "0"), count: width), n = max(0, n)
                for i in stride(from: width - 1, through: 0, by: -1) { out[i] = UInt8(ascii: "0") + UInt8(n % 10); n /= 10 }
                return out
            }
            return digits(year, 4) + [UInt8(ascii: "-")] + digits(month, 2) + [UInt8(ascii: "-")] + digits(day, 2)
        }
        package static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
        package init(from decoder: Decoder) throws {
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let d = Day(key: text[...]) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a day")) }
            self = d
        }
        package func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(String(decoding: key, as: UTF8.self))
        }
    }
    /// A bundle id (com.apple.Safari) or exe name (msedge.exe): at most 64 of its ASCII
    /// letters, digits, dots, hyphens and underscores. Anything else is dropped, so a name
    /// in Chinese, or text passed here by mistake, comes out empty.
    package struct AppID: Codable, Equatable {
        package private(set) var ascii: [UInt8]
        package static let none = AppID("")

        package init(_ raw: String) {
            ascii = Array(raw.utf8.filter {
                ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2E || $0 == 0x2D || $0 == 0x5F
            }.prefix(64))
        }
        package var isEmpty: Bool { ascii.isEmpty }
        package init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode(String.self)) }
        package func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(String(decoding: ascii, as: UTF8.self))
        }
    }
    /// The sources tried for the text, in order, each with why it passed or that it found it.
    /// Written as ["focused:noRange","selectedOnly:found"]: both halves are names from closed
    /// lists (`ReadOrigin.Source`, `ReadMiss`), 16 at most.
    package struct Tried: Codable, Equatable {
        package var steps: [ReadStep]
        package init(_ steps: [ReadStep]) { self.steps = Array(steps.prefix(16)) }
        package init(from decoder: Decoder) throws {
            let names = try decoder.singleValueContainer().decode([String].self)
            self.init(names.compactMap { name in
                let half = name.split(separator: ":", maxSplits: 1).map(String.init)
                guard half.count == 2, let source = ReadOrigin.Source(rawValue: half[0]) else { return nil }
                if half[1] == "found" { return ReadStep(source: source, miss: nil) }
                return ReadMiss(rawValue: half[1]).map { ReadStep(source: source, miss: $0) }
            })
        }
        package func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(steps.map { $0.source.rawValue + ":" + ($0.miss?.rawValue ?? "found") })
        }
    }
    /// Milliseconds: the eye appearing to its click, the trigger to the card opening, the
    /// card opening to its meaning (or all a phrase's rows), and a phrase's translation.
    package struct Timings: Codable, Equatable {
        package var eye: Int?
        package var open: Int?
        package var pick: Int?
        package var translation: Int?
    }

    /// The format's version.
    package var v = 1
    package var day: Day
    /// The lookup's number within the day.
    package var n: Int
    package var trigger: Trigger
    /// Empty when lookup history is off.
    package var app: AppID
    package var source: Source
    package var context: Context
    /// Characters selected, and characters of passage read with them.
    package var sel: Int
    package var ctx: Int
    /// How the text was looked for: the sources tried, how many passes over them (2 after a
    /// retry), and how long the reading took in milliseconds. On a hint with nothing read,
    /// `steps` says why each source passed.
    package var steps: Tried?
    package var tries: Int?
    package var readMs: Int?
    package var card: Card
    package var hint: Refusal?
    /// A word card: how many meanings the dictionary lists.
    package var senses: Int?
    package var pick: Pick?
    package var noPick: NoPick?
    package var note: Note?
    /// A phrase card: its rows, those not in the dictionary, those with more than one meaning,
    /// those that got a pick and those the model couldn't place.
    package var pieces: Int?
    package var unknown: Int?
    package var ambiguous: Int?
    package var picked: Int?
    package var missed: Int?
    package var translated: Bool?
    /// The card's work was finished before it was asked for.
    package var prepared: Bool?
    /// Requests made of the model from the eye appearing (or the trigger) to the card settling.
    package var calls: Int
    package var ms: Timings

    /// Every key a line may have, for the check.
    package static let keys: Set<String> = [
        "v", "day", "n", "trigger", "app", "source", "context", "sel", "ctx", "steps", "tries", "readMs", "card", "hint", "senses", "pick", "noPick", "note",
        "pieces", "unknown", "ambiguous", "picked", "missed", "translated", "prepared", "calls", "ms",
    ]
    package static let timingKeys: Set<String> = ["eye", "open", "pick", "translation"]
}

/// A local record for troubleshooting: one line per lookup (`TraceLine`, in lookups.jsonl) and
/// totals per day for things that happen without one (counts.json). Both stay on this
/// computer. Nothing here reads them back except `summary`, which `--trace-summary` prints:
/// no code sends them, attaches them to a report, or hands them to Anki.
///
/// It is off until the app gives it a folder (`start`), so command-line modes and tests
/// write nothing unless they name one. With lookup history off nothing is counted (the
/// platform's `paused` says so). Clearing history deletes both files.
///
/// Kept for 30 days and at most 5,000 lines, trimmed at launch and when the day changes.
@MainActor
package enum Trace {
    /// Totals per day. `eyeStayed` is an eye still there after `dwell`, or clicked sooner;
    /// `repickSame` and `repickDiffers` count a word shown again at the same place in the
    /// same passage with the same pick, or another.
    package enum Counter: String, CaseIterable, Sendable {
        case lookups, eyeShown, eyeShownUnreadable, eyeStayed, eyeClicked, eyeTimedOut, repickSame, repickDiffers
    }

    nonisolated package static let fileName = "lookups.jsonl"
    nonisolated package static let countsName = "counts.json"
    nonisolated package static let keepDays = 30
    nonisolated package static let keepLines = 5_000
    /// How long an eye must stay to count as stayed (the wait before a card's work may start).
    nonisolated package static let dwell: TimeInterval = 0.3
    /// LONGYAN_TRACE_DIR=folder writes there instead, for tests.
    package static let override = ProcessInfo.processInfo.environment["LONGYAN_TRACE_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    /// Where the two files go; nil while the trace is off.
    package private(set) static var directory: URL?
    /// The app being read, or nil when it isn't known. Set by the platform.
    package static var currentApp: @MainActor () -> TraceLine.AppID? = { nil }
    /// True while nothing should be counted: lookup history is off, or the lookups aren't the
    /// reader's own (the usage simulation).
    package static var paused: @MainActor () -> Bool = { false }
    package static var now: @MainActor () -> Date = { Date() }

    // MARK: Hooks

    /// Turns the trace on, writing to `folder` (LONGYAN_TRACE_DIR wins), and trims what's there.
    package static func start(in folder: URL?) {
        directory = override ?? folder
        guard let directory else { return }
        let day = TraceLine.Day(now())
        today = day
        // The day counts (one small file) are read first, without the days the trim drops,
        // and the trim of the lines (up to 5,000) goes on behind: launch doesn't wait for it.
        let cutoff = TraceFiles.cutoff(day)
        counts = io.sync { TraceFiles.readCounts(in: directory) }
            .filter { TraceLine.Day(key: $0.key[...]).map { $0 >= cutoff } ?? false }
        io.async {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            TraceFiles.trim(in: directory, today: day)
        }
    }

    /// A lookup was asked for. With no trigger named (the bridge, whose app has only the eye and
    /// the shortcut): the eye when it was just clicked, else the shortcut.
    package static func begin(_ named: TraceLine.Trigger? = nil) {
        let trigger = named ?? (lastClick.map { now().timeIntervalSince($0.clicked) < 10 } == true ? .eye : .hotkey)
        var o = Origin(trigger: trigger, at: now(), app: currentApp() ?? .none, callsMark: modelCalls)
        if trigger == .eye, let e = lastClick, now().timeIntervalSince(e.clicked) < 10 {
            o.eyeMs = ms(from: e.shown, to: e.clicked)
            o.callsMark = e.callsMark
        }
        lastClick = nil
        origin = o
        if trigger != .partOf { read = nil }
    }

    /// Its text was read: only the sizes are kept. `selection` is as the card will see it
    /// (`LookupPlan.cleaned`); with nothing selected it is the word under the pointer.
    package static func reading(_ selection: Selection) {
        if selection.isPointed { reading(pointerIn: selection.passage.count); tried(selection.origin); return }
        let source: TraceLine.Source = switch selection.origin.source {
        case .clipboard: .clipboard
        case .service: .service
        case .pointer: .pointer
        case .focused, .pointed, .window, .climb, .pdf, .selectedOnly, .cell: .accessibility
        }
        // The reader's own word for it when it had only the selection.
        let context: TraceLine.Context = !selection.isAlone ? .block : selection.origin.context == .none ? .none : .whole
        read = Read(source: source, context: context, sel: selection.range.count, ctx: selection.passage.count)
        tried(selection.origin)
    }

    /// Nothing could be read: the sources tried and why each passed, for the hint's line.
    package static func unread(_ steps: [ReadStep], tries: Int, readMs: Int) {
        read = Read(source: .none, context: .none, sel: 0, ctx: 0, steps: steps, tries: tries, readMs: readMs)
    }

    private static func tried(_ origin: ReadOrigin) {
        read?.steps = origin.steps; read?.tries = origin.tries; read?.readMs = origin.readMs
    }

    /// The word under the pointer, with `passage` characters around it.
    package static func reading(pointerIn passage: Int) {
        read = Read(source: .pointer, context: .block, sel: 0, ctx: passage)
    }

    /// A word card opened. Its line is written once the meaning settles.
    package static func opened(_ state: LookupState) {
        guard var line = open(.word) else { return }
        let asked = state.phase == .choosing
        let passage = state.context.passage, range = state.context.wordRange
        if line.sel == 0 { line.sel = range.count }
        if line.ctx == 0 { line.ctx = passage.count }
        // The card's own word, which a sloppy selection was widened to or the pointer was on.
        let alone = !passage.indices.contains { !range.contains($0) && (isCJK(passage[$0]) || passage[$0].isLetter) }
        // Read as the selection only: copied, from Services, or an app that gave no more.
        let selectionOnly = line.source == .clipboard || line.source == .service || (line.source == .accessibility && line.context == .none)
        line.context = !alone ? .block : selectionOnly ? TraceLine.Context.none : .whole
        line.senses = state.senses.count
        let key = placeKey(state.context.passage, state.context.wordRange)
        hold(line) { state.phase != .choosing } finish: { line in
            switch state.phase {
            case _ where state.senses.isEmpty: line.pick = TraceLine.Pick.none; line.noPick = .notInDictionary
            case _ where state.grammar != nil && !state.userPicked: line.pick = .rule
            case .choosing: line.pick = TraceLine.Pick.none; line.noPick = .unsettled
            case .chosen where state.senses.count == 1: line.pick = .one   // nothing to choose; no model ran
            case .chosen:
                line.pick = state.suggested == nil ? .reader : state.suggested?.viaTranslation == true ? .translation : .model
            case .failed: line.pick = TraceLine.Pick.none; line.noPick = .failed
            case .dictionaryOnly:
                if asked { line.pick = TraceLine.Pick.none; line.noPick = .noFit }
                else if state.senses.count == 1 { line.pick = .one }
                else { line.pick = TraceLine.Pick.none; line.noPick = line.context == .block ? .noModel : .wordOnly }
            }
            if let n = state.shownNote { line.note = n.tag == StoredNote.usageTag ? .usage : .sense }
            if let n = state.suggested?.senseNumber, n > 0 { notePick(key, n) }
        }
    }

    /// A phrase card opened. Its line is written once its rows are in.
    package static func opened(_ state: PhraseState, _ prep: PhrasePrep?) {
        guard var line = open(.phrase) else { return }
        line.prepared = prep?.done ?? false
        line.pieces = state.tokens.count
        line.unknown = state.tokens.filter { (state.senses[$0.id] ?? []).isEmpty }.count
        line.ambiguous = state.tokens.filter { (state.senses[$0.id]?.count ?? 0) > 1 && state.grammarEntry($0) == nil }.count
        let passage = state.selection.passage
        hold(line) { !state.resolving } finish: { line in
            line.picked = state.suggested.count
            line.missed = state.failures.count
            line.translated = state.translation != nil
            if let ms = prep?.translationMs, ms > 0 { line.ms.translation = ms }
            for t in state.tokens { if let n = state.suggested[t.id]?.senseNumber, n > 0 { notePick(placeKey(passage, t.range), n) } }
        }
    }

    /// A hint was shown in a card's place. `message` is the app's wording; only which of the
    /// known hints it is gets kept.
    package static func hint(_ message: String) {
        guard var line = open(.hint) else { return }
        line.hint = TraceLine.Refusal(message: message)
        line.calls = modelCalls - (lastMark ?? modelCalls)
        write(line)
    }

    /// The eye appeared by a selection; `readable` false when the app wouldn't say what it is.
    package static func eyeShown(readable: Bool) {
        eyeHidden()
        guard isOn else { return }
        eye = Eye(shown: now(), callsMark: modelCalls)
        count(.eyeShown)
        if !readable { count(.eyeShownUnreadable) }
    }

    package static func eyeClicked() {
        guard let e = eye else { return }
        eye = nil
        lastClick = (e.shown, now(), e.callsMark)
        guard isOn else { return }
        count(.eyeStayed)
        count(.eyeClicked)
    }

    /// The eye went without a click (also called when none is up, which counts nothing).
    package static func eyeHidden() {
        guard let e = eye else { return }
        eye = nil
        guard isOn else { return }
        let stayed = now().timeIntervalSince(e.shown)
        if stayed >= dwell { count(.eyeStayed) }
        if stayed >= 5.9 { count(.eyeTimedOut) }   // it leaves by itself after 6 s
    }

    /// The bridge's `ly_count`: an eye event by name. Unknown names count nothing.
    package static func event(_ name: String) {
        switch name {
        case "eyeShown": eyeShown(readable: true)
        case "eyeShownUnreadable": eyeShown(readable: false)
        case "eyeClicked": eyeClicked()
        case "eyeHidden": eyeHidden()
        default: break
        }
    }

    /// The model was asked something. Called from the model's own thread.
    nonisolated package static func modelCall() { callLock.withLock { _modelCalls += 1 } }

    /// Whether there is anything Clear History would delete here: a count in memory or
    /// either file. (So the menu item works with no history file: eye counts build up
    /// from selections alone.)
    package static var hasAny: Bool {
        if pending != nil || !counts.isEmpty { return true }
        guard let directory else { return false }
        return [fileName, countsName].contains { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    /// Deletes both files, with Clear History.
    package static func clear() {
        pending = nil
        counts = [:]
        places = [:]; placeOrder = []
        guard let directory else { return }
        io.async {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(countsName))
        }
    }

    /// Writes a line still waiting for its answer, and waits for the files: for tests.
    package static func flush() {
        settle()
        io.sync {}
    }

    /// Off again, with nothing remembered: for tests.
    package static func reset() {
        flush()
        directory = nil
        origin = nil; read = nil; eye = nil; lastClick = nil; lastMark = nil; pending = nil
        counts = [:]; places = [:]; placeOrder = []
        currentApp = { nil }; paused = { false }; now = { Date() }
    }

    // MARK: State

    private struct Origin {
        var trigger: TraceLine.Trigger
        var at: Date
        var app: TraceLine.AppID
        var callsMark: Int
        var eyeMs: Int?
    }
    private struct Read {
        var source: TraceLine.Source, context: TraceLine.Context, sel: Int, ctx: Int
        var steps: [ReadStep]?, tries: Int?, readMs: Int?
    }
    private struct Eye { var shown: Date, callsMark: Int }
    private struct Pending {
        var id: Int
        var line: TraceLine
        var opened: Date
        var mark: Int
        var finish: @MainActor (inout TraceLine) -> Void
    }

    private static var origin: Origin?
    private static var read: Read?
    private static var eye: Eye?
    private static var lastClick: (shown: Date, clicked: Date, callsMark: Int)?
    private static var lastMark: Int?
    private static var pending: Pending?
    private static var lastID = 0
    private static var today = TraceLine.Day(year: 0, month: 0, day: 0)
    private static var counts: [String: [String: Int]] = [:]
    /// The pick last shown for a word at a place in a passage, by a hash of the two that
    /// changes with every launch. In memory only, 512 at most, never written anywhere.
    private static var places: [Int: Int] = [:]
    private static var placeOrder: [Int] = []
    private static let io = DispatchQueue(label: "longyan.trace")
    nonisolated private static let callLock = NSLock()
    nonisolated(unsafe) private static var _modelCalls = 0
    private static var modelCalls: Int { callLock.withLock { _modelCalls } }

    private static var isOn: Bool { directory != nil && !paused() }

    private static func ms(from a: Date, to b: Date) -> Int { max(0, Int((b.timeIntervalSince(a) * 1000).rounded())) }

    /// The start of a line from what the trigger and the reader left, or nil when the trace is off.
    private static func open(_ card: TraceLine.Card) -> TraceLine? {
        settle()
        // A trigger that led nowhere (no permission yet) isn't this card's.
        let fresh = origin.flatMap { now().timeIntervalSince($0.at) < 30 ? $0 : nil }
        let o = fresh ?? Origin(trigger: .unknown, at: now(), app: currentApp() ?? .none, callsMark: modelCalls)
        let r = read
        origin = nil
        lastMark = o.callsMark
        guard isOn else { return nil }
        return TraceLine(day: today, n: 0, trigger: o.trigger, app: o.app, source: r?.source ?? TraceLine.Source.none,
                         context: r?.context ?? TraceLine.Context.none, sel: r?.sel ?? 0, ctx: r?.ctx ?? 0,
                         steps: r?.steps.map(TraceLine.Tried.init), tries: r?.tries, readMs: r?.readMs, card: card, calls: 0,
                         ms: .init(eye: o.eyeMs, open: ms(from: o.at, to: now())))
    }

    /// Keeps `line` until `settled` is true (it is asked again whenever what it read changes),
    /// the next lookup starts, or a minute passes.
    private static func hold(_ line: TraceLine, until settled: @escaping @MainActor () -> Bool,
                             finish: @escaping @MainActor (inout TraceLine) -> Void) {
        lastID += 1
        let id = lastID
        pending = Pending(id: id, line: line, opened: now(), mark: lastMark ?? modelCalls, finish: finish)
        watch(id, settled)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            if pending?.id == id { settle() }
        }
    }

    private static func watch(_ id: Int, _ settled: @escaping @MainActor () -> Bool) {
        guard pending?.id == id else { return }
        let done = withObservationTracking { settled() } onChange: {
            // Called before the change lands: read it on the next turn.
            Task { @MainActor in watch(id, settled) }
        }
        if done { settle() }
    }

    private static func settle() {
        guard let p = pending else { return }
        pending = nil
        var line = p.line
        p.finish(&line)
        if line.noPick != .unsettled { line.ms.pick = ms(from: p.opened, to: now()) }
        line.calls = modelCalls - p.mark
        write(line)
    }

    private static func write(_ line: TraceLine) {
        guard let directory, !paused() else { return }
        rollDay()
        var line = line
        line.day = today
        line.n = bump(.lookups)
        guard let data = try? encoder.encode(line) else { return }
        saveCounts()
        io.async { TraceFiles.append(data, in: directory) }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    private static func count(_ counter: Counter) {
        guard isOn else { return }
        rollDay()
        _ = bump(counter)
        saveCounts()
    }

    private static func bump(_ counter: Counter) -> Int {
        let day = String(decoding: today.key, as: UTF8.self)
        let n = (counts[day]?[counter.rawValue] ?? 0) + 1
        counts[day, default: [:]][counter.rawValue] = n
        return n
    }

    private static func saveCounts() {
        guard let directory else { return }
        let snapshot = counts
        io.async { TraceFiles.writeCounts(snapshot, in: directory) }
    }

    private static func rollDay() {
        let d = TraceLine.Day(now())
        guard d != today else { return }
        today = d
        let cutoff = TraceFiles.cutoff(today)
        counts = counts.filter { TraceLine.Day(key: $0.key[...]).map { $0 >= cutoff } ?? false }
        if let directory { io.async { TraceFiles.trim(in: directory, today: d) } }
    }

    private static func placeKey(_ passage: [Character], _ range: Range<Int>) -> Int {
        var h = Hasher()
        h.combine(passage); h.combine(range.lowerBound); h.combine(range.upperBound)
        return h.finalize()
    }

    private static func notePick(_ key: Int, _ sense: Int) {
        if let before = places[key] {
            count(before == sense ? .repickSame : .repickDiffers)
        } else {
            placeOrder.append(key)
            if placeOrder.count > 512 { places[placeOrder.removeFirst()] = nil }
        }
        places[key] = sense
    }
}

/// The trace's two files. Called on the trace's own queue.
package enum TraceFiles {
    static func cutoff(_ today: TraceLine.Day) -> TraceLine.Day {
        // Counting days back is the same in every zone: done in UTC, so no zone moves it.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var c = DateComponents()
        c.year = today.year; c.month = today.month; c.day = today.day - (Trace.keepDays - 1)
        return utc.date(from: c).map { TraceLine.Day($0, calendar: utc) } ?? today
    }

    private static func ownerOnly(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func append(_ line: Data, in directory: URL) {
        let url = directory.appendingPathComponent(Trace.fileName)
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        guard fm.fileExists(atPath: url.path) else {
            fm.createFile(atPath: url.path, contents: line + Data("\n".utf8), attributes: [.posixPermissions: 0o600])
            return
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        do {
            try h.seekToEnd()
            try h.write(contentsOf: line + Data("\n".utf8))
        } catch {}
    }

    package static func readCounts(in directory: URL) -> [String: [String: Int]] {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(Trace.countsName)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let days = json["days"] as? [String: [String: Int]] else { return [:] }
        return days
    }

    static func writeCounts(_ days: [String: [String: Int]], in directory: URL) {
        let url = directory.appendingPathComponent(Trace.countsName)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(withJSONObject: ["v": 1, "days": days], options: [.sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
        ownerOnly(url)
    }

    /// Nothing older than 30 days, and the newest 5,000 lines.
    static func trim(in directory: URL, today: TraceLine.Day) {
        let first = cutoff(today)
        let url = directory.appendingPathComponent(Trace.fileName)
        if let data = try? Data(contentsOf: url) {
            let lines = data.split(separator: UInt8(ascii: "\n"))
            var kept = lines.filter { line in
                guard let json = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let day = (json["day"] as? String).flatMap({ TraceLine.Day(key: $0[...]) }) else { return false }
                return day >= first
            }
            if kept.count > Trace.keepLines { kept.removeFirst(kept.count - Trace.keepLines) }
            if kept.count < lines.count {
                var out = Data()
                for l in kept { out.append(contentsOf: l); out.append(UInt8(ascii: "\n")) }
                try? out.write(to: url, options: .atomic)
            }
            ownerOnly(url)
        }
        let days = readCounts(in: directory)
        let keptDays = days.filter { TraceLine.Day(key: $0.key[...]).map { $0 >= first } ?? false }
        if keptDays.count < days.count { writeCounts(keptDays, in: directory) }
    }
}
