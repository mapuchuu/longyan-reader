import AppKit
import ApplicationServices
import LongyanCore
import SwiftUI

/// The Mac's side of the app's status (LongyanCore/AppStatus.swift): reads what only the Mac
/// knows (Accessibility, the download, the app in front) into StatusCenter.
@MainActor
enum StatusFeed {
    /// For the running app: keeps the status current as the download moves and as apps change.
    static func start() {
        ModelDownloader.shared.observe { refresh() }
        // "Can't read text in WeChat" is about the app in front: gone when another comes forward.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if case .unreadableApp = StatusCenter.shared.current.reading { StatusCenter.shared.set(reading: .ok) }
            }
        }
        refresh()
    }

    /// Reads Accessibility and the model again. Cheap: called whenever the menu opens. The
    /// dictionary's fact is set by whoever loads it.
    static func refresh() {
        var s = StatusCenter.shared.current
        if !AXIsProcessTrusted() { s.reading = .noAccessibility } else if s.reading == .noAccessibility { s.reading = .ok }
        let download: AppStatus.Download = switch ModelDownloader.shared.state {
            case .downloading(let p): .downloading(p)
            case .verifying: .verifying
            case .failed(let why): .failed(why)
            case .idle, .done: .idle
            }
        s.model = AppStatus.Model(.now(download: download))
        // The Mac's shortcut is fixed; `shortcut(registered:)` says whether it took.
        if s.shortcut == .ok("") { s.shortcut = .ok(shortcutKeys) }
        // LONGYAN_STATUS=<state> shows that state whatever is true (AppStatus.forcedName).
        if let name = AppStatus.forcedName, let f = AppStatus.forced(name, on: s) { s = f }
        StatusCenter.shared.set(s)
    }

    static let shortcutKeys = "⌃⌥L"

    /// Whether macOS took the lookup shortcut when the app asked for it at launch.
    static func shortcut(registered: Bool) {
        StatusCenter.shared.set(shortcut: registered ? .ok(shortcutKeys) : .taken(shortcutKeys))
    }

    /// LONGYAN_NO_APPLE=1: as on macOS 15, where Apple's model and translator can't run. For
    /// looking at those cards, lines and windows on a newer Mac; nothing sets it for a reader.
    nonisolated static func emulateOldMacIfAsked() {
        guard ProcessInfo.processInfo.environment["LONGYAN_NO_APPLE"] == "1" else { return }
        struct NoPicker: SystemSensePicker {
            var isAvailable: Bool { false }
            var unavailableReason: String { "needs macOS 26" }
            func choose(passage: String, word: String, senses: [Sense]) async throws -> SenseChoice { throw CancellationError() }
            func reconsider(_ choice: SenseChoice, context: WordInContext, senses: [Sense]) async -> SenseChoice { choice }
        }
        struct NoTranslator: SystemTranslator {
            func translate(_ text: String) async throws -> String {
                throw NSError(domain: "LongyanReader", code: 8, userInfo: [NSLocalizedDescriptionKey: "Apple's translator needs macOS 26"])
            }
        }
        Platform.sensePicker = NoPicker()
        Platform.translator = NoTranslator()
    }

    /// The app in front wouldn't say what was selected and copying found nothing either.
    static func couldNotRead(_ app: NSRunningApplication?) {
        guard AXIsProcessTrusted(), let app, app != NSRunningApplication.current else { return }
        StatusCenter.shared.set(reading: .unreadableApp(app.localizedName ?? ""))
    }
}

// MARK: The menu as text and as a picture (--menu, --render-menu)

/// The menu bar menu's own items, read from the real NSMenu: for checking its lines in each
/// state without opening it. The picture is drawn here from those items; it is not a
/// screenshot of the menu AppKit draws.
@MainActor
enum MenuListing {
    struct Row: Identifiable {
        let id: Int
        var title = "", keys = ""
        var separator = false, enabled = true, ticked = false, submenu = false
    }

    static func rows(_ menu: NSMenu) -> [Row] {
        menu.items.enumerated().map { i, item in
            if item.isSeparatorItem { return Row(id: i, separator: true) }
            // An item with no action is greyed when the menu shows (the menu enables by target).
            return Row(id: i, title: item.title, keys: item.keyEquivalent.isEmpty ? "" : "⌘" + item.keyEquivalent.uppercased(),
                       enabled: item.hasSubmenu || (item.action != nil && item.isEnabled), ticked: item.state == .on, submenu: item.hasSubmenu)
        }
    }

    /// One line per item: "  " then the title; greyed lines in (parentheses), "---" for a rule.
    static func text(_ menu: NSMenu) -> String {
        rows(menu).map { r in
            if r.separator { return "---" }
            let title = r.enabled ? r.title : "(\(r.title))"
            return (r.ticked ? "✓ " : "  ") + title + (r.submenu ? " ▸" : "") + (r.keys.isEmpty ? "" : "  \(r.keys)")
        }.joined(separator: "\n")
    }

    struct Picture: View {
        let rows: [Row]
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { r in
                    if r.separator {
                        Divider().padding(.horizontal, 10).padding(.vertical, 5)
                    } else {
                        HStack(spacing: 0) {
                            Text(r.ticked ? "✓" : "").font(.system(size: 12, weight: .semibold)).frame(width: 18, alignment: .center)
                            Text(r.title).font(.system(size: 13))
                            Spacer(minLength: 28)
                            Text(r.submenu ? "›" : r.keys).font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        .foregroundStyle(r.enabled ? Color.primary : Color.secondary.opacity(0.7))
                        .padding(.leading, 4).padding(.trailing, 12).frame(height: 22)
                    }
                }
            }
            .padding(.vertical, 5)
            .fixedSize()
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.15)))
        }
    }
}
