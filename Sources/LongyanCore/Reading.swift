import Foundation

/// Where a selection's text came from: what asked for it, which source found it, how much
/// text came with it, and every source tried on the way. Filled in by the platform's readers;
/// the card's word-only line and the trace read it.
package struct ReadOrigin: Sendable, Codable, Equatable {
    package enum Trigger: String, Sendable, Codable { case eye, hotkey, pointer, service, partOf }
    package enum Source: String, Sendable, Codable, CaseIterable {
        case focused        // Accessibility, from the focused element
        case pointed        // Accessibility, from the element under the mouse-up point
        case window         // Accessibility, a web area found by searching the window
        case climb          // Chromium: text of an ancestor block, not the marker "paragraph"
        case pdf            // Preview through PDFKit
        case selectedOnly   // the selected text and nothing else
        case pointer        // word under the pointer, nothing selected
        case cell           // a spreadsheet cell
        case service        // Services menu
        case clipboard      // ⌘C / Ctrl+C and put back
    }
    /// How much text came with the selection.
    package enum Context: String, Sendable, Codable {
        case block          // a paragraph or element text; the selection is inside it
        case whole          // the block was read and the selection is all of it (a one-word message)
        case none           // the app gave the selection only
    }
    package var trigger: Trigger
    package var source: Source
    package var context: Context
    package var steps: [ReadStep]     // every source tried, in order
    package var tries: Int            // 1, or 2 after a retry
    package var readMs: Int
    /// The app the text was read in, as the reader names it.
    package var app: String?
    /// What the text turned out to be once cleaned (`TextNormalizer`). `LookupPlan` sets these,
    /// so every card opened from the plan can say the text is Japanese or Cantonese; readers
    /// leave them as they are.
    package var kind: TextKind = .mandarin
    package var inTitleMarks = false

    /// Without `steps`: the one step that found the text.
    package init(trigger: Trigger = .eye, source: Source, context: Context, steps: [ReadStep]? = nil,
                 tries: Int = 1, readMs: Int = 0, app: String? = nil, kind: TextKind = .mandarin) {
        self.trigger = trigger; self.source = source; self.context = context; self.kind = kind
        self.steps = steps ?? [ReadStep(source: source, miss: nil)]
        self.tries = tries; self.readMs = readMs; self.app = app
    }

    /// With only a source: the context that source usually gives.
    package init(trigger: Trigger = .eye, source: Source, app: String? = nil) {
        self.init(trigger: trigger, source: source, context: Self.usualContext(of: source), app: app)
    }

    /// The selection only when copied, handed over by Services, or read as selected text
    /// alone; a block of text otherwise.
    package static func usualContext(of source: Source) -> Context {
        [.clipboard, .service, .selectedOnly].contains(source) ? .none : .block
    }
}

package struct ReadStep: Sendable, Codable, Equatable {
    package var source: ReadOrigin.Source
    package var miss: ReadMiss?       // nil: this source found the text

    package init(source: ReadOrigin.Source, miss: ReadMiss?) { self.source = source; self.miss = miss }
}

/// Why a source passed. A closed list: these are what the trace stores, so no free text.
package enum ReadMiss: String, Sendable, Codable, CaseIterable {
    case notTrusted, noFocus, noElement, notText, password, terminal
    case noSelection        // the element has no selection attribute
    case emptySelection     // it has one and nothing is selected
    case noRange, rangeOutside, noDocument, notFound
    case noTree, timeout, busy
    case overBudget         // not asked: the pass had used its calls or its time, though the app answered
    case notNear, offScreen
    case copyUnsafe, copiedNothing, copiedNotText
    case notWanted          // Services: the selection there is not the text handed over

    /// Worth one more try a moment later.
    package var retryable: Bool { [.noFocus, .noTree, .timeout, .busy, .noRange].contains(self) }
}
