import Foundation

/// What kind of machine this is, decided once from what the machine reports. The rules that
/// depend on the machine are `ModelPolicy`'s; nothing else asks which platform it is.
/// LONGYAN_PROFILE=gpuRoomy|gpuTight|cpu|other overrides the kind (for tests).
package struct MachineProfile: Equatable, Sendable {
    package enum Kind: String, Sendable, CaseIterable { case gpuRoomy, gpuTight, cpu, other }
    /// What runs the model. `external`: not this app (Ollama, or Apple's model only).
    package enum Accelerator: String, Sendable { case gpu, none, external }
    package let kind: Kind
    /// Installed memory, to the nearest GB (a "16 GB" PC reports a little under 16).
    package let memoryGB: Int
    /// The threads of the fast cores: what the model's work may be spread over.
    package let fastThreads: Int

    /// A GPU and 16 GB or more is roomy; a GPU and less is tight; no GPU is `cpu`; a model
    /// run elsewhere, or a machine that can't be read, is `other`. Pure, so the check can
    /// ask it about made-up machines.
    package static func decide(memoryBytes: UInt64, accelerator: Accelerator, fastThreads: Int) -> MachineProfile {
        let gb = Int(((memoryBytes >> 29) + 1) >> 1)
        let kind: Kind
        if gb == 0 || fastThreads < 1 { kind = .other } else {
            switch accelerator {
            case .external: kind = .other
            case .none: kind = .cpu
            case .gpu: kind = gb >= 16 ? .gpuRoomy : .gpuTight
            }
        }
        return MachineProfile(kind: kind, memoryGB: gb, fastThreads: max(1, fastThreads))
    }

    /// This machine, as it reports itself.
    package static let detected: MachineProfile = {
        let info = ProcessInfo.processInfo
        #if os(Windows)
        // A PC counts as having no accelerator for now, whatever the GPU self-test chose: with
        // a GPU it runs on the same numbers as without one today, and those are `cpu`'s row.
        let accelerator = Accelerator.none
        // (If Windows won't say which cores are fast: one fewer than all, so the thread count
        // comes out as it did before.)
        let threads = EmbeddedModel.fastThreads() ?? info.activeProcessorCount - 1
        #else
        // Every Mac the app runs on is Apple silicon, with the model on Metal.
        let accelerator = Accelerator.gpu
        let threads = info.activeProcessorCount
        #endif
        return decide(memoryBytes: info.physicalMemory, accelerator: accelerator, fastThreads: threads)
    }()

    /// LONGYAN_PROFILE as given, and the kind it names (nil when unset or not a kind's name).
    package static let overrideText = ProcessInfo.processInfo.environment["LONGYAN_PROFILE"]
    package static let kindOverride = overrideText.flatMap(Kind.init(rawValue:))

    /// The profile in use: this machine's, or the same machine as the kind LONGYAN_PROFILE names.
    package static let current: MachineProfile = kindOverride.map {
        MachineProfile(kind: $0, memoryGB: detected.memoryGB, fastThreads: detected.fastThreads)
    } ?? detected

    /// One line for `--status` and `--bench`.
    package static var statusLine: String {
        let machine = "\(detected.memoryGB) GB, \(detected.fastThreads) fast threads"
        if let kind = kindOverride { return "\(kind.rawValue) (LONGYAN_PROFILE; detected \(detected.kind.rawValue): \(machine))" }
        var line = "\(detected.kind.rawValue) (detected: \(machine))"
        if let text = overrideText { line += "; LONGYAN_PROFILE=\(text) is not one of \(Kind.allCases.map(\.rawValue).joined(separator: ", "))" }
        return line
    }
}

/// Every number and rule that depends on the machine, in one table: both apps ask here.
/// A pure function of the profile: no state, no model. `longyan-core-check` prints it for
/// each kind, so a change to any line shows in scripts/core-check-expected.txt.
package struct ModelPolicy: Equatable, Sendable {
    /// How sure we are that the reader wants a card.
    package enum Intent: Int, Comparable, Sendable {
        case shown, dwelt, hovered, asked
        package static func < (a: Intent, b: Intent) -> Bool { a.rawValue < b.rawValue }
    }
    package enum PressureLevel: Sendable { case warning, critical }
    /// What goes when memory is short: the saved states; those and, when nothing has used the
    /// model for this many seconds, the model too; or the model at once.
    package enum Relief: Equatable, Sendable {
        case dropStates, unloadIfIdle(TimeInterval), unloadNow
        var text: String {
            switch self {
            case .dropStates: "dropStates"
            case .unloadIfIdle(let idle): "unloadIfIdle \(idle == idle.rounded() ? String(Int(idle)) : String(idle))"
            case .unloadNow: "unloadNow"
            }
        }
    }

    /// The weakest intent that may load the model: the eye being shown, everywhere.
    package private(set) var loadAt: Intent
    /// The weakest intent that may start a card's work: the eye being shown, or its having
    /// stayed for `dwell` (the pointer reaching it starts the work at once).
    package private(set) var prepareAt: Intent
    /// How long the eye must stay to count as `dwelt`, in seconds.
    package private(set) var dwell: TimeInterval
    /// How long after the eye goes without a click the work started for it is stopped, in
    /// seconds: long enough for the shortcut, pressed while the eye is up, to take that work.
    package private(set) var abandonAfter: TimeInterval
    /// How long a word card waits for a pick it expects before it shows without one.
    package private(set) var wordHold: TimeInterval
    /// How long a card waits with nothing new from the reading model before it stops waiting
    /// and says so, in seconds: a stuck model must not leave a card reading for ever. Well over
    /// the slowest honest read (a long sentence's picks on a PC took 39 s).
    package private(set) var cardTimeout: TimeInterval
    /// The longest selection (characters) that gets a card; longer ones get a hint.
    package private(set) var selectionLimit: Int
    /// The rows a phrase card shows, and so the rows whose words it asks the model about.
    package private(set) var rowLimit: Int
    /// How many words a phrase card's first pick request asks about; 8, a full request,
    /// everywhere today. A request's time is mostly reading its senses, so with fewer the
    /// first rows come sooner: with 3, a 15-word phrase's first rows wait for about 330 new
    /// tokens where they waited for about 680. But which words are asked together moves
    /// picks: with 3, 29 of 251 rows changed on those phrases (5 of 95 on 5-word ones), the
    /// graded sets scoring the same. So it is off until someone has graded the difference.
    package private(set) var firstPick: Int

    /// llama's n_threads and n_threads_batch.
    package private(set) var threads: Int32
    package private(set) var threadsBatch: Int32
    /// Whether the model's threads run below normal priority, so the reader's other programs
    /// come first while a card is made (EmbeddedModel.attachThreads). On a PC, other work ran at
    /// 2.4 times its time during a card at normal priority, 1.2 times below it, and the card
    /// lost nothing when the PC was otherwise free (report 16). No Mac: macOS has no lower
    /// priority for them, and the GPU does the work there.
    package private(set) var lowPriority: Bool
    /// Whether each kind of request's instructions are kept as a start of their own: read in
    /// ahead of the first card when the model has nothing else to do, else kept by the first
    /// request of their kind as it reads them.
    package private(set) var primesPrefixes: Bool
    /// The shortest fixed start (tokens) worth keeping a state for.
    package private(set) var prefixMin: Int
    /// Saved states kept: of fixed prompt starts (`PrefixStore`), and of whole prompts (0: none
    /// is saved).
    package private(set) var keptPrefixes: Int
    package private(set) var keptPrompts: Int

    /// The model is let go this long after a reader last asked it for something (or after its
    /// load, when nobody has), in seconds (.infinity: never). Work started on a guess before a
    /// click doesn't keep it.
    package private(set) var idleUnload: TimeInterval
    /// After memory pressure took the model, in seconds: for this long only a card the reader
    /// asks for loads it again (not an eye, not work before a click); and once it is loaded
    /// again, for this long a warning leaves it be, so a Mac that warns all day doesn't load
    /// the model for every lookup. A critical notice always takes it.
    package private(set) var pressureHoldOff: TimeInterval
    private var onWarning: Relief
    private var onCritical: Relief
    /// What to give up when the system says memory is short.
    package func relief(_ level: PressureLevel) -> Relief { level == .critical ? onCritical : onWarning }

    /// The table. Each line's values are for gpuRoomy, gpuTight, cpu, other, in that order.
    /// Where nothing says otherwise these are the values each platform had before there was a
    /// table: the Mac's in the two GPU columns and in `other` (Ollama is the Mac's), the
    /// Windows app's in `cpu`.
    package init(_ profile: MachineProfile) {
        func by<T>(_ gpuRoomy: T, _ gpuTight: T, _ cpu: T, _ other: T) -> T {
            switch profile.kind { case .gpuRoomy: gpuRoomy; case .gpuTight: gpuTight; case .cpu: cpu; case .other: other }
        }
        func atMost(_ limit: Int, _ n: Int) -> Int32 { Int32(max(1, min(limit, n))) }
        let n = profile.fastThreads
        //                  gpuRoomy            gpuTight            cpu                 other
        loadAt         = by(.shown,             .shown,             .shown,             .shown)
        // On a CPU a card's work holds most of the PC for 4 to 60 s, and most selections are
        // made to copy: it starts when the pointer reaches the eye, or at a click or the
        // shortcut. The load still starts with the eye, so the first card doesn't wait for it.
        prepareAt      = by(.shown,             .shown,             .hovered,           .shown)
        dwell          = by(0,                  0,                  0,                  0)
        abandonAfter   = by(0.5,                0.5,                0,                  0.5)
        wordHold       = by(0.4,                0.4,                0.4,                0.4)
        cardTimeout    = by(20,                 20,                 120,                60)
        selectionLimit = by(400,                400,                400,                400)
        rowLimit       = by(24,                 24,                 24,                 24)
        // (On a PC a request of 5 to 8 words took 24 to 39 s before its first row showed: the
        // cpu column is where a smaller first request would go.)
        firstPick      = by(8,                  8,                  8,                  8)
        // Two left for the rest of the Mac; on a CPU every thread counts, so one left for the
        // app, except with 4 or fewer: there 2, so a card holds half the PC, not three quarters.
        // On CI's 2 cores and 4 threads, 2 threads read a prompt 6% slower than 3 (report 21);
        // on 4 whole cores 22% slower (report 16's VM).
        let cpuThreads = n <= 4 ? min(2, n - 1) : n - 1
        threads        = by(atMost(8, n - 2),   atMost(8, n - 2),   atMost(8, cpuThreads), atMost(8, n - 2))
        threadsBatch   = by(atMost(8, n - 2),   atMost(8, n - 2),   atMost(16, cpuThreads), atMost(8, n - 2))
        lowPriority    = by(false,              false,              true,               false)
        // Every machine that runs the model keeps each kind of request's instructions (about
        // 50 tokens): a fifth of a word card's prompt isn't read again. Read apart from the
        // rest, the last digits of the numbers can differ and a near tie can go the other way.
        primesPrefixes = by(true,               true,               true,               false)
        prefixMin      = by(16,                 16,                 16,                 64)
        // Where the instructions are primed there are three starts to keep: a pick's
        // instructions, a translation's, and a translation's with its worked examples.
        keptPrefixes   = by(3,                  3,                  3,                  2)
        // Whole prompts on a PC: none. A state is 58 MB or more and costs time to copy out on
        // every request, and none was ever read back there (0 of about 60 requests, 230 to
        // 244 MB held). None on a tight Mac either: with three starts kept, two more states
        // would make 296 MB where there were 187; without them it is 166.
        keptPrompts    = by(2,                  0,                  0,                  2)
        // Loaded, the model pins 2.5 GB on a Mac that macOS can't take back: two minutes on a
        // tight one. On a PC the weights are file cache the system can drop, and a reload
        // costs a full-price first card (12 to 20 s): fifteen minutes where there is room.
        idleUnload     = by(300,                120,                profile.memoryGB >= 16 ? 900 : 300, 300)
        // A warning used to free the saved states only. Nothing sends one on a PC yet.
        onWarning      = by(.unloadIfIdle(20),  .unloadIfIdle(20),  .dropStates,        .unloadIfIdle(20))
        onCritical     = by(.unloadNow,         .unloadNow,         .unloadNow,         .unloadNow)
        pressureHoldOff = by(60,                60,                 60,                 60)
    }

    /// The policy in use: this machine's profile, with the test switches applied.
    package static let current = ModelPolicy(MachineProfile.current).overridden(by: ProcessInfo.processInfo.environment)

    /// The switches that change one line for a test run:
    /// LONGYAN_PRIME=1 or 0 (priming on or off, and the shortest kept start that goes with it),
    /// LONGYAN_PREFIX_MIN, LONGYAN_KEPT_PROMPTS (whole-prompt states kept; 0: none saved),
    /// LONGYAN_THREADS (both counts), LONGYAN_THREADS_BATCH, LONGYAN_LOW_PRIORITY=1 or 0,
    /// LONGYAN_IDLE_UNLOAD=seconds (0: never), LONGYAN_CARD_TIMEOUT=seconds,
    /// LONGYAN_PRESSURE_IDLE=seconds (how long unused before a warning takes the model, where
    /// one can), LONGYAN_PRESSURE_HOLDOFF=seconds,
    /// LONGYAN_FIRST_PICK=words (a phrase card's first pick request).
    package func overridden(by env: [String: String]) -> ModelPolicy {
        var p = self
        if env["LONGYAN_PRIME"] == "1" { p.primesPrefixes = true; p.prefixMin = 16 }
        if env["LONGYAN_PRIME"] == "0" { p.primesPrefixes = false; p.prefixMin = 64 }
        if let v = env["LONGYAN_PREFIX_MIN"].flatMap(Int.init) { p.prefixMin = v }
        if let v = env["LONGYAN_KEPT_PROMPTS"].flatMap(Int.init) { p.keptPrompts = max(0, v) }
        if let t = env["LONGYAN_THREADS"].flatMap(Int32.init) { p.threads = t; p.threadsBatch = t }
        if let t = env["LONGYAN_THREADS_BATCH"].flatMap(Int32.init) { p.threadsBatch = t }
        if let v = env["LONGYAN_LOW_PRIORITY"] { p.lowPriority = v == "1" }
        if let v = env["LONGYAN_IDLE_UNLOAD"].flatMap(Double.init) { p.idleUnload = v > 0 ? v : .infinity }
        if let v = env["LONGYAN_CARD_TIMEOUT"].flatMap(Double.init), v > 0 { p.cardTimeout = v }
        if let v = env["LONGYAN_PRESSURE_IDLE"].flatMap(Double.init), v >= 0, case .unloadIfIdle = p.onWarning { p.onWarning = .unloadIfIdle(v) }
        if let v = env["LONGYAN_PRESSURE_HOLDOFF"].flatMap(Double.init), v >= 0 { p.pressureHoldOff = v }
        if let v = env["LONGYAN_FIRST_PICK"].flatMap(Int.init), v > 0 { p.firstPick = v }
        return p
    }

    /// The lines that are numbers, by name: what `number(_:)` answers and the table prints.
    private var numbers: [(name: String, value: Double)] {
        [("dwell", dwell), ("abandonAfter", abandonAfter), ("wordHold", wordHold), ("cardTimeout", cardTimeout), ("selectionLimit", Double(selectionLimit)), ("rowLimit", Double(rowLimit)), ("firstPick", Double(firstPick)),
         ("threads", Double(threads)), ("threadsBatch", Double(threadsBatch)), ("prefixMin", Double(prefixMin)),
         ("keptPrefixes", Double(keptPrefixes)), ("keptPrompts", Double(keptPrompts)), ("idleUnload", idleUnload),
         ("pressureHoldOff", pressureHoldOff)]
    }

    /// One line of the table by name, for an app that isn't Swift (the bridge's `ly_policy`).
    package func number(_ name: String) -> Double? { numbers.first { $0.name == name }?.value }

    /// The whole table, a line each, for `--status` and the check.
    package var lines: [(name: String, value: String)] {
        func text(_ v: Double) -> String { v.isInfinite ? "never" : v == v.rounded() ? String(Int(v)) : String(v) }
        var out: [(name: String, value: String)] = [("loadAt", "\(loadAt)"), ("prepareAt", "\(prepareAt)")]
        for n in numbers {
            if n.name == "prefixMin" { out.append(("primesPrefixes", primesPrefixes ? "yes" : "no")) }
            out.append((n.name, text(n.value)))
            if n.name == "threadsBatch" { out.append(("lowPriority", lowPriority ? "yes" : "no")) }
        }
        out.append(("relief(warning)", onWarning.text))
        out.append(("relief(critical)", onCritical.text))
        return out
    }
}
