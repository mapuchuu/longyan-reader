import Foundation
#if os(Windows)
import WinSDK
#endif

/// A saved state of the model: what it holds after reading `tokens`. In pages of its own that
/// go straight back to the system when it's dropped. (In Swift arrays, freed 58 MB blocks
/// stayed with the process: 4 kept states grew to ~700 MB.)
final class SavedState {
    let tokens: [Int32]
    let count: Int
    let bytes: UnsafeMutableRawPointer
    init?(tokens: [Int32], count: Int) {
        #if os(Windows)
        guard let p = VirtualAlloc(nil, SIZE_T(count), DWORD(MEM_COMMIT | MEM_RESERVE), DWORD(PAGE_READWRITE)) else { return nil }
        #else
        guard let p = mmap(nil, count, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), p != MAP_FAILED else { return nil }
        #endif
        self.tokens = tokens; self.count = count; bytes = p
    }
    #if os(Windows)
    deinit { VirtualFree(bytes, 0, DWORD(MEM_RELEASE)) }
    #else
    deinit { munmap(bytes, count) }
    #endif
}

/// The kept states of prompt starts that don't change from one lookup to the next: each kind
/// of request's instructions (its system turn), and a translation's instructions with its
/// worked examples. A prompt starts from the longest one it begins with; when that is shorter
/// than the prompt's own fixed start, the model reads on to there and that state is kept too.
/// (Before, a kept system turn hid the longer start behind it: where the instructions were
/// read in ahead, every translation inside a sentence read its two worked examples again.)
///
/// Only the model's queue touches a store. It decides nothing about the model: what to keep,
/// and how many, is the caller's (ModelPolicy's `prefixMin`, `keptPrefixes`).
package struct PrefixStore {
    private struct Entry { let state: SavedState; let pinned: Bool }
    /// Least recently used first.
    private var kept: [Entry] = []

    var count: Int { kept.count }
    var bytes: Int { kept.reduce(0) { $0 + $1.state.count } }
    /// The kept starts' lengths in tokens, least recently used first; a pinned one ends in "p".
    var summary: String { kept.map { "\($0.state.tokens.count)\($0.pinned ? "p" : "")" }.joined(separator: " ") }

    func holds(_ tokens: [Int32]) -> Bool { kept.contains { $0.state.tokens == tokens } }

    /// The longest kept start that `body` begins with and that is no longer than `cut`.
    func longest(in body: [Int32], upTo cut: Int) -> SavedState? {
        kept.filter { $0.state.tokens.count <= cut && body.starts(with: $0.state.tokens) }
            .max { $0.state.tokens.count < $1.state.tokens.count }?.state
    }

    /// A kept start was read from: it is now the most recently used.
    mutating func used(_ state: SavedState) {
        guard let i = kept.firstIndex(where: { $0.state === state }) else { return }
        kept.append(kept.remove(at: i))
    }

    /// Keeps a start, as the most recently used. Over `limit`, the least recently used start
    /// that isn't pinned goes; when the rest are all pinned, the least recently used of those.
    /// Pinned are the instructions alone: every request of their kind starts from them.
    mutating func keep(_ state: SavedState, pinned: Bool, limit: Int) {
        var pinned = pinned
        if let i = kept.firstIndex(where: { $0.state.tokens == state.tokens }) { pinned = pinned || kept.remove(at: i).pinned }
        kept.append(Entry(state: state, pinned: pinned))
        while kept.count > max(limit, 0) {
            let older = kept.indices.dropLast()
            kept.remove(at: older.first { !kept[$0].pinned } ?? 0)
        }
    }

    mutating func removeAll() { kept = [] }
}

extension PrefixStore {
    /// The store's rules on made-up starts, with no model: what failed, as lines (none: all held).
    /// For `--prefix-check`.
    package static func check() -> [String] {
        var failed: [String] = []
        func expect(_ what: String, _ ok: Bool) { if !ok { failed.append(what) } }
        func state(_ tokens: [Int32]) -> SavedState { SavedState(tokens: tokens, count: 1)! }
        let system: [Int32] = [1, 2, 3], examples: [Int32] = [1, 2, 3, 4, 5, 6], other: [Int32] = [9, 8, 7]
        let prompt = examples + [20, 21]

        var s = PrefixStore()
        expect("an empty store has no start", s.longest(in: prompt, upTo: 6) == nil)
        s.keep(state(system), pinned: true, limit: 3)
        expect("a kept system turn is found", s.longest(in: prompt, upTo: 6)?.tokens == system)
        expect("a start longer than the cut isn't used", s.longest(in: prompt, upTo: 2) == nil)
        expect("a start the prompt doesn't begin with isn't used", s.longest(in: other + [20], upTo: 3) == nil)
        // The fix: the longer start is kept beside the shorter one, and found from then on.
        s.keep(state(examples), pinned: false, limit: 3)
        expect("the longer start is found once kept", s.longest(in: prompt, upTo: 6)?.tokens == examples)
        expect("the shorter start still serves a prompt cut there", s.longest(in: prompt, upTo: 3)?.tokens == system)
        s.keep(state(other), pinned: true, limit: 3)
        expect("three are kept", s.summary == "3p 6 3p")
        // Over the limit: the one that isn't pinned goes, though a pinned one is older.
        s.keep(state([5, 5, 5, 5]), pinned: false, limit: 3)
        expect("the unpinned start goes first", s.summary == "3p 3p 4" && !s.holds(examples))
        // All the others pinned: the least recently used of them goes.
        if let found = s.longest(in: system + [20], upTo: 3) { s.used(found) }
        expect("a use moves a start to the end", s.summary == "3p 4 3p" && s.longest(in: system, upTo: 3)?.tokens == system)
        s.keep(state([6, 6]), pinned: true, limit: 3)
        expect("then the unpinned again", s.summary == "3p 3p 2p" && s.holds(other) && s.holds(system))
        s.keep(state([7, 7, 7, 7, 7]), pinned: true, limit: 3)
        expect("all pinned: the least recently used goes", s.summary == "3p 2p 5p" && !s.holds(other))
        // The same start kept again replaces the old state and stays pinned.
        s.keep(state(system), pinned: false, limit: 3)
        expect("a start kept twice is held once, still pinned", s.summary == "2p 5p 3p")
        s.keep(state([4]), pinned: false, limit: 0)
        expect("a limit of none keeps none", s.count == 0)
        s.keep(state(system), pinned: true, limit: 1); s.removeAll()
        expect("removeAll empties it", s.count == 0 && s.bytes == 0)
        return failed
    }
}
