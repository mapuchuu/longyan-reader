import Foundation
import llama
#if os(Windows)
import WinSDK
#endif

/// The local model run inside the app with llama.cpp (Metal), in place of a separate Ollama
/// server. Takes the same chat messages LocalModel sends Ollama and streams the reply text.
/// One generation at a time, like Ollama: requests queue on one thread.
package final class EmbeddedModel: @unchecked Sendable {
    package static let shared = EmbeddedModel()

    /// Where the model file is: LONGYAN_GGUF, else the app's downloaded copy, else (on a
    /// machine that has it) Ollama's copy of the same Qwen 3.5 4B Q4_K_M file.
    package static let fileName = "qwen3.5-4b-q4_k_m.gguf"
    package static var modelsDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LongyanReader/models")
    }
    /// Set by an app that keeps the model somewhere of its own (the Windows app).
    nonisolated(unsafe) package static var pathOverride: String?
    package static var modelPath: String? {
        if let p = ProcessInfo.processInfo.environment["LONGYAN_GGUF"] { return p }
        if let p = pathOverride { return FileManager.default.fileExists(atPath: p) ? p : nil }
        let candidates = [
            modelsDirectory.appendingPathComponent(fileName).path,
            NSHomeDirectory() + "/.ollama/models/blobs/sha256-00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4",
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    private let queue: DispatchQueue = {
        let q = DispatchQueue(label: "com.mapuchuu.longyanreader.llama", qos: .userInitiated)
        q.setSpecific(key: EmbeddedModel.onQueue, value: ())
        return q
    }()
    private static let onQueue = DispatchSpecificKey<Void>()
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var loadError: Error?
    /// The model file wouldn't load (damaged, or not a model). Lookups then fall back, the
    /// menu offers the download again, and a new download clears it.
    package static var fileUnloadable: Bool { brokenFlag.isSet }
    private static let brokenFlag = StopFlag()
    private static let exiting = StopFlag()
    /// After a new download: try the file again.
    package func forgetLoadFailure() { Self.brokenFlag.clear(); queue.async { self.loadError = nil } }
    /// The tokens now in the context, so a request that starts the same way (the system
    /// prompt, the worked examples) only reads what's new.
    private var cached: [llama_token] = []
    /// A saved state of the model (PrefixStore.swift).
    private typealias Snapshot = SavedState
    private var snapshots: [Snapshot] = []
    /// Each is 58–81 MB (Qwen 3.5 4B's recurrent state is ~53 MB, plus ~0.03 MB a prompt token).
    /// In every test, each reuse was of the latest one; two cover a card's pick and translation.
    /// Where the policy keeps none (`keptPrompts` 0), none is saved.
    private static var maxSnapshots: Int { ModelPolicy.current.keptPrompts }
    /// The states after each kind of prompt's fixed start (a pick's, a translation's).
    private var prefixes = PrefixStore()
    private static var maxPrefixes: Int { ModelPolicy.current.keptPrefixes }
    static let contextSize: UInt32 = 2048

    // MARK: Measuring (--bench). Nothing here changes a request or its answer.

    /// One request to the model, as `--bench` counts it. Kept only while `recordCalls(true)`:
    /// the app never turns it on.
    package struct Call: Sendable {
        /// `json` is a written reply held to a grammar; the too-long kinds never reached the model.
        package enum Kind: String, Sendable { case pick, write, json, pickTooLong = "pick-too-long", writeTooLong = "write-too-long" }
        /// What the prompt read started from: nothing, a kept fixed start (a prefix hit), or
        /// the kept state of this whole prompt (seen before).
        package enum Reuse: String, Sendable { case none, prefix, whole }
        package let kind: Kind
        /// The whole prompt, and the part of it the model had to read this time.
        package let promptTokens: Int, newTokens: Int
        /// Tokens written; for a pick, the numbers picked.
        package let outTokens: Int
        package let reuse: Reuse
        /// Reading the prompt (tokenizing, restoring, decoding, saving states), then answering;
        /// `saveMs` is the part of `promptMs` spent copying states out.
        package let promptMs: Double, outMs: Double, saveMs: Double
    }
    private static let recording = StopFlag()
    private static let callLock = NSLock()
    private static var calls: [Call] = []
    package static func recordCalls(_ on: Bool) { if on { recording.set() } else { recording.clear() } }
    /// The calls recorded since the last take, oldest first.
    package static func takeCalls() -> [Call] { callLock.withLock { let c = calls; calls = []; return c } }
    private static func note(_ call: @autoclosure () -> Call) {
        guard recording.isSet else { return }
        let c = call()
        callLock.withLock { calls.append(c) }
    }
    /// How the requests asked of the model ended, since the process began: for the checks that
    /// count work (--card-work). `skipped` were cancelled before the model read anything,
    /// `stopped` part way.
    /// `prepared` of those asked were started before a click (`JobLevel.prepared`).
    package struct JobCounts: Sendable { package var asked = 0, prepared = 0, answered = 0, skipped = 0, stopped = 0, failed = 0, loads = 0 }
    private static var _jobCounts = JobCounts()
    package static var jobCounts: JobCounts { callLock.withLock { _jobCounts } }
    private static func count(_ change: (inout JobCounts) -> Void) { callLock.withLock { change(&_jobCounts) } }
    /// Counts how a request ended, from the error it ended with (nil: it answered).
    private static func countEnd(_ error: Error?, read: Bool) {
        count { n in
            if error == nil { n.answered += 1 } else if error is CancellationError { if read { n.stopped += 1 } else { n.skipped += 1 } } else { n.failed += 1 }
        }
    }
    /// LONGYAN_FAULT, for the checks of what a card does when the model doesn't work: a list such
    /// as `hang` or `fail,hang,ok`, one item per request in the order they are asked, the last
    /// item for every request after. `hang`: the request reads nothing and gives nothing until it
    /// is stopped (a model stuck in a read). `fail`: it fails as a load with no memory for a
    /// context does. `ok`: it runs. Unset (always, outside a check), nothing changes.
    private static let faults: [String]? = ProcessInfo.processInfo.environment["LONGYAN_FAULT"].map { $0.split(separator: ",").map(String.init) }
    private static var faultsUsed = 0
    /// Called on the queue at the start of each request's work: does what LONGYAN_FAULT says
    /// for this request, if anything.
    private static func injectFault(_ stop: StopFlag) throws {
        guard let faults, !faults.isEmpty else { return }
        let fault = callLock.withLock { () -> String in
            defer { faultsUsed += 1 }
            return faults[min(faultsUsed, faults.count - 1)]
        }
        switch fault {
        case "hang":
            while !stop.isSet && !exiting.isSet { Thread.sleep(forTimeInterval: 0.01) }
            throw CancellationError()
        case "fail": throw error("couldn't create a context")
        default: return
        }
    }

    /// What the latest `read` started from, and how long it spent saving states. Set on the queue.
    private var lastReuse = Call.Reuse.none
    private var lastSaveMs = 0.0

    /// For --bench: loads the model if it isn't loaded. The milliseconds it took; nil if it couldn't.
    package func benchLoad() -> Double? {
        queue.sync {
            let t = Date()
            guard (try? self.loadIfNeeded()) != nil else { return nil }
            return Date().timeIntervalSince(t) * 1000
        }
    }
    /// For --bench-reload: lets the model go, as the idle timer does. The milliseconds it took.
    package func benchFree() -> Double {
        queue.sync { let t = Date(); self.free(.idle); return Date().timeIntervalSince(t) * 1000 }
    }
    /// For --bench-cancel: returns once the model has finished what it had when this was called.
    package func benchIdle() { queue.sync {} }
    /// For --bench-cancel: the next time llama asks whether to stop (the abort callback), the
    /// answer is yes, once. That is a stop landing inside a piece, as every stop does on a CPU.
    package func benchStopInsideNextPiece() { stopInsideNext.set() }
    package func benchStopInsideWasTaken() -> Bool { let taken = !stopInsideNext.isSet; stopInsideNext.clear(); return taken }
    private let stopInsideNext = StopFlag()
    /// For --bench-reload: drops the saved states, as a memory warning does.
    package func benchDropStates() { queue.sync { self.snapshots = []; self.prefixes.removeAll() } }
    /// For --bench's header: the loaded model and context, in numbers.
    package func benchInfo() -> String {
        queue.sync {
            guard let model, let ctx else { return "not loaded" }
            return "model \(llama_model_size(model) >> 20) MiB, \(llama_model_n_params(model) / 1_000_000) M params, "
                + "\(llama_model_n_layer(model)) layers, hybrid \(llama_model_is_hybrid(model)), context \(llama_n_ctx(ctx)), "
                + "threads \(llama_n_threads(ctx))/\(llama_n_threads_batch(ctx))"
        }
    }
    /// Like Ollama, the model (about 3 GB) is let go when it has been idle for the policy's
    /// `idleUnload` (five minutes on a Mac with room, two on a tight one); the next lookup, or
    /// selecting Chinese text (warmUp), loads it again in about a second.
    /// LONGYAN_IDLE_UNLOAD=seconds changes it (--pressure's wait turns it off with 0).
    private static var idleUnload: TimeInterval { ModelPolicy.current.idleUnload }
    /// When the model last did anything: a load, or a request of any level. On the queue.
    private var lastActive = Date()
    /// When a reader last asked the model for something (or it was loaded): what the idle
    /// clock counts from. A claim sets it from the main thread, so it sits behind a lock.
    private let askedLock = NSLock()
    private var lastAsked = Date()
    /// Why the model was last let go, and when it was last loaded after memory pressure had
    /// taken it. On the queue.
    private var unloadedBy = ModelState.Unloaded.never
    private var reloadedAfterPressure: Date?

    // MARK: State

    private let stateLock = NSLock()
    private var _state = ModelState.unloaded(.never)
    /// Where the model is in its life. Only its queue changes this; anyone may read it, and
    /// reading never waits for the queue.
    package var state: ModelState {
        let s = stateLock.withLock { _state }
        // A job started before a click counts as asked for once a card has claimed it.
        if case .busy = s, let level = busy { return .busy(level) }
        return s
    }
    /// Told of each change of `state`, on the model's queue: don't wait on the model in it.
    nonisolated(unsafe) package static var onStateChange: (@Sendable (ModelState) -> Void)?
    private func set(_ new: ModelState) {
        let changed = stateLock.withLock { () -> Bool in
            if _state == new { return false }
            _state = new
            return true
        }
        guard changed else { return }
        LocalModel.modelChanged(new)
        Self.onStateChange?(new)
    }
    /// After memory pressure took the model: for the policy's hold-off, only a request a
    /// reader asked for loads it again. An eye's warm-up doesn't, and `CardWork` starts no
    /// work before a click.
    package var heldOff: Bool {
        if case .unloaded(.pressure(let until)) = stateLock.withLock({ _state }) { return Date() < until }
        return false
    }
    private var backendReady = false
    private var exitHandlerSet = false
    #if canImport(Darwin)
    private var pressure: DispatchSourceMemoryPressure?
    #endif
    private var contextFailedAt: Date?
    #if os(Windows)
    /// The loaded model runs on the GPU.
    private var onGPU = false
    #endif

    private init() {}

    /// The tokens the model may write (Resources/output-tokens.txt, scripts/make-output-tokens.py):
    /// English words and pieces, ASCII and the control tokens, 68k of Qwen 3.5's 248k. Only
    /// their rows of the output table are kept (patches/llama.cpp-output-tokens.patch), so the
    /// rest, ~380 MB of the 4B's 521 MB table, is never read. Picks only read digits; replies
    /// are English. LONGYAN_TRIM=0 keeps the whole table; so does LONGYAN_PICK=generate, whose
    /// replies repeat the Chinese words.
    private static let outputTokens: [llama_token]? = {
        let env = ProcessInfo.processInfo.environment
        guard env["LONGYAN_TRIM"] != "0", env["LONGYAN_PICK"] != "generate",
              let url = Bundle.main.url(forResource: "output-tokens", withExtension: "txt")
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/Resources/output-tokens.txt") as URL?,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let ids = text.split(separator: "\n").compactMap { llama_token($0) }
        return ids.isEmpty ? nil : ids
    }()

    /// Loads the model if needed (about a second from a warm disk cache). Safe to call often.
    /// `systems` are the instructions that start each kind of request: where prefixes are
    /// primed (`primesPrefixes`), their state is read in now, so a card reads only its own part.
    func warmUp(systems: [String] = []) {
        queue.async {
            let restore = Self.lowerThisThread()
            defer { restore() }
            // A warm-up is a guess that a card will be asked for: not enough to take the memory
            // back just after the system was short of it.
            guard !self.heldOff, (try? self.loadIfNeeded()) != nil, Self.primesPrefixes else { return }
            for text in systems { if !self.prime(text) { break } }
        }
    }

    // MARK: The model's threads at the policy's priority

    /// The CPU's threads for the model, kept for as long as the context, when the policy wants
    /// them below normal (`ModelPolicy.lowPriority`): ggml makes its threads anew for each step
    /// at normal priority unless it is given a pool of its own, made at a priority. One pool for
    /// replies and one for reading a prompt, when their thread counts differ. Empty otherwise.
    private var threadPools: [OpaquePointer] = []

    /// The CPU backend's own `ggml_threadpool_new` / `_free`: on Windows the backend is a DLL
    /// ggml chooses at load (one per kind of CPU), so they are asked of it, not linked.
    private static func poolFunctions() -> (new: @convention(c) (UnsafeMutablePointer<ggml_threadpool_params>?) -> OpaquePointer?,
                                            free: @convention(c) (OpaquePointer?) -> Void)? {
        guard let cpu = ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_CPU), let reg = ggml_backend_dev_backend_reg(cpu),
              let new = ggml_backend_reg_get_proc_address(reg, "ggml_threadpool_new"),
              let free = ggml_backend_reg_get_proc_address(reg, "ggml_threadpool_free") else { return nil }
        return (unsafeBitCast(new, to: (@convention(c) (UnsafeMutablePointer<ggml_threadpool_params>?) -> OpaquePointer?).self),
                unsafeBitCast(free, to: (@convention(c) (OpaquePointer?) -> Void).self))
    }

    /// Gives the context pools of threads below normal priority, where the policy says so. If
    /// the backend won't make them, ggml's own threads (normal priority) do the work as before.
    private func attachThreads(_ c: OpaquePointer) {
        guard ModelPolicy.current.lowPriority, threadPools.isEmpty, let fn = Self.poolFunctions() else { return }
        func pool(_ n: Int32) -> OpaquePointer? {
            var p = ggml_threadpool_params_default(n)
            p.prio = GGML_SCHED_PRIO_LOW
            return fn.new(&p)
        }
        let n = llama_n_threads(c), nBatch = llama_n_threads_batch(c)
        guard let replies = pool(n) else { return }
        threadPools = [replies]
        var reading: OpaquePointer?
        if nBatch != n, let b = pool(nBatch) { threadPools.append(b); reading = b }
        llama_attach_threadpool(c, replies, reading)   // (nil: replies' pool for both)
        if ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1" {
            FileHandle.standardError.write(Data("timing: model threads below normal priority, pools of \(n) and \(nBatch)\n".utf8))
        }
    }

    /// After the context that used them is freed.
    private func freeThreads() {
        guard !threadPools.isEmpty, let fn = Self.poolFunctions() else { threadPools = []; return }
        threadPools.forEach { fn.free($0) }
        threadPools = []
    }

    /// On Windows, where the policy wants the model's threads below normal: the queue's thread
    /// too, for as long as a job of the model's runs on it (it does a share of each step). The
    /// returned closure puts it back as it was, so the system's other work on that thread
    /// isn't left lower. Elsewhere it does nothing (macOS has no lower priority for these).
    private static func lowerThisThread() -> () -> Void {
        #if os(Windows)
        guard ModelPolicy.current.lowPriority else { return {} }
        let thread = GetCurrentThread(), was = GetThreadPriority(thread)
        _ = SetThreadPriority(thread, -1)   // THREAD_PRIORITY_BELOW_NORMAL
        return { _ = SetThreadPriority(thread, was) }
        #else
        return {}
        #endif
    }

    /// Requests queued and not yet started: priming gives way to them.
    private let waitingLock = NSLock()
    private var waiting = 0
    private func queued() { waitingLock.withLock { waiting += 1 } }
    private func started() { waitingLock.withLock { waiting -= 1 } }

    /// The state after each kind of request's instructions is kept even when they're short
    /// (about 50 tokens): made ahead of the first card when the model is free (warmUp), else by
    /// the first request of the kind as it reads them (`read`). A prompt starts from the
    /// longest kept start it begins with (`PrefixStore`).
    /// Reading the instructions apart from the rest changes the last digits of the numbers,
    /// and with them a near tie now and then. On a CPU that went toward the Mac's answers: in
    /// the speed job 1 of 27 bridge cards and 2 of 184 eval picks differed from the Mac's with
    /// it, 3 and 3 without. Which machines prime is ModelPolicy's (all that run the model);
    /// LONGYAN_PRIME=0 or 1 turns it off or on.
    static var primesPrefixes: Bool { ModelPolicy.current.primesPrefixes }

    /// Reads in one system turn and keeps its state as a prefix. False when a request is waiting.
    private func prime(_ system: String) -> Bool {
        guard let ctx, let model, llama_model_is_hybrid(model) || llama_model_is_recurrent(model) else { return false }
        if waitingLock.withLock({ waiting }) > 0 { return false }
        let tokens = tokenize("<|im_start|>system\n\(system)<|im_end|>\n")
        guard tokens.count >= Self.prefixMin, Self.maxPrefixes > 0, !prefixes.holds(tokens) else { return true }
        let started = Date()
        // While this is set, a request that joins the queue stops the read (`shouldStop`).
        runLock.withLock { priming = true }
        set(.busy(.priming))
        defer { runLock.withLock { priming = false }; set(.ready) }
        llama_memory_clear(llama_get_memory(ctx), true)
        cached = []
        do { try decode(tokens, startingAt: 0) } catch { cached = []; return false }
        if shouldStop() { llama_memory_clear(llama_get_memory(ctx), true); cached = []; return false }
        if let p = save(tokens) { prefixes.keep(p, pinned: true, limit: Self.maxPrefixes) }
        llama_memory_clear(llama_get_memory(ctx), true)
        cached = []
        if ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1" {
            FileHandle.standardError.write(Data(String(format: "timing: primed %d tokens, %.0f ms\n", tokens.count, Date().timeIntervalSince(started) * 1000).utf8))
        }
        return true
    }

    private func loadIfNeeded() throws {
        // Quitting: a request queued behind the exit handler's free must not load it again.
        if Self.exiting.isSet { throw CancellationError() }
        if ctx != nil { return }
        if let loadError { throw loadError }
        // A context that couldn't be made (short on memory) is tried again a minute later,
        // not on every selection: each try reads the whole 2.7 GB file.
        if let at = contextFailedAt, Date().timeIntervalSince(at) < 60 { throw Self.error("couldn't create a context") }
        guard let path = Self.modelPath else { throw Self.error("no model file") }
        #if os(Windows)
        _ = Self.cpu
        if Self.tooSlow { throw Self.error("too slow on this CPU") }
        #endif
        if !backendReady {
            if ProcessInfo.processInfo.environment["LONGYAN_LLAMA_LOG"] != "1" { llama_log_set({ _, _, _ in }, nil) }
            llama_backend_init()
            backendReady = true
        }
        let loadStarted = Date()
        set(.loading)
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 99
        #if os(Windows)
        // Exit (shutdown()) during a first load stops it instead of waiting for the whole file.
        mp.progress_callback = { _, _ in !EmbeddedModel.exiting.isSet }
        // The GPU only when the self-test (or LONGYAN_GPU=1) chose it, and only that one device;
        // otherwise no devices at all, so nothing but the CPU is used.
        let gpu = Self.gpuDevice()
        let devices = UnsafeMutablePointer<OpaquePointer?>.allocate(capacity: 2)
        defer { devices.deallocate() }
        devices[0] = gpu?.device; devices[1] = nil
        mp.devices = devices
        mp.n_gpu_layers = gpu.map { $0.layers } ?? 0
        if gpu != nil { Self.markGPU(true) }
        #endif
        // Trimmed, the full word table (and the small norm just before it in the file) loads on the
        // CPU side, outside the GPU's mapped range, which Metal keeps wired. Only the rows the input
        // looks up are then read; the kept output rows get a GPU copy of their own.
        let trim = Self.outputTokens != nil
        // With repacking on (LONGYAN_REPACK=1), the output table stays plain too: its kept rows are
        // copied out of it, which a repacked buffer can't give back.
        let repack = ProcessInfo.processInfo.environment["LONGYAN_REPACK"] == "1"
        let pattern = strdup(repack ? "^(token_embd|output_norm|output)\\.weight$" : "^(token_embd|output_norm)\\.weight$")
        defer { releaseCString(pattern) }
        var overrides = [llama_model_tensor_buft_override(pattern: pattern, buft: ggml_backend_cpu_buffer_type()),
                         llama_model_tensor_buft_override(pattern: nil, buft: nil)]
        let loaded = overrides.withUnsafeMutableBufferPointer { o -> OpaquePointer? in
            if trim {
                mp.tensor_buft_overrides = UnsafePointer(o.baseAddress)
                mp.use_extra_bufts = false   // else the CPU side repacks the whole table into a copy of its own
            }
            if let r = ProcessInfo.processInfo.environment["LONGYAN_REPACK"] { mp.use_extra_bufts = r == "1" }
            return llama_model_load_from_file(path, mp)
        }
        guard let m = loaded else {
            if Self.exiting.isSet { set(.unloaded(unloadedBy)); throw CancellationError() }
            #if os(Windows)
            // On the GPU: likely short of its memory. The CPU instead, at once.
            if gpu != nil { Self.markGPU(false); Self.gpuFailed("the model didn't load on the GPU"); return try loadIfNeeded() }
            #endif
            Self.brokenFlag.set()
            loadError = Self.error("couldn't load \(path)")
            set(.unloaded(.failed(.unloadable)))
            throw loadError!
        }
        let modelMs = Date().timeIntervalSince(loadStarted) * 1000
        if let ids = Self.outputTokens {
            let ok = ids.withUnsafeBufferPointer { llama_model_set_output_tokens(m, $0.baseAddress, Int32($0.count)) }
            if ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1" {
                FileHandle.standardError.write(Data("output rows: \(ok ? "\(ids.count) kept" : "couldn't trim")\n".utf8))
            }
        }
        var cp = llama_context_default_params()
        cp.n_ctx = Self.contextSize
        cp.n_batch = Self.contextSize
        // Only the last token's next-word odds are ever read. By default the work buffer is sized
        // for odds at every token of a batch (~250k numbers each), about 0.5 GB with nothing in it.
        cp.n_outputs_max = 1
        // ModelPolicy's counts (and LONGYAN_THREADS, LONGYAN_THREADS_BATCH). On the CPU every
        // thread counts: the fast cores' threads, hyperthreads included, less one for the app
        // (with all of them, the card missed an Esc in the UI check), and only the fast cores on
        // a chip that also has slow ones. On CI's 2 cores and 4 threads, 3 write a reply 1.3x
        // as fast as 2; on a 4-core Arm, 3 make a word card 19 s -> 13 s.
        cp.n_threads = ModelPolicy.current.threads
        cp.n_threads_batch = ModelPolicy.current.threadsBatch
        let env = ProcessInfo.processInfo.environment
        if let u = env["LONGYAN_UBATCH"].flatMap(UInt32.init) { cp.n_ubatch = u }
        if let f = env["LONGYAN_FA"].flatMap(Int32.init) { cp.flash_attn_type = llama_flash_attn_type(rawValue: f) }
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            #if os(Windows)
            if gpu != nil { Self.markGPU(false); Self.gpuFailed("no context on the GPU"); return try loadIfNeeded() }
            #endif
            contextFailedAt = Date()
            set(.unloaded(.failed(.noMemory)))
            throw Self.error("couldn't create a context")
        }
        #if os(Windows)
        onGPU = gpu != nil
        if let gpu {
            Self.gpuNote(String(format: "loaded on the GPU: %@, %d of %d layers, %.0f ms", gpu.name, min(Int(gpu.layers), Int(llama_model_n_layer(m)) + 1),
                                Int(llama_model_n_layer(m)) + 1, Date().timeIntervalSince(loadStarted) * 1000))
        }
        #endif
        if env["LONGYAN_TIMING"] == "1" {
            FileHandle.standardError.write(Data(String(format: "timing: load %.0f ms (model %.0f ms), threads %d/%d, ubatch %d, repack %@, flash attention %d, %d logical CPUs\n",
                Date().timeIntervalSince(loadStarted) * 1000, modelMs, cp.n_threads, cp.n_threads_batch, cp.n_ubatch,
                mp.use_extra_bufts ? "on" : "off", cp.flash_attn_type.rawValue, ProcessInfo.processInfo.activeProcessorCount).utf8))
            #if os(Windows)
            FileHandle.standardError.write(Data("timing: \(Self.fastThreads().map(String.init) ?? "?") fast threads\n".utf8))
            #endif
        }
        model = m; ctx = c; vocab = llama_model_get_vocab(m)
        attachThreads(c)
        Self.count { $0.loads += 1 }
        if case .pressure = unloadedBy { reloadedAfterPressure = Date() }
        set(.ready)
        // A stop reaches a read in progress: llama asks this between the steps of its work on
        // a CPU (ggml's CPU backend, before each graph node), so a cancelled read ends at the
        // next step there instead of running on for seconds. A GPU's part of the work isn't
        // asked about (in this llama.cpp Metal's backend doesn't take the callback): there a
        // read stops between pieces (`decode`). On the Mac only the first step of a piece, the
        // word table's rows, runs on the CPU and asks.
        llama_set_abort_callback(c, { data in
            let m = Unmanaged<EmbeddedModel>.fromOpaque(data!).takeUnretainedValue()
            if m.stopInsideNext.isSet { m.stopInsideNext.clear(); return true }
            return m.shouldStop()
        }, Unmanaged.passUnretained(self).toOpaque())
        // ggml frees its Metal device at exit and asserts nothing still uses it, so the context
        // and model must go first. Exit handlers run newest first, and ggml registers its own
        // when the device is first used (during the load above), so ours is registered after.
        // Quitting mid-lookup: the request stops at its next token, then the free runs on the
        // queue after it, so it never frees what a decode is using.
        if !exitHandlerSet {
            atexit {
                EmbeddedModel.exiting.set()
                let m = EmbeddedModel.shared
                // exit() called from the queue itself (a CLI path) would deadlock on sync.
                if DispatchQueue.getSpecific(key: EmbeddedModel.onQueue) != nil { m.free() } else { m.queue.sync { m.free() } }
            }
            exitHandlerSet = true
        }
        // On an 8 GB Mac the model is most of what the app uses. When memory runs short the
        // saved states go first (up to ~300 MB), and the model too when nothing has used it
        // for a while; if it's critical the model goes at once, and the next lookup loads it
        // again (`relieve`). The handler runs on the queue, so never mid-request.
        // (Apple's systems only: nothing sends this on other platforms yet.)
        #if canImport(Darwin)
        if pressure == nil {
            let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: queue)
            src.setEventHandler { [unowned self, unowned src] in
                self.relieve(src.data.contains(.critical) ? .critical : .warning)
            }
            src.resume()
            pressure = src
        }
        #endif
        // A load starts the idle clock: a model loaded for an eye nobody clicked goes too.
        noteUse(asked: true)
    }

    /// Memory is short. What goes is ModelPolicy's: the saved states always; the model too at
    /// a critical notice, or at a warning when nothing has used it for a while.
    private func relieve(_ level: ModelPolicy.PressureLevel) {
        snapshots = []; prefixes.removeAll()
        let did = ctx == nil ? "the model isn't loaded" : relieveModel(level)
        if ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1" {
            FileHandle.standardError.write(Data("memory pressure: \(level == .critical ? "critical" : "warning") at \(Date().formatted(date: .omitted, time: .standard)): saved states dropped; \(did)\n".utf8))
        }
    }

    /// The model's part of `relieve`, when it is loaded. Says what was done, for the timing line.
    private func relieveModel(_ level: ModelPolicy.PressureLevel) -> String {
        let policy = ModelPolicy.current, now = Date()
        let until = now.addingTimeInterval(policy.pressureHoldOff)
        switch policy.relief(level) {
        case .dropStates:
            return "the model stays"
        case .unloadNow:
            free(.pressure(until: until))
            return "the model let go"
        case .unloadIfIdle(let idle):
            // Used a moment ago, or about to be: the reader is in the middle of a lookup, and
            // loading it again would cost them more than it gives the system.
            let unused = now.timeIntervalSince(lastActive)
            if unused < idle || waitingLock.withLock({ waiting }) > 0 {
                return String(format: "the model stays (used %.0f s ago)", unused)
            }
            // Loaded again since memory pressure last took it: left be for the hold-off.
            if let at = reloadedAfterPressure, now.timeIntervalSince(at) < policy.pressureHoldOff {
                return String(format: "the model stays (loaded again %.0f s ago, after the last time)", now.timeIntervalSince(at))
            }
            free(.pressure(until: until))
            return String(format: "the model let go (unused for %.0f s)", unused)
        }
    }

    /// For --pressure: what the handler would do, run as if macOS had sent it.
    package func simulatePressure(critical: Bool) { queue.sync { relieve(critical ? .critical : .warning) } }

    /// For --pressure: whether the model is loaded, and the saved states it holds.
    package func memoryState() -> (loaded: Bool, states: Int, stateMB: Double) {
        queue.sync { (ctx != nil, snapshots.count + prefixes.count, Double(snapshots.reduce(prefixes.bytes) { $0 + $1.count }) / 1e6) }
    }

    /// Quitting: waits out a load or request in progress (a request stops at its next token),
    /// then frees the model, before exit() starts tearing down ggml. The exit handler only
    /// exists once a load has finished, so a quit during the first load needs this.
    package func shutdown() {
        Self.exiting.set()
        if DispatchQueue.getSpecific(key: Self.onQueue) != nil { free() } else { queue.sync { free() } }
    }

    /// Called on the queue after each load and request. `asked`: a reader asked for it, so
    /// the idle clock starts again. Work started on a guess before a click doesn't count: a
    /// person editing Chinese text would otherwise keep the model for good without opening a card.
    private func noteUse(asked: Bool) {
        lastActive = Date()
        if asked { readerAsked() }
    }

    /// A reader asked the model for something, or took over work started before their click
    /// (`JobTicket.claim`): the idle clock counts from now. From any thread.
    fileprivate func readerAsked() {
        askedLock.withLock { lastAsked = Date() }
        guard Self.idleUnload.isFinite else { return }
        queue.asyncAfter(deadline: .now() + Self.idleUnload + 1) { self.unloadIfIdle() }
    }

    /// On the queue, `idleUnload` after each thing a reader asked for.
    private func unloadIfIdle() {
        guard ctx != nil, Date().timeIntervalSince(askedLock.withLock { lastAsked }) >= Self.idleUnload else { return }
        // A request is waiting behind this: it would only load the model again. If it is work
        // on a guess, nothing else looks again, so this does.
        if waitingLock.withLock({ waiting }) > 0 {
            queue.asyncAfter(deadline: .now() + 10) { self.unloadIfIdle() }
            return
        }
        free(.idle)
    }

    /// Lets the model go. `why` is what `state` then says: the idle clock, memory pressure, or
    /// nothing a reader needs to know (quitting, the GPU's choice changed).
    private func free(_ why: ModelState.Unloaded = .never) {
        let loaded = ctx != nil || model != nil
        if loaded { set(.unloading) }
        if let ctx { llama_free(ctx) }
        freeThreads()
        if let model { llama_model_free(model) }
        ctx = nil; model = nil; vocab = nil; cached = []; snapshots = []; prefixes.removeAll()
        #if os(Windows)
        if onGPU { onGPU = false; Self.markGPU(false) }
        #endif
        if loaded { unloadedBy = why; set(.unloaded(why)) }
    }

    /// Streams a chat reply. `messages` are role/content pairs as sent to Ollama; `grammar`
    /// (GBNF) constrains the reply; `maxTokens` caps it. Cancelling the consuming task stops
    /// generation at the next token.
    /// `banned` are English words the reply can't use (OutsideWords). When the model's next
    /// word would be one of them and `endsAt` says the reply so far is enough, it ends there.
    func stream(messages: [[String: String]], maxTokens: Int?, grammar: String?, banned: [String] = [],
                endsAt: (@Sendable (String) -> Bool)? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let stop = StopFlag()
            continuation.onTermination = { _ in stop.set() }
            Trace.modelCall()
            let job = Job(stop: stop)
            Self.count { $0.asked += 1; if job.levelNow == .prepared { $0.prepared += 1 } }
            queued()
            queue.async {
                self.started()
                let restore = Self.lowerThisThread()
                defer { restore() }
                var reading = false
                do {
                    // Cancelled while queued (a newer selection): skip the prompt read entirely.
                    if stop.isSet { throw CancellationError() }
                    // Work started before a click that reaches the model in the hold-off after
                    // memory pressure took it is dropped: only a reader's request loads it then.
                    if job.levelNow != .asked, self.heldOff { throw CancellationError() }
                    try self.loadIfNeeded()
                    self.begin(job)
                    defer { self.end() }
                    reading = true
                    try Self.injectFault(stop)
                    try self.generate(prompt: Self.render(messages), maxTokens: maxTokens ?? 512, grammar: grammar,
                                      banned: self.wordTokens(banned), endsAt: endsAt, stop: stop) { continuation.yield($0) }
                    self.noteUse(asked: job.levelNow == .asked)
                    Self.countEnd(nil, read: true)
                    continuation.finish()
                } catch {
                    Self.countEnd(error, read: reading)
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Qwen's ChatML, rendered the way Ollama renders it with thinking off: an empty think
    /// block opens the answer.
    static func render(_ messages: [[String: String]]) -> String {
        var s = ""
        for m in messages { s += "<|im_start|>\(m["role"] ?? "user")\n\(m["content"] ?? "")<|im_end|>\n" }
        return s + "<|im_start|>assistant\n<think>\n\n</think>\n\n"
    }

    private func save(_ tokens: [llama_token]) -> Snapshot? {
        guard let ctx else { return nil }
        let size = llama_state_seq_get_size(ctx, 0)
        guard let snap = Snapshot(tokens: tokens, count: size),
              llama_state_seq_get_data(ctx, snap.bytes.assumingMemoryBound(to: UInt8.self), size, 0) == size else { return nil }
        return snap
    }

    private func restore(_ snap: Snapshot) -> Bool {
        guard let ctx else { return false }
        return llama_state_seq_set_data(ctx, snap.bytes.assumingMemoryBound(to: UInt8.self), snap.count, 0) > 0
    }

    /// Reads a prompt into the context, reusing what's already there, and leaves the logits
    /// for what comes after its last token. Returns how many tokens were reused.

    private var imStart: llama_token { tokenize("<|im_start|>").first ?? -1 }
    /// The shortest fixed start worth keeping a state for.
    private static var prefixMin: Int { ModelPolicy.current.prefixMin }

    private func read(_ tokens: [llama_token]) throws -> Int {
        guard let ctx, let model else { throw Self.error("not loaded") }
        // Reuse what's already been read. A plain transformer keeps its cache up to where this
        // prompt departs from the last one. Qwen 3.5 is a hybrid model, whose recurrent state
        // can't be cut back to a shared prefix, so instead the state at the end of each recent
        // prompt (less its last token, whose logits are needed) is saved, and a prompt seen
        // again (the same passage asked about another word, a card prepared then opened)
        // restores it: an 860-token prompt then costs ~15 ms instead of ~230.
        let memory = llama_get_memory(ctx)
        var keep = 0
        let body = Array(tokens.dropLast())
        lastReuse = .none; lastSaveMs = 0
        if !llama_model_is_recurrent(model) && !llama_model_is_hybrid(model) {
            while keep < min(cached.count, tokens.count - 1) && cached[keep] == tokens[keep] { keep += 1 }
            if keep == 0 { llama_memory_clear(memory, true) } else { _ = llama_memory_seq_rm(memory, 0, Int32(keep), -1) }
            cached = Array(tokens[..<keep])
            if keep > 0 { lastReuse = .prefix }
            try decode(Array(tokens[keep...]), startingAt: keep)
        } else {
            llama_memory_clear(memory, true)
            cached = []
            let timing = ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1"
            if let i = snapshots.firstIndex(where: { $0.tokens == body }), restore(snapshots[i]) {
                if timing { FileHandle.standardError.write(Data("snapshot hit: \(snapshots.count - 1 - i) back\n".utf8)) }
                snapshots.append(snapshots.remove(at: i))   // most recently used last
                cached = body
                keep = body.count
                lastReuse = .whole
            } else {
                // The fixed start of the prompt (the instructions and worked examples, up to the
                // last user turn) is the same for every lookup of a kind, so its state is kept
                // too, and a new passage reads only its own turn.
                let starts = body.indices.filter { body[$0] == imStart }
                let cut = starts.count >= 2 ? starts[starts.count - 2] : 0
                // The longest kept start this prompt begins with.
                if let found = prefixes.longest(in: body, upTo: cut), restore(found) {
                    prefixes.used(found)
                    cached = found.tokens
                    keep = cached.count
                    lastReuse = .prefix
                    if timing { FileHandle.standardError.write(Data("prefix hit: \(keep) tokens\n".utf8)) }
                } else {
                    llama_memory_clear(memory, true)
                }
                // Then the fixed starts it has that aren't kept yet: the model reads up to each
                // and its state is kept. Everywhere, the whole fixed start (`cut`). Where the
                // instructions are primed, also the instructions alone (the system turn), which
                // every request of the kind starts from: so the first card of a load leaves
                // them kept as it goes, at no cost in tokens, whether or not a warm-up read
                // them in ahead (on a PC it rarely had: the card was waiting by then).
                var marks: [(end: Int, pinned: Bool)] = []
                if Self.primesPrefixes, starts.count >= 3, starts[0] == 0 { marks.append((starts[1], true)) }
                if marks.last?.end != cut { marks.append((cut, false)) }
                for mark in marks where Self.maxPrefixes > 0 && mark.end - cached.count >= Self.prefixMin {
                    try decode(Array(body[cached.count..<mark.end]), startingAt: cached.count)
                    if shouldStop() { try stopRead() }
                    let saveStarted = Date()
                    if let p = save(Array(body[..<mark.end])) {
                        prefixes.keep(p, pinned: mark.pinned, limit: Self.maxPrefixes)
                        if timing { FileHandle.standardError.write(Data("prefix kept: \(mark.end) tokens (kept now: \(prefixes.summary))\n".utf8)) }
                    }
                    lastSaveMs += Date().timeIntervalSince(saveStarted) * 1000
                }
                try decode(Array(body[cached.count...]), startingAt: cached.count)
                if shouldStop() { try stopRead() }
                // The whole prompt's state, where the policy keeps any (`keptPrompts`).
                let saveStarted = Date()
                if Self.maxSnapshots > 0, let snap = save(body) {
                    lastSaveMs += Date().timeIntervalSince(saveStarted) * 1000
                    snapshots.append(snap)
                    if snapshots.count > Self.maxSnapshots { snapshots.removeFirst() }
                    if timing {
                        FileHandle.standardError.write(Data(String(format: "snapshot: %d tokens, %.1f MB; %d kept, %.1f MB\n", body.count,
                            Double(snap.count) / 1e6, snapshots.count + prefixes.count, Double(snapshots.reduce(prefixes.bytes) { $0 + $1.count }) / 1e6).utf8))
                    }
                }
            }
            try decode([tokens.last!], startingAt: cached.count)
        }
        return keep
    }

    /// The single tokens that spell each word or a plain inflection of it, with or without a
    /// leading space and capital: " flat", "Flat", " lies". A word that takes several tokens
    /// isn't kept out (its first piece is often the start of other words).
    private func wordTokens(_ words: [String]) -> Set<llama_token> {
        var out = Set<llama_token>()
        for w in words {
            for form in [w, w + "s", w + "es", w + "ed", w + "d", w + "ing"] {
                for v in [form, form.prefix(1).uppercased() + form.dropFirst()] {
                    for t in [v, " " + v] { let ids = tokenize(t); if ids.count == 1 { out.insert(ids[0]) } }
                }
            }
        }
        return out
    }

    private func generate(prompt: String, maxTokens: Int, grammar: String?, banned: Set<llama_token> = [],
                          endsAt: ((String) -> Bool)? = nil, stop: StopFlag, onText: (String) -> Void) throws {
        guard let ctx, let vocab, let model else { throw Self.error("not loaded") }
        let started = Date()
        let tokens = tokenize(prompt)
        guard tokens.count + maxTokens < Int(Self.contextSize) else {
            Self.note(Call(kind: .writeTooLong, promptTokens: tokens.count, newTokens: 0, outTokens: 0, reuse: .none, promptMs: 0, outMs: 0, saveMs: 0))
            throw Self.error("prompt too long (\(tokens.count) tokens)")
        }
        let keep = try read(tokens)
        let promptMs = Date().timeIntervalSince(started) * 1000

        // Greedy (temperature 0). With a grammar, the top token is checked alone first and the
        // whole vocabulary is masked only when it's rejected: masking all ~250k tokens every
        // step made a JSON pick ~0.1 s slower, and the result is the same token either way.
        var g: UnsafeMutablePointer<llama_sampler>?
        if let grammar {
            guard let s = llama_sampler_init_grammar(vocab, grammar, "root") else { throw Self.error("bad grammar") }
            g = s
        }
        defer { if let g { llama_sampler_free(g) } }
        let nVocab = Int(llama_vocab_n_tokens(vocab))
        var candidates = [llama_token_data](repeating: llama_token_data(), count: nVocab)
        var bytes: [UInt8] = []
        func next() -> llama_token? {
            let logits = llama_get_logits_ith(ctx, -1)!
            var best = 0
            for i in 1..<nVocab where logits[i] > logits[best] { best = i }
            if banned.contains(llama_token(best)) {
                if endsAt?(Self.completeUTF8(bytes)) == true { return nil }
                for t in banned { logits[Int(t)] = -.infinity }
                best = 0
                for i in 1..<nVocab where logits[i] > logits[best] { best = i }
            }
            guard let g else { return llama_token(best) }
            var one = llama_token_data(id: llama_token(best), logit: logits[best], p: 0)
            let allowed = withUnsafeMutablePointer(to: &one) { p -> Bool in
                var arr = llama_token_data_array(data: p, size: 1, selected: -1, sorted: false)
                llama_sampler_apply(g, &arr)
                return p.pointee.logit.isFinite
            }
            if allowed { return llama_token(best) }
            for i in 0..<nVocab { candidates[i] = llama_token_data(id: llama_token(i), logit: logits[i], p: 0) }
            return candidates.withUnsafeMutableBufferPointer { buf -> llama_token in
                var arr = llama_token_data_array(data: buf.baseAddress, size: nVocab, selected: -1, sorted: false)
                llama_sampler_apply(g, &arr)
                var top = 0
                for i in 1..<arr.size where arr.data[i].logit > arr.data[top].logit { top = i }
                return arr.data[top].id
            }
        }

        var produced = 0
        let answerStart = Date()
        while produced < maxTokens {
            if stop.isSet || Self.exiting.isSet { throw CancellationError() }
            guard let t = next() else { break }
            if let g { llama_sampler_accept(g, t) }
            if llama_vocab_is_eog(vocab, t) { break }
            produced += 1
            bytes += piece(t)
            onText(Self.completeUTF8(bytes))
            try decode([t], startingAt: cached.count)
        }
        Self.note(Call(kind: grammar == nil ? .write : .json, promptTokens: tokens.count, newTokens: tokens.count - keep, outTokens: produced,
                       reuse: lastReuse, promptMs: promptMs, outMs: Date().timeIntervalSince(answerStart) * 1000, saveMs: lastSaveMs))
        if ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1" {
            FileHandle.standardError.write(Data(String(format: "timing: prompt %d tok (%d new%@) %.0f ms, answer %d tok %.0f ms: %@\n",
                tokens.count, tokens.count - keep, llama_model_is_hybrid(model) ? ", hybrid" : "", promptMs, produced,
                Date().timeIntervalSince(answerStart) * 1000, Self.completeUTF8(bytes).debugDescription).utf8))

        }
    }

    struct Pick: Sendable { let number: Int; let confidence: Double }

    /// Numbers picked without writing a reply. Each step is the answer's text up to a number
    /// (`等=`, then ` 和=`) and how many numbers it may be (1…count). The model's odds for the
    /// next token, over the digits, give the number and how sure it is (its share of the odds
    /// of all the allowed numbers); the number and the next step's text are then read in
    /// together. That's one model pass per number, where writing the reply took one per token.
    func pick(messages: [[String: String]], steps: [(text: String, count: Int)]) -> AsyncThrowingStream<Pick, Error> {
        AsyncThrowingStream { continuation in
            let stop = StopFlag()
            continuation.onTermination = { _ in stop.set() }
            Trace.modelCall()
            let job = Job(stop: stop)
            Self.count { $0.asked += 1; if job.levelNow == .prepared { $0.prepared += 1 } }
            queued()
            queue.async {
                self.started()
                let restore = Self.lowerThisThread()
                defer { restore() }
                var reading = false
                do {
                    // Cancelled while queued (a newer selection): skip the prompt read entirely.
                    if stop.isSet { throw CancellationError() }
                    // Work started before a click that reaches the model in the hold-off after
                    // memory pressure took it is dropped: only a reader's request loads it then.
                    if job.levelNow != .asked, self.heldOff { throw CancellationError() }
                    try self.loadIfNeeded()
                    self.begin(job)
                    defer { self.end() }
                    reading = true
                    try Self.injectFault(stop)
                    let started = Date()
                    let digits = (0...9).map { self.tokenize(String($0)) }
                    guard digits.allSatisfy({ $0.count == 1 }), let first = steps.first else { throw Self.error("digits aren't single tokens") }
                    let tokens = self.tokenize(Self.render(messages) + first.text)
                    let stepTokens = steps.dropFirst().reduce(2 * steps.count) { $0 + self.tokenize($1.text).count }
                    guard tokens.count + stepTokens < Int(Self.contextSize) else {
                        Self.note(Call(kind: .pickTooLong, promptTokens: tokens.count, newTokens: 0, outTokens: 0, reuse: .none, promptMs: 0, outMs: 0, saveMs: 0))
                        throw Self.error("prompt too long (\(tokens.count) tokens)")
                    }
                    let keep = try self.read(tokens)
                    let promptMs = Date().timeIntervalSince(started) * 1000
                    var pending: [llama_token] = []
                    for (i, step) in steps.enumerated() {
                        if stop.isSet || Self.exiting.isSet { throw CancellationError() }
                        if i > 0 { try self.decode(pending + self.tokenize(step.text), startingAt: self.cached.count) }
                        let (pick, rest) = try self.readNumber(upTo: step.count, digits: digits.map { $0[0] })
                        pending = rest
                        continuation.yield(pick)
                    }
                    Self.note(Call(kind: .pick, promptTokens: tokens.count, newTokens: tokens.count - keep, outTokens: steps.count, reuse: self.lastReuse,
                                   promptMs: promptMs, outMs: Date().timeIntervalSince(started) * 1000 - promptMs, saveMs: self.lastSaveMs))
                    if ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1" {
                        FileHandle.standardError.write(Data(String(format: "timing: pick, prompt %d tok (%d new) %.0f ms, %d numbers, %.0f ms\n",
                            tokens.count, tokens.count - keep, promptMs, steps.count, Date().timeIntervalSince(started) * 1000).utf8))
                    }
                    self.noteUse(asked: job.levelNow == .asked)
                    Self.countEnd(nil, read: true)
                    continuation.finish()
                } catch {
                    Self.countEnd(error, read: reading)
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Reads the number (1…count) the logits point to. Above 9 numbers, a leading 1 may be
    /// 1 or 10…count, so the 1 is read in and the next token decides: a digit, or anything
    /// else (the number ended). Returns the pick and the tokens of the number not yet read in.
    private func readNumber(upTo count: Int, digits: [llama_token]) throws -> (Pick, [llama_token]) {
        guard let ctx, let vocab else { throw Self.error("not loaded") }
        let nVocab = Int(llama_vocab_n_tokens(vocab))
        // Each digit's probability, and the rest (any other token), from the full softmax.
        func odds() -> (digit: [Double], other: Double) {
            let logits = llama_get_logits_ith(ctx, -1)!
            var top = logits[0]
            for i in 1..<nVocab where logits[i] > top { top = logits[i] }
            var z = 0.0
            for i in 0..<nVocab { z += exp(Double(logits[i] - top)) }
            let d = digits.map { exp(Double(logits[Int($0)] - top)) / z }
            return (d, max(0, 1 - d.reduce(0, +)))
        }
        func best(_ p: [Double]) -> (Int, Double) {
            let total = p.reduce(0, +)
            let i = p.indices.max { p[$0] < p[$1] }!
            return (i, total > 0 ? p[i] / total : 0)
        }
        let o = odds()
        let firsts = Array(1...min(9, max(count, 1)))
        let (i, share) = best(firsts.map { o.digit[$0] })
        let lead = firsts[i]
        guard count >= 10, lead == 1 else { return (Pick(number: lead, confidence: share), [digits[lead]]) }
        try decode([digits[1]], startingAt: cached.count)
        let o2 = odds()
        // 0: the number ends at 1; then 10, 11, … up to count.
        let (j, share2) = best([o2.other] + (0...(count - 10)).map { o2.digit[$0] })
        return (Pick(number: j == 0 ? 1 : 9 + j, confidence: share * share2), j == 0 ? [] : [digits[j - 1]])
    }

    /// Reads tokens into the context, leaving the logits for what comes after the last one.
    /// They go in pieces of the size llama cuts a batch into itself (n_ubatch, 512 tokens):
    /// the same pieces as one call makes, so the same numbers, with a look at the stop before
    /// each. Inside a piece a CPU backend asks `shouldStop` itself (the abort callback); a
    /// GPU's piece runs to its end.
    private func decode(_ tokens: [llama_token], startingAt pos: Int) throws {
        guard let ctx, !tokens.isEmpty else { return }
        let piece = max(1, Int(llama_n_ubatch(ctx)))
        var done = 0
        while done < tokens.count {
            if shouldStop() { try stopRead() }
            let part = Array(tokens[done..<min(done + piece, tokens.count)])
            let status = decodeRaw(ctx, part, at: pos + done, logits: done + part.count == tokens.count)
            if status == 2 { try stopRead(insidePiece: true) }   // llama's "aborted": `shouldStop` said so mid-piece
            guard status == 0 else {
                cached = []
                #if os(Windows)
                // A GPU that fails mid-card: the next request loads the model on the CPU.
                if onGPU { Self.gpuFailed("a decode failed on the GPU"); queue.async { self.free() } }
                #endif
                throw Self.error("decode failed")
            }
            cached += part
            done += part.count
        }
    }

    /// `logits`: whether the last token's are wanted (only a read's last piece).
    private func decodeRaw(_ ctx: OpaquePointer, _ tokens: [llama_token], at pos: Int, logits: Bool) -> Int32 {
        guard !tokens.isEmpty else { return 0 }
        var batch = llama_batch_init(Int32(tokens.count), 0, 1)
        defer { llama_batch_free(batch) }
        for (i, t) in tokens.enumerated() {
            batch.token[i] = t
            batch.pos[i] = Int32(pos + i)
            batch.n_seq_id[i] = 1
            batch.seq_id[i]![0] = 0
            batch.logits[i] = logits && i == tokens.count - 1 ? 1 : 0
        }
        batch.n_tokens = Int32(tokens.count)
        return llama_decode(ctx, batch)
    }

    // MARK: Stopping

    /// A request as the model runs it: its stop, and what it is for. The level is read where
    /// the request is made (`ModelJob`), before the hop to the queue.
    private struct Job {
        let stop: StopFlag
        let level = ModelJob.level
        let ticket = ModelJob.ticket
        /// A job started before a click counts as asked for once a card has claimed it.
        var levelNow: JobLevel { ticket?.isClaimed == true ? .asked : level }
    }
    private let runLock = NSLock()
    private var running: Job?
    private var priming = false
    private func begin(_ job: Job) { runLock.withLock { running = job }; set(.busy(job.levelNow)) }
    private func end() { runLock.withLock { running = nil }; if ctx != nil { set(.ready) } }

    /// What the model is working on now: nil when it is idle (or only loading). Never waits
    /// for the queue.
    package var busy: JobLevel? { runLock.withLock { priming ? .priming : running?.levelNow } }

    /// Whether the work in progress should end now: its request was cancelled, the app is
    /// quitting, or it is priming and a request is waiting. Asked on the queue between pieces
    /// of a read, and by llama's compute thread inside one (the abort callback).
    private func shouldStop() -> Bool {
        if Self.exiting.isSet { return true }
        let (job, priming) = runLock.withLock { (running, self.priming) }
        if let job { return job.stop.isSet }
        return priming && waitingLock.withLock({ waiting }) > 0
    }

    /// A read was stopped part way. The context then holds part of a prompt (llama drops the
    /// piece it was in, not the ones before), which the next read must not build on: it is
    /// emptied here, and no state of it is ever saved.
    private func stopRead(insidePiece: Bool = false) throws -> Never {
        if ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1" {
            FileHandle.standardError.write(Data("timing: stopped \(insidePiece ? "inside a piece" : "between pieces"), \(cached.count) tokens in\n".utf8))
        }
        if let ctx { llama_memory_clear(llama_get_memory(ctx), true) }
        cached = []
        throw CancellationError()
    }

    private func tokenize(_ text: String) -> [llama_token] {
        let utf8 = Array(text.utf8CString)
        var out = [llama_token](repeating: 0, count: utf8.count + 8)
        // parse_special: the ChatML markers are single special tokens.
        var n = llama_tokenize(vocab, utf8, Int32(utf8.count - 1), &out, Int32(out.count), false, true)
        if n < 0 {
            out = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, utf8, Int32(utf8.count - 1), &out, Int32(out.count), false, true)
        }
        return Array(out.prefix(Int(max(n, 0))))
    }

    private func piece(_ t: llama_token) -> [UInt8] {
        var buf = [CChar](repeating: 0, count: 64)
        let n = llama_token_to_piece(vocab, t, &buf, Int32(buf.count), 0, false)
        guard n > 0 else { return [] }
        return buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }
    }

    /// The text so far, leaving out a character whose bytes haven't all arrived (a token can
    /// end partway through a Chinese character).
    static func completeUTF8(_ bytes: [UInt8]) -> String {
        var end = bytes.count
        var i = bytes.count - 1
        while i >= 0 && i >= bytes.count - 4 {
            let b = bytes[i]
            if b & 0xC0 == 0x80 { i -= 1; continue }           // continuation byte
            let need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1
            if bytes.count - i < need { end = i }
            break
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    /// A grammar for a JSON object of the given integer keys, in order: what Ollama's
    /// `format` schema asks for in LocalModel.chooseAllAsJSON.
    static func jsonGrammar(keys: [String]) -> String {
        let fields = keys.map { #""\"\#($0)\"" ws ":" ws num"# }.joined(separator: #" "," ws "#)
        return """
        root ::= "{" ws \(fields) ws "}"
        num ::= [0-9] [0-9]?
        ws ::= [ \\t\\n]{0,8}
        """
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "LongyanReader", code: 7, userInfo: [NSLocalizedDescriptionKey: "embedded model: " + message])
    }
}

/// Where the built-in model is in its life. Its queue is the only thing that moves it
/// (`EmbeddedModel.state`, `onStateChange`):
///
///     unloaded ── a load is asked for ──▶ loading ── ok ──▶ ready ◀── done ── busy(level)
///         ▲                                  │                │ ── a request ──▶ │
///         │                                  └─ fails ─▶ unloaded(.failed)
///         └── unloading ◀── the idle clock, memory pressure, quitting
///
/// A busy model is never let go: what would unload it runs on the queue, after the request.
package enum ModelState: Equatable, Sendable {
    case unloaded(Unloaded)
    case loading
    case ready
    case busy(JobLevel)
    case unloading

    package enum Unloaded: Equatable, Sendable {
        /// Not loaded yet in this run (or let go for a reason no reader needs: quitting, the
        /// GPU's choice changed).
        case never
        /// The idle clock let it go.
        case idle
        /// Memory pressure took it. Before `until`, only a request a reader asked for loads it.
        case pressure(until: Date)
        /// The last load failed: the file is damaged (`unloadable`), or there was no memory
        /// for it (`noMemory`; tried again a minute later).
        case failed(LocalModel.Problem)
    }

    package var isLoaded: Bool { self == .ready || self.isBusy }
    package var isBusy: Bool { if case .busy = self { true } else { false } }

    /// In a few words, for the checks' output.
    package var text: String {
        switch self {
        case .unloaded(.never): "not loaded"
        case .unloaded(.idle): "let go, idle"
        case .unloaded(.pressure): "let go, memory pressure"
        case .unloaded(.failed(let p)): "failed, \(p.rawValue)"
        case .loading: "loading"
        case .ready: "ready"
        case .busy(let level): "busy, \(level)"
        case .unloading: "unloading"
        }
    }
}

/// A thread-safe yes/no: stop a decode, or note that a reply was cut short.
/// What a request to the model is for: the instructions read in ahead of any card, work
/// started on a guess before a click, or work a reader asked for.
package enum JobLevel: Int, Comparable, Sendable {
    case priming, prepared, asked
    package static func < (a: JobLevel, b: JobLevel) -> Bool { a.rawValue < b.rawValue }
}

/// Carried by work started before a click (`CardWork`): the card that takes the work over
/// claims it, and its requests count as asked for from then on.
package final class JobTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    package init() {}
    /// The reader has asked for this work: for the model's idle clock that is a use now, even
    /// when the work itself finished before the click.
    package func claim() { lock.withLock { claimed = true }; EmbeddedModel.shared.readerAsked() }
    package var isClaimed: Bool { lock.withLock { claimed } }
}

/// The level of the requests the current task makes of the model. Task-local, so nothing
/// between a card and the model passes it along:
/// `ModelJob.$level.withValue(.prepared) { … }` around work started before a click.
package enum ModelJob {
    @TaskLocal package static var level: JobLevel = .asked
    @TaskLocal package static var ticket: JobTicket?
}

package final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    func clear() { lock.withLock { value = false } }
    var isSet: Bool { lock.withLock { value } }
}

/// The C library's free, for a string from strdup.
private func releaseCString(_ p: UnsafeMutablePointer<CChar>?) {
    #if canImport(Darwin)
    Darwin.free(p)
    #else
    free(p)
    #endif
}

#if os(Windows)
extension EmbeddedModel {
    nonisolated(unsafe) private static var backendLog = ""

    /// The logical processors of the CPU's cores; on a chip with performance and efficiency
    /// cores, of the performance ones.
    static func fastThreads() -> Int? {
        var length: DWORD = 0
        _ = GetLogicalProcessorInformationEx(RelationProcessorCore, nil, &length)
        guard length > 0 else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(length), alignment: 8)
        defer { buffer.deallocate() }
        guard GetLogicalProcessorInformationEx(RelationProcessorCore, buffer.assumingMemoryBound(to: SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX.self), &length) else { return nil }
        var cores: [(efficiency: UInt8, threads: Int)] = []
        var offset = 0
        while offset < Int(length) {
            let info = (buffer + offset).assumingMemoryBound(to: SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX.self)
            let mask = UInt64(info.pointee.Processor.GroupMask.Mask)
            cores.append((info.pointee.Processor.EfficiencyClass, max(1, mask.nonzeroBitCount)))
            offset += Int(info.pointee.Size)
        }
        guard let top = cores.map(\.efficiency).max() else { return nil }
        let n = cores.filter { $0.efficiency == top }.reduce(0) { $0 + $1.threads }
        return n > 0 ? n : nil
    }

    /// The CPU kernels are ggml-cpu-*.dll beside the app, one per kind of CPU (x64 and sse42 up
    /// to AVX-512 with VNNI). ggml loads the best one this CPU runs, so a laptop without AVX2
    /// gets the SSE 4.2 kernels instead of an illegal instruction. LONGYAN_CPU=sse42 (or another
    /// variant's name) loads that one instead, if this CPU can run it. LONGYAN_BACKEND_LOG=file
    /// adds a line there saying what was loaded.
    fileprivate static func loadCPUBackend() -> (loaded: Bool, features: Set<String>) {
        let env = ProcessInfo.processInfo.environment
        backendLog = ""
        llama_log_set({ _, text, _ in
            if let text { EmbeddedModel.backendLog += String(cString: text) }
        }, nil)
        if let v = env["LONGYAN_CPU"], !v.isEmpty,
           let dir = Bundle.main.executableURL?.deletingLastPathComponent() {
            _ = dir.appendingPathComponent("ggml-cpu-\(v).dll").withUnsafeFileSystemRepresentation { p in
                p.flatMap { ggml_backend_load($0) }
            }
        }
        if ggml_backend_reg_count() == 0 { ggml_backend_load_all() }
        llama_log_set(nil, nil)

        // The DLL ggml took, and the features it was built with.
        let from = backendLog.split(whereSeparator: \.isNewline)
            .first { $0.contains("loaded CPU backend from") }
            .map { String($0.split(separator: "\\").last ?? "") } ?? "none"
        var features: [String] = []
        if let reg = ggml_backend_reg_by_name("CPU"),
           let fn = ggml_backend_reg_get_proc_address(reg, "ggml_backend_get_features") {
            let get = unsafeBitCast(fn, to: ggml_backend_get_features_t.self)
            var f = get(reg)
            while let name = f?.pointee.name {
                features.append(String(cString: name)); f = f?.successor()
            }
        }
        let cpu = ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_CPU).flatMap { ggml_backend_dev_description($0) }
            .map { String(cString: $0) } ?? "?"
        let line = "llama.cpp CPU backend: \(from) (\(features.joined(separator: " "))) on \(cpu)\n"
        log(line)
        return (from != "none", Set(features))
    }

    /// A line for LONGYAN_BACKEND_LOG's file (and stderr with LONGYAN_TIMING=1).
    fileprivate static func log(_ line: String) {
        let env = ProcessInfo.processInfo.environment
        if env["LONGYAN_TIMING"] == "1" { FileHandle.standardError.write(Data(line.utf8)) }
        if let path = env["LONGYAN_BACKEND_LOG"], let h = FileHandle(forWritingAtPath: path) ?? {
            FileManager.default.createFile(atPath: path, contents: nil) ? FileHandle(forWritingAtPath: path) : nil
        }() {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile()
        }
    }

    // MARK: The GPU

    /// The GPU backends ship in the app's gpu folder (ggml-vulkan.dll on x64, ggml-opencl.dll on
    /// ARM64), out of the folder ggml_backend_load_all reads, so they load only when asked for:
    /// a missing or broken driver can't take the app down unless the self-test passed on it.
    package static var defaultGPUBackend: String {
        #if arch(arm64)
        return "opencl"
        #else
        return "vulkan"
        #endif
    }

    /// Set by the app from the self-test's choice: the backend and how many layers go on the GPU.
    /// nil: the CPU only. LONGYAN_GPU=0 keeps the CPU whatever this says; LONGYAN_GPU=1 uses the
    /// GPU without the test (LONGYAN_GPU_BACKEND, LONGYAN_GPU_LAYERS, default all layers).
    nonisolated(unsafe) package static var gpuChoice: (backend: String, layers: Int32)?
    /// Called with each GPU line for the app's log, and when the GPU failed in this process.
    nonisolated(unsafe) package static var onGPUNote: ((String) -> Void)?
    nonisolated(unsafe) package static var onGPUFailure: ((String) -> Void)?
    /// The GPU failed in this process: the CPU from now on.
    private static let gpuBroken = StopFlag()
    nonisolated(unsafe) private static var selfTesting = false
    nonisolated(unsafe) private static var gpuRegs: [String: OpaquePointer] = [:]
    nonisolated(unsafe) private static var gpuLoadLog: [String: String] = [:]

    /// Uses the GPU from the next load on (the model loaded now is let go). nil: the CPU.
    package func useGPU(_ choice: (backend: String, layers: Int32)?) {
        queue.async {
            let old = Self.gpuChoice
            Self.gpuChoice = choice
            if choice != nil { Self.gpuBroken.clear() }
            if old?.backend != choice?.backend || old?.layers != choice?.layers, self.ctx != nil { self.free() }
        }
    }

    /// The device to load the model on, and how many layers, or nil for the CPU.
    fileprivate static func gpuDevice() -> (device: OpaquePointer, layers: Int32, name: String)? {
        let env = ProcessInfo.processInfo.environment
        if env["LONGYAN_GPU"] == "0" || gpuBroken.isSet { return nil }
        var choice = gpuChoice
        if env["LONGYAN_GPU"] == "1", !selfTesting {
            choice = (env["LONGYAN_GPU_BACKEND"] ?? defaultGPUBackend, env["LONGYAN_GPU_LAYERS"].flatMap(Int32.init) ?? 99)
        }
        guard let choice else { return nil }
        switch device(choice.backend) {
        case .success(let d): return (d.device, choice.layers, d.name)
        case .failure(let why): gpuFailed(why.message); return nil
        }
    }

    struct GPUProblem: Error { let message: String }
    struct GPUDevice { let device: OpaquePointer; let name: String; let integrated: Bool }

    /// Loads gpu\ggml-<backend>.dll once and finds its device: a discrete GPU first, else an
    /// integrated one (llama.cpp's own order).
    fileprivate static func device(_ backend: String) -> Result<GPUDevice, GPUProblem> {
        // The CPU kernels first: they load only while no other backend is registered.
        _ = cpu
        let reg: OpaquePointer
        if let r = gpuRegs[backend] {
            reg = r
        } else {
            guard let dir = Bundle.main.executableURL?.deletingLastPathComponent() else { return .failure(GPUProblem(message: "no app folder")) }
            let file = dir.appendingPathComponent("gpu").appendingPathComponent("ggml-\(backend).dll")
            guard FileManager.default.fileExists(atPath: file.path) else { return .failure(GPUProblem(message: "no gpu\\ggml-\(backend).dll")) }
            backendLog = ""
            llama_log_set({ _, text, _ in
                if let text { EmbeddedModel.backendLog += String(cString: text) }
            }, nil)
            let loaded = file.withUnsafeFileSystemRepresentation { p in p.flatMap { ggml_backend_load($0) } }
            if ProcessInfo.processInfo.environment["LONGYAN_LLAMA_LOG"] == "1" { llama_log_set(nil, nil) } else { llama_log_set({ _, _, _ in }, nil) }
            let lines = backendLog.split(whereSeparator: \.isNewline).map(String.init)
                .filter { $0.contains("ggml_") || $0.contains("load") || $0.contains("Vulkan") || $0.contains("OpenCL") }
            gpuLoadLog[backend] = lines.prefix(12).joined(separator: " | ")
            guard let r = loaded else {
                return .failure(GPUProblem(message: "\(backend) didn't load (no driver?): " + (gpuLoadLog[backend] ?? "")))
            }
            gpuRegs[backend] = r
            reg = r
        }
        var integrated: GPUDevice?
        for i in 0..<ggml_backend_reg_dev_count(reg) {
            guard let dev = ggml_backend_reg_dev_get(reg, i) else { continue }
            let type = ggml_backend_dev_type(dev)
            let name = ggml_backend_dev_description(dev).map { String(cString: $0) } ?? "?"
            if type == GGML_BACKEND_DEVICE_TYPE_GPU { return .success(GPUDevice(device: dev, name: name, integrated: false)) }
            if type == GGML_BACKEND_DEVICE_TYPE_IGPU, integrated == nil { integrated = GPUDevice(device: dev, name: name, integrated: true) }
        }
        if let integrated { return .success(integrated) }
        return .failure(GPUProblem(message: "no \(backend) GPU on this PC" + ((gpuLoadLog[backend] ?? "").isEmpty ? "" : ": " + gpuLoadLog[backend]!)))
    }

    /// %LOCALAPPDATA%\LongyanReader\gpu-in-use, there while the app's model is on the GPU. Still
    /// there after a crash, so the app's next start blames the GPU and keeps the CPU.
    fileprivate static func markGPU(_ on: Bool) {
        guard !selfTesting, let base = ProcessInfo.processInfo.environment["LOCALAPPDATA"] else { return }
        let path = base + "\\LongyanReader\\gpu-in-use"
        if on { FileManager.default.createFile(atPath: path, contents: Data((gpuChoice?.backend ?? "gpu").utf8)) }
        else { try? FileManager.default.removeItem(atPath: path) }
    }

    fileprivate static func gpuNote(_ line: String) {
        log("gpu: " + line + "\n")
        onGPUNote?(line)
    }

    fileprivate static func gpuFailed(_ why: String) {
        gpuBroken.set()
        gpuNote("the CPU instead: " + why)
        onGPUFailure?(why)
    }

    /// A pick read from scratch (no kept states), timed. On the queue.
    private func timedPick(_ messages: [[String: String]], _ steps: [(text: String, count: Int)]) throws -> (numbers: [Int], confidence: [Double], ms: Double, tokens: Int) {
        snapshots = []; prefixes.removeAll(); cached = []
        if let ctx { llama_memory_clear(llama_get_memory(ctx), true) }
        let started = Date()
        let digits = (0...9).map { tokenize(String($0)) }
        guard digits.allSatisfy({ $0.count == 1 }), let first = steps.first else { throw Self.error("digits aren't single tokens") }
        let tokens = tokenize(Self.render(messages) + first.text)
        _ = try read(tokens)
        var pending: [llama_token] = []
        var numbers: [Int] = [], confidence: [Double] = []
        for (i, step) in steps.enumerated() {
            if i > 0 { try decode(pending + tokenize(step.text), startingAt: cached.count) }
            let (pick, rest) = try readNumber(upTo: step.count, digits: digits.map { $0[0] })
            pending = rest
            numbers.append(pick.number); confidence.append((pick.confidence * 1000).rounded() / 1000)
        }
        return (numbers, confidence, (Date().timeIntervalSince(started) * 1000).rounded(), tokens.count)
    }

    /// The GPU self-test, run in a process of its own (LongyanReader.exe --gpu-test) so a broken
    /// driver can only take that one down. The GPU's device first (none: done), then the pick on
    /// the CPU, then on the GPU twice (the
    /// first run builds the GPU's shaders); the GPU is kept only if it gives the same numbers and
    /// is faster. An integrated GPU shares the PC's memory: when the device has less free than
    /// the model needs, only as many layers as fit go on it; when a load fails, half as many.
    package static func gpuSelfTest(backend: String, messages: [[String: String]], steps: [(text: String, count: Int)]) -> [String: Any] {
        selfTesting = true
        let m = shared
        return m.queue.sync { () -> [String: Any] in
            var r: [String: Any] = ["backend": backend, "use": false]
            func finish(_ why: String, use: Bool = false) -> [String: Any] {
                m.free(); gpuChoice = nil
                r["use"] = use; r["why"] = why
                if let l = gpuLoadLog[backend], !l.isEmpty { r["log"] = l }
                return r
            }
            // The device first: on a PC without one, that's the whole test.
            let dev: GPUDevice
            switch device(backend) {
            case .success(let d): dev = d
            case .failure(let why): return finish(why.message)
            }
            r["device"] = dev.name; r["integrated"] = dev.integrated
            gpuChoice = nil
            do { try m.loadIfNeeded() } catch { return finish("the model didn't load on the CPU: \(error.localizedDescription)") }
            guard let model = m.model else { return finish("no model") }
            let layerCount = Int(llama_model_n_layer(model)) + 1   // and the output layer
            r["layerCount"] = layerCount
            let cpu: (numbers: [Int], confidence: [Double], ms: Double, tokens: Int)
            do { cpu = try m.timedPick(messages, steps) } catch { return finish("the pick failed on the CPU: \(error.localizedDescription)") }
            r["cpuMs"] = cpu.ms; r["cpuPicks"] = cpu.numbers; r["cpuConfidence"] = cpu.confidence; r["promptTokens"] = cpu.tokens
            m.free()

            var free = 0, total = 0
            ggml_backend_dev_memory(dev.device, &free, &total)
            r["freeMB"] = free >> 20; r["totalMB"] = total >> 20
            let fileBytes = (modelPath.flatMap { try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? Int }) ?? 0
            // Room for the context, the work buffers and the shaders beside the weights.
            let spare = 768 << 20
            var layers = layerCount
            if free > 0, fileBytes > 0, free < fileBytes + spare {
                layers = max(0, Int(Double(free - spare) / (Double(fileBytes) / Double(layerCount))))
            }
            if let l = ProcessInfo.processInfo.environment["LONGYAN_GPU_LAYERS"].flatMap(Int.init) { layers = min(l, layerCount) }
            if layers < max(1, layerCount / 4) && ProcessInfo.processInfo.environment["LONGYAN_GPU_LAYERS"] == nil {
                return finish("not enough GPU memory: \(free >> 20) MB free, the model is \(fileBytes >> 20) MB")
            }
            var tries = [layers]
            if layers / 2 >= max(1, layerCount / 4) { tries.append(layers / 2) }
            var why = ""
            for l in tries {
                gpuBroken.clear()
                gpuChoice = (backend, Int32(l))
                do { try m.loadIfNeeded() } catch { why = "the model didn't load on the GPU: \(error.localizedDescription)"; m.free(); continue }
                guard m.onGPU else { why = "the model didn't load on the GPU with \(l) layers"; m.free(); continue }
                r["layers"] = l
                do {
                    let first = try m.timedPick(messages, steps)
                    let gpu = try m.timedPick(messages, steps)
                    r["gpuFirstMs"] = first.ms; r["gpuMs"] = gpu.ms; r["gpuPicks"] = gpu.numbers; r["gpuConfidence"] = gpu.confidence
                    r["speedup"] = gpu.ms > 0 ? (cpu.ms / gpu.ms * 10).rounded() / 10 : 0
                    if gpu.numbers != cpu.numbers || first.numbers != cpu.numbers {
                        return finish("the GPU's answer differs from the CPU's (\(gpu.numbers) against \(cpu.numbers))")
                    }
                    if gpu.ms >= cpu.ms * 0.9 {
                        return finish(String(format: "the GPU is no faster (%.0f ms against %.0f ms on the CPU)", gpu.ms, cpu.ms))
                    }
                    return finish(String(format: "the same answer, %.1fx as fast", cpu.ms / max(gpu.ms, 1)), use: true)
                } catch {
                    why = "the pick failed on the GPU: \(error.localizedDescription)"
                    m.free()
                    if gpuBroken.isSet { continue }
                    break
                }
            }
            return finish(why.isEmpty ? "the GPU didn't work" : why)
        }
    }

    // MARK: Too slow for the model

    /// The CPU kernels, loaded once (a few DLLs, no model): what they say decides `tooSlow`.
    private static let cpu: (loaded: Bool, features: Set<String>) = {
        let c = EmbeddedModel.loadCPUBackend()
        #if arch(x86_64)
        let fast = c.features.contains("AVX2") && c.features.contains("FMA")
        if c.loaded { EmbeddedModel.log("too slow for the model by CPU features: \(fast ? "no" : "yes")\(EmbeddedModel.emulated ? " (x64 emulated on ARM64)" : "")\n") }
        #else
        if c.loaded { EmbeddedModel.log("too slow for the model: no (not x64, no CPU feature rule)\n") }
        #endif
        return c
    }()

    /// Set by the app from its settings ("allowSlowModel"): use the model however slow.
    /// LONGYAN_ALLOW_SLOW=1 does the same.
    nonisolated(unsafe) package static var allowSlow = false

    /// This x64 build runs under emulation on an ARM PC (Snapdragon): it gets the SSE 4.2
    /// kernels and is too slow, though the PC isn't. A native ARM64 build would be fast.
    package static let emulated: Bool = {
        var process: USHORT = 0, native: USHORT = 0
        guard IsWow64Process2(GetCurrentProcess(), &process, &native) else { return false }
        return native == 0xAA64   // IMAGE_FILE_MACHINE_ARM64
    }()

    /// Whether this PC is too slow for the model, so it isn't loaded at all and cards use
    /// dictionary order. On x64 it needs AVX2 and FMA. On the CI runner (4 cores), word cards
    /// took 15 to 17 s on the AVX2 kernels and 28 to 33 s on the AVX-only ones (prompts read at
    /// 28 and 13 tokens a second); on SSE 4.2, 1 token a second, so a card never settles.
    package static var tooSlow: Bool {
        if allowSlow || ProcessInfo.processInfo.environment["LONGYAN_ALLOW_SLOW"] == "1" { return false }
        #if arch(x86_64)
        return cpu.loaded && !(cpu.features.contains("AVX2") && cpu.features.contains("FMA"))
        #else
        // A native ARM64 build: its kernels are NEON, never AVX2, and it is fast enough.
        _ = cpu
        return false
        #endif
    }
}
#endif

#if !os(Windows)
extension EmbeddedModel {
    /// Only checked on Windows: every Mac the app runs on is fast enough.
    package static var tooSlow: Bool { false }
    package static var emulated: Bool { false }
}
#endif
