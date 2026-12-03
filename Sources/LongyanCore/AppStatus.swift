import Foundation

/// What the app can and can't do right now, as four separate facts (Accessibility can be off
/// while a download runs), and the one thing worth telling the reader: `headline`, with its
/// sentence. The menu, `--status` and, later, the card, the welcome window and the Windows app
/// all read this one value, so a state is worded once.
package struct AppStatus: Sendable, Equatable {
    /// Whether text can be read from other apps.
    package enum Reading: Sendable, Equatable {
        case ok
        /// The Mac's Accessibility permission is off (Windows has none to give).
        case noAccessibility
        /// The app in front, by name, gave no text.
        case unreadableApp(String)
    }
    package enum Dictionary: Sendable, Equatable { case loading, ready(entries: Int), failed }
    /// The reading model. `ready` covers loaded and loadable: an idle model is let go and
    /// comes back in about a second.
    package enum Model: Sendable, Equatable {
        case ready
        /// A warm-up or first load is under way. Nothing sets this yet: it comes from the
        /// model's own state (design 13 step 8, `ModelState`), through `StatusCenter.set(model:)`.
        case loading
        /// Not downloaded, and nothing else can pick meanings.
        case missing
        case downloading(Double), verifying, downloadFailed(String)
        /// No memory for it at the last try (LocalModel.Problem.noMemory).
        case lowMemory
        /// The file is here and won't load.
        case unloadable
        /// Windows: the PC is too slow, or it's an ARM PC running the x64 app.
        case tooSlow, needsArm64
        /// The system's own model picks, by the reader's choice ("Apple's Model Only").
        case systemModel
        /// The system's own model picks because the reading model isn't downloaded.
        case systemFallback
        /// The reader chose the system's model only, and it can't run here (macOS 15, or
        /// Apple Intelligence off).
        case noSystemModel
    }
    /// The lookup shortcut, by its keys ("⌃⌥L"). `taken`: registering it failed.
    package enum Shortcut: Sendable, Equatable { case ok(String), taken(String) }

    package var reading: Reading = .ok
    package var dictionary: Dictionary = .loading
    package var model: Model = .ready
    package var shortcut: Shortcut = .ok("")

    package init(reading: Reading = .ok, dictionary: Dictionary = .loading, model: Model = .ready, shortcut: Shortcut = .ok("")) {
        self.reading = reading; self.dictionary = dictionary; self.model = model; self.shortcut = shortcut
    }

    /// The states a surface can show. The raw values are the words `--status` prints and the
    /// Windows app will be sent; the model's four match LocalModel.Problem's.
    package enum Headline: String, Sendable, CaseIterable {
        case ready
        case noAccessibility = "no-accessibility"
        case dictionaryFailed = "dictionary-failed"
        case unreadableApp = "unreadable-app"
        case modelUnloadable = "unloadable"
        case downloadFailed = "download-failed"
        case lowMemory = "no-memory"
        case tooSlow = "too-slow"
        case needsArm64 = "needs-arm64"
        case modelMissing = "model-missing"
        case noSystemModel = "no-system-model"
        case downloading
        case verifying
        case modelLoading = "model-loading"
        case shortcutTaken = "shortcut-taken"
        case dictionaryLoading = "dictionary-loading"
        case systemFallback = "system-fallback"
    }

    /// The one thing to tell the reader now, worst first: nothing can be read, no dictionary,
    /// this app can't be read, the model's troubles, the shortcut, the second the dictionary
    /// takes to load, and last what isn't a fault: the system's model standing in.
    package var headline: Headline {
        if reading == .noAccessibility { return .noAccessibility }
        if dictionary == .failed { return .dictionaryFailed }
        if case .unreadableApp = reading { return .unreadableApp }
        switch model {
        case .unloadable: return .modelUnloadable
        case .downloadFailed: return .downloadFailed
        case .lowMemory: return .lowMemory
        case .tooSlow: return .tooSlow
        case .needsArm64: return .needsArm64
        case .missing: return .modelMissing
        case .noSystemModel: return .noSystemModel
        case .downloading: return .downloading
        case .verifying: return .verifying
        case .loading: return .modelLoading
        case .ready, .systemModel, .systemFallback: break
        }
        if case .taken = shortcut { return .shortcutTaken }
        if dictionary == .loading { return .dictionaryLoading }
        if model == .systemFallback { return .systemFallback }
        return .ready
    }

    /// One plain sentence for the headline, the same on every surface and both platforms.
    /// Nil when all is well. Every wording of a state lives here (notes/style.md: short, plain).
    package var sentence: String? {
        switch headline {
        case .ready: return nil
        case .noAccessibility: return "Longyan Reader can't read text: Accessibility is off."
        case .dictionaryFailed: return "The dictionary didn't load: quit Longyan Reader and open it again."
        case .unreadableApp:
            guard case .unreadableApp(let app) = reading, !app.isEmpty else { return "Longyan Reader can't read text in this app." }
            return "Longyan Reader can't read text in \(app)."
        case .modelUnloadable: return "The reading model file is damaged: download it again."
        case .downloadFailed:
            guard case .downloadFailed(let why) = model, !why.isEmpty else { return "The reading model didn't download." }
            // The downloader's reasons come with and without a full stop.
            return "The reading model didn't download: \(why.hasSuffix(".") ? String(why.dropLast()) : why)."
        case .lowMemory: return "Not enough free memory for the reading model: it tries again in a minute."
        case .tooSlow: return "This PC is too slow for the reading model."
        case .needsArm64: return "The reading model needs the ARM version of Longyan Reader."
        case .modelMissing: return "The reading model isn't downloaded, so meanings are in dictionary order."
        case .noSystemModel: return "Apple's model isn't available on this Mac: choose Qwen under Reading Model."
        case .downloading:
            guard case .downloading(let p) = model else { return "Downloading the reading model." }
            return "Downloading the reading model: \(Int((min(max(p, 0), 1) * 100).rounded()))%"
        case .verifying: return "Checking the downloaded reading model…"
        case .modelLoading: return "Loading the reading model…"
        case .shortcutTaken:
            // What to do differs: the Mac's shortcut is fixed in 1.2, the Windows app's is in its Settings.
            var keys = "the lookup shortcut"
            if case .taken(let k) = shortcut, !k.isEmpty { keys = k }
            #if os(Windows)
            return "Another app uses \(keys): choose another shortcut in Settings."
            #else
            return "Another app uses \(keys): change it in that app, or click the eye instead."
            #endif
        case .dictionaryLoading: return "Still starting up: try again in a second."
        case .systemFallback: return "Apple's model is picking meanings: the reading model isn't downloaded."
        }
    }
}

// MARK: The model's fact, from what the app knows today

extension AppStatus {
    /// What the platform's downloader is doing (the core doesn't download).
    package enum Download: Sendable, Equatable { case idle, downloading(Double), verifying, failed(String) }

    /// Everything the model's fact is worked out from. When the model publishes its own state
    /// (`ModelState`, design 13 step 8), that replaces `problem` here and adds `loading`; the
    /// sentences above don't move.
    package struct ModelSignals: Sendable, Equatable {
        /// The reading model is the reader's choice (not "Apple's Model Only").
        package var enabled = true
        package var hasFile = false
        package var fileUnloadable = false
        package var problem: LocalModel.Problem?
        /// Another server (Ollama) has the model, at the last check.
        package var served = false
        /// The system's own picker can run.
        package var systemPicker = false
        package var download: Download = .idle
        /// The built-in model is loading right now (`EmbeddedModel.state`).
        package var loading = false

        package init(enabled: Bool = true, hasFile: Bool = false, fileUnloadable: Bool = false, problem: LocalModel.Problem? = nil,
                     served: Bool = false, systemPicker: Bool = false, download: Download = .idle, loading: Bool = false) {
            self.enabled = enabled; self.hasFile = hasFile; self.fileUnloadable = fileUnloadable; self.problem = problem
            self.served = served; self.systemPicker = systemPicker; self.download = download; self.loading = loading
        }

        /// Read now. `LocalModel.isAvailable()` should have run since anything changed, for `served`.
        package static func now(download: Download) -> ModelSignals {
            let hasFile = EmbeddedModel.modelPath != nil
            return ModelSignals(enabled: LocalModel.enabled, hasFile: hasFile, fileUnloadable: EmbeddedModel.fileUnloadable,
                                problem: LocalModel.problem, served: !hasFile && LocalModel.lastKnownAvailable,
                                systemPicker: Platform.sensePicker?.isAvailable ?? false, download: download,
                                loading: EmbeddedModel.shared.state == .loading)
        }
    }
}

extension AppStatus.Model {
    package init(_ s: AppStatus.ModelSignals) {
        // A download under way says more than what it will replace.
        if case .downloading(let p) = s.download { self = .downloading(p); return }
        if s.download == .verifying { self = .verifying; return }
        guard s.enabled else { self = s.systemPicker ? .systemModel : .noSystemModel; return }
        if s.problem == .tooSlow { self = .tooSlow; return }
        if s.problem == .needsArm64 { self = .needsArm64; return }
        // A failed download only matters while there's no file that works.
        if case .failed(let why) = s.download, !s.hasFile || s.fileUnloadable || s.problem == .unloadable { self = .downloadFailed(why); return }
        if s.fileUnloadable || s.problem == .unloadable { self = .unloadable; return }
        guard s.hasFile else { self = s.served ? .ready : s.systemPicker ? .systemFallback : .missing; return }
        self = s.loading ? .loading : s.problem == .noMemory ? .lowMemory : .ready
    }
}

// MARK: The value as flat JSON

/// {"reading":"unreadable-app","app":"WeChat","dictionary":"ready","entries":125341,
///  "model":"downloading","progress":0.42,"shortcut":"ok","keys":"⌃⌥L",
///  "headline":"unreadable-app","sentence":"…"}: what a `status` event will carry to the
/// Windows app (step 4d). `headline` and `sentence` are written for the reader of the JSON and
/// worked out again, not trusted, when it's read back.
extension AppStatus: Codable {
    private enum Key: String, CodingKey { case reading, app, dictionary, entries, model, progress, why, shortcut, keys, headline, sentence }

    package func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch reading {
        case .ok: try c.encode("ok", forKey: .reading)
        case .noAccessibility: try c.encode("no-accessibility", forKey: .reading)
        case .unreadableApp(let app): try c.encode("unreadable-app", forKey: .reading); try c.encode(app, forKey: .app)
        }
        switch dictionary {
        case .loading: try c.encode("loading", forKey: .dictionary)
        case .ready(let n): try c.encode("ready", forKey: .dictionary); try c.encode(n, forKey: .entries)
        case .failed: try c.encode("failed", forKey: .dictionary)
        }
        try c.encode(model.code, forKey: .model)
        if case .downloading(let p) = model { try c.encode(p, forKey: .progress) }
        if case .downloadFailed(let why) = model { try c.encode(why, forKey: .why) }
        switch shortcut {
        case .ok(let keys): try c.encode("ok", forKey: .shortcut); try c.encode(keys, forKey: .keys)
        case .taken(let keys): try c.encode("taken", forKey: .shortcut); try c.encode(keys, forKey: .keys)
        }
        try c.encode(headline.rawValue, forKey: .headline)
        try c.encodeIfPresent(sentence, forKey: .sentence)
    }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func bad<T>(_ key: Key) throws -> T {
            throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "not a status word")
        }
        switch try c.decode(String.self, forKey: .reading) {
        case "ok": reading = .ok
        case "no-accessibility": reading = .noAccessibility
        case "unreadable-app": reading = .unreadableApp(try c.decodeIfPresent(String.self, forKey: .app) ?? "")
        default: reading = try bad(.reading)
        }
        switch try c.decode(String.self, forKey: .dictionary) {
        case "loading": dictionary = .loading
        case "ready": dictionary = .ready(entries: try c.decodeIfPresent(Int.self, forKey: .entries) ?? 0)
        case "failed": dictionary = .failed
        default: dictionary = try bad(.dictionary)
        }
        guard let m = Model(code: try c.decode(String.self, forKey: .model),
                            progress: try c.decodeIfPresent(Double.self, forKey: .progress),
                            why: try c.decodeIfPresent(String.self, forKey: .why)) else { model = try bad(.model); return }
        model = m
        let keys = try c.decodeIfPresent(String.self, forKey: .keys) ?? ""
        switch try c.decode(String.self, forKey: .shortcut) {
        case "ok": shortcut = .ok(keys)
        case "taken": shortcut = .taken(keys)
        default: shortcut = try bad(.shortcut)
        }
    }
}

extension AppStatus.Model {
    /// The model's fact as one word; the four problems as LocalModel.Problem spells them.
    package var code: String {
        switch self {
        case .ready: return "ready"
        case .loading: return "loading"
        case .missing: return "missing"
        case .downloading: return "downloading"
        case .verifying: return "verifying"
        case .downloadFailed: return "download-failed"
        case .lowMemory: return "no-memory"
        case .unloadable: return "unloadable"
        case .tooSlow: return "too-slow"
        case .needsArm64: return "needs-arm64"
        case .systemModel: return "system-model"
        case .systemFallback: return "system-fallback"
        case .noSystemModel: return "no-system-model"
        }
    }

    package init?(code: String, progress: Double? = nil, why: String? = nil) {
        switch code {
        case "ready": self = .ready
        case "loading": self = .loading
        case "missing": self = .missing
        case "downloading": self = .downloading(progress ?? 0)
        case "verifying": self = .verifying
        case "download-failed": self = .downloadFailed(why ?? "")
        case "no-memory": self = .lowMemory
        case "unloadable": self = .unloadable
        case "too-slow": self = .tooSlow
        case "needs-arm64": self = .needsArm64
        case "system-model": self = .systemModel
        case "system-fallback": self = .systemFallback
        case "no-system-model": self = .noSystemModel
        default: return nil
        }
    }
}

// MARK: A state by name, for looking at each one

extension AppStatus {
    /// A status whose headline is `name` (a Headline's word), for `LONGYAN_STATUS` and the
    /// renders: "unreadable-app:WeChat", "downloading:0.42" and "download-failed:why" take a
    /// detail after a colon. Everything not named is as in `base`. Nil for a word that isn't one.
    package static func forced(_ name: String, on base: AppStatus = AppStatus(dictionary: .ready(entries: 0))) -> AppStatus? {
        let parts = name.split(separator: ":", maxSplits: 1).map(String.init)
        guard let word = parts.first, let headline = Headline(rawValue: word) else { return nil }
        let detail = parts.count > 1 ? parts[1] : nil
        // Start from a state with nothing to say, so the named one is the headline.
        var s = base
        s.reading = .ok; s.model = .ready
        if s.dictionary == .failed || s.dictionary == .loading { s.dictionary = .ready(entries: 0) }
        if case .taken(let keys) = s.shortcut { s.shortcut = .ok(keys) }
        switch headline {
        case .ready: break
        case .noAccessibility: s.reading = .noAccessibility
        case .dictionaryFailed: s.dictionary = .failed
        case .unreadableApp: s.reading = .unreadableApp(detail ?? "WeChat")
        case .modelUnloadable: s.model = .unloadable
        case .downloadFailed: s.model = .downloadFailed(detail ?? "the network connection was lost")
        case .lowMemory: s.model = .lowMemory
        case .tooSlow: s.model = .tooSlow
        case .needsArm64: s.model = .needsArm64
        case .modelMissing: s.model = .missing
        case .noSystemModel: s.model = .noSystemModel
        case .downloading: s.model = .downloading(detail.flatMap(Double.init) ?? 0.42)
        case .verifying: s.model = .verifying
        case .modelLoading: s.model = .loading
        case .shortcutTaken: s.shortcut = .taken(detail ?? "⌃⌥L")
        case .dictionaryLoading: s.dictionary = .loading
        case .systemFallback: s.model = .systemFallback
        }
        return s
    }

    /// LONGYAN_STATUS=<state> shows that state whatever is true, on the menu, the windows and
    /// the cards' lines, to look at each one: `--status all` lists the words.
    package static let forcedName = ProcessInfo.processInfo.environment["LONGYAN_STATUS"]
}

// MARK: What a card says when no model picked

extension AppStatus {
    /// Why a word's card shows no model pick. One case per reason; `noPickLine` words each.
    /// A new reason (text that isn't Mandarin, say) is a case here and an arm there.
    package enum NoPick: Sendable, Equatable {
        /// The word came without its sentence. The card says nothing (`noPickLine` is empty): its
        /// meanings in dictionary order, nothing chosen. How it was read stays in the trace.
        case alone(ReadOrigin)
        /// Nothing can pick right now: the model's fact says why.
        case noModel
        /// A model read the sentence and none of the listed meanings fit.
        case noneFit
        /// A model was asked and gave no answer it could use.
        case noAnswer
        /// The text is Japanese or Cantonese (`TextKind`); this matters more than any other reason.
        case notMandarin(TextKind)
        /// The reading model was asked and nothing came from it in the time a card waits
        /// (`ModelPolicy.cardTimeout`).
        case timedOut

        /// Why a pick that was asked for didn't come: the wait ran out, or the answer was no use.
        package static var unanswered: NoPick { LocalModel.timedOut ? .timedOut : .noAnswer }
    }

    /// The words after "Dictionary order · " under a word no model picked; empty for a word that
    /// came alone, which shows no line. Every wording of a no-pick reason lives here; an error's
    /// own text never does.
    package func noPickLine(_ why: NoPick) -> String {
        switch why {
        case .alone: return ""
        case .noModel: return modelLine(for: "pick the meaning here") ?? "the reading model isn't ready yet"
        case .noneFit: return "none of the listed meanings fit this sentence"
        case .notMandarin(let kind):
            return kind == .japanese ? "this looks like Japanese, read here as Chinese" : "this looks like Cantonese, and the pinyin is Mandarin"
        case .noAnswer, .timedOut:
            // A pick that failed for want of memory, or on a damaged file, says that, before
            // that the wait ran out: low memory is the likelier reason a model is slow.
            if model == .lowMemory || model == .unloadable, let line = modelLine(for: "") { return line }
            return why == .timedOut ? "the reading model didn't answer" : "couldn't tell which meaning fits here"
        }
    }

    /// The whole line, as a phrase card's open row shows it.
    package func noPickStatus(_ why: NoPick) -> String {
        let line = noPickLine(why)
        return line.isEmpty ? "" : "Dictionary order · " + line
    }

    /// The words after "No translation · " on a phrase card whose translation didn't come.
    package var noTranslationLine: String {
        if model == .systemFallback { return "download the reading model to translate" }
        if model == .noSystemModel { return "Apple's translator isn't available on this Mac" }
        return modelLine(for: "translate") ?? "couldn't translate this text"
    }

    /// Why the reading model can't do `job` now, as a card says it. Nil when the model's
    /// fact isn't the reason.
    private func modelLine(for job: String) -> String? {
        switch model {
        case .missing: return "download the reading model to \(job)"
        case .downloading, .verifying: return "the reading model is still downloading"
        case .downloadFailed: return "the reading model didn't download"
        case .lowMemory: return "not enough free memory for the reading model"
        case .unloadable: return "the reading model file is damaged"
        case .tooSlow: return "this PC is too slow for the reading model"
        case .needsArm64: return "the reading model needs the ARM version of Longyan Reader"
        case .noSystemModel: return "Apple's model isn't available on this Mac"
        case .ready, .loading, .systemModel, .systemFallback: return nil
        }
    }
}

// MARK: The one place the value is kept

/// Holds the app's status. Whoever learns a fact sets it; surfaces read `current` or listen.
/// The model's side will call `set(model:)` at its own moments (design 13 step 8); until then
/// each app works the model's fact out from `AppStatus.ModelSignals` when it looks.
@MainActor
package final class StatusCenter {
    package static let shared = StatusCenter()
    package private(set) var current = AppStatus()
    /// Told of each change, with the new value.
    package var onChange: ((AppStatus) -> Void)?

    package func set(reading: AppStatus.Reading) { var s = current; s.reading = reading; set(s) }
    package func set(dictionary: AppStatus.Dictionary) { var s = current; s.dictionary = dictionary; set(s) }
    package func set(model: AppStatus.Model) { var s = current; s.model = model; set(s) }
    package func set(shortcut: AppStatus.Shortcut) { var s = current; s.shortcut = shortcut; set(s) }
    package func set(_ status: AppStatus) {
        guard status != current else { return }
        current = status
        onChange?(status)
    }

    /// The status with the model's fact read this moment: what a card being filled in goes
    /// by. `current`'s model fact is as old as the last time a platform looked (the menu
    /// opening), and a pick that just failed for want of memory is newer than that. A
    /// download's state is the platform's to know, so it is kept.
    package var fresh: AppStatus {
        var s = current
        let download: AppStatus.Download = switch s.model {
            case .downloading(let p): .downloading(p)
            case .verifying: .verifying
            case .downloadFailed(let why): .failed(why)
            default: .idle
            }
        s.model = AppStatus.Model(.now(download: download))
        if let name = AppStatus.forcedName, let forced = AppStatus.forced(name, on: s) { return forced }
        return s
    }
}
