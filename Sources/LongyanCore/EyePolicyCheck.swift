import Foundation

/// The eye policy's test (`EyePolicy`), printed at the top of the read check
/// (`LongyanReader --read-check`) after the block chooser's. No Accessibility needed.
///
/// Recorded: the focused roles are the ones the lookup log holds for reads that found nothing
/// (FaceTime, Maps, Preview with a picture, Screenshot, Wi-Fi, Discord, Chrome, Books), and
/// the roles at a point were read from the windows open on the build Mac on 2026-12-02 (Notes,
/// Notion, Preview with a PDF, QuickTime Player, System Settings, Finder, Terminal). Where a
/// case says "assumed", that half was not recorded: the app wasn't running or isn't installed.
/// The apps' identifiers and categories are from their own Info.plist.
package enum EyePolicyCheck {
    package static func run() -> (report: [String], failures: Int) {
        var report: [String] = [], failures = 0
        func say(_ ok: Bool, _ what: String, _ got: String) {
            report.append((ok ? "ok    " : "FAIL  ") + what + (ok ? "" : " (got \(got))"))
            if !ok { failures += 1 }
        }
        /// `pointed`: the roles at the point, nearest first; empty when nothing was there.
        func eye(_ want: Bool, focused: String?, pointed: [String], copied: Bool = false, _ what: String) {
            let at = EyePolicy.Pointed(roles: pointed)
            let got = EyePolicy.offer(focusedRole: focused, pointedRole: at.role, inWebArea: at.inWebArea, appGaveChineseByCopy: copied)
            say(got == want, (want ? "eye     " : "no eye  ") + what, got ? "eye" : "no eye")
        }
        let window = ["AXWindow", "AXApplication"]

        // The focus rules text out: no eye. Anything else gets one, as in 1.1 (a drag on a map or
        // a picture too: nothing is loaded for it).
        eye(false, focused: "AXWindow", pointed: window, "Finder, a drag in a window: the focus is the window")
        eye(false, focused: "AXOutline", pointed: ["AXGroup", "AXSplitGroup", "AXGroup"] + window, "System Settings: the focus is the sidebar's list")
        eye(false, focused: "AXList", pointed: ["AXStaticText", "AXGroup", "AXList"] + window, "a list of files, the pointer on a name (assumed): the focus says files")
        eye(true, focused: "AXGroup", pointed: ["AXGroup", "AXGroup"] + window, "Maps: a drag on the map (the point's roles assumed)")
        eye(true, focused: "AXGroup", pointed: ["AXGroup"] + window, "FaceTime (the point's roles assumed)")
        eye(true, focused: "AXScrollArea", pointed: ["AXScrollArea"] + window, "QuickTime Player: a drag on the picture")
        eye(true, focused: "AXScrollArea", pointed: ["AXImage", "AXScrollArea"] + window, "Preview with a picture, and Screenshot (the point's roles assumed)")
        eye(false, focused: "AXWindow", pointed: ["AXStaticText"] + window, "Wi-Fi's window, the pointer on a label: the focus is the window")
        eye(true, focused: nil, pointed: [], "no focused element and nothing under the point (Spotify with no page tree)")
        eye(true, focused: nil, pointed: ["AXMenuBar", "AXApplication"], "no focused element, the pointer on the menu bar")
        eye(false, focused: "AXButton", pointed: ["AXButton", "AXGroup", "AXWebArea"], "the focus on a button in a web page (Discord)")

        // A sign of text at the point.
        eye(true, focused: nil, pointed: ["AXTextArea", "AXWebArea", "AXScrollArea", "AXGroup"], "Notes, no focused element: text in a web area")
        eye(true, focused: nil, pointed: ["AXTabGroup", "AXGroup", "AXGroup", "AXGroup", "AXGroup", "AXGroup", "AXGroup", "AXTextArea", "AXGroup"],
            "Notion, no focused element: a text area seven levels up")
        eye(true, focused: nil, pointed: ["AXGroup", "AXGroup", "AXGroup", "AXWebArea", "AXScrollArea"], "Notion, the pointer on a wrapper in the page")
        eye(true, focused: "AXGroup", pointed: ["AXStaticText", "AXGroup", "AXGroup", "AXGroup", "AXGroup", "AXPage", "AXGroup", "AXScrollArea"], "Preview with a PDF: text on the page")
        eye(true, focused: "AXGroup", pointed: ["AXStaticText", "AXGroup", "AXWebArea", "AXGroup"], "Books: the focus is a group above the page (the point's roles assumed)")
        eye(true, focused: "AXGroup", pointed: ["AXStaticText", "AXGroup", "AXGroup", "AXWebArea"], "Discord, the focus on a group: text in the page")
        eye(true, focused: nil, pointed: ["AXStaticText", "AXGroup", "AXWebArea"], "Chrome with no focused element: text in the page")
        eye(true, focused: "AXTextArea", pointed: ["AXTextArea", "AXScrollArea", "AXSplitGroup"] + window, "a text view that won't say what is selected")

        // Nothing at the point (the question failed): the focus stands in.
        eye(true, focused: "AXTextArea", pointed: [], "nothing at the point, the focus in a text area")
        eye(true, focused: "AXWebArea", pointed: [], "nothing at the point, the focus on a web page")
        eye(true, focused: "AXGroup", pointed: [], "nothing at the point, the focus on a group")

        // An app with no text roles at all, read only by copying (WeChat-like; assumed: not installed).
        eye(true, focused: "AXGroup", pointed: ["AXGroup", "AXGroup"] + window, "an app with no text roles, before copying ever gave Chinese there")
        eye(true, focused: "AXGroup", pointed: ["AXGroup", "AXGroup"] + window, copied: true, "the same app once copying has given Chinese there")
        eye(true, focused: "AXUnknown", pointed: [], copied: true, "the same, nothing at the point")
        eye(false, focused: "AXList", pointed: ["AXGroup"] + window, copied: true, "the same app, the focus in its list of chats")
        eye(true, focused: nil, pointed: [], copied: true, "the same app, no focused element and nothing at the point")

        // Apps known to give text only by copying (report 07; review 23, finding 3): the eye
        // from the first selection, with nothing learned and history off. Others still learn.
        let anki = EyePolicy.givesTextByCopying("net.ankiweb.anki", learned: [])
        eye(true, focused: "AXGroup", pointed: ["AXGroup", "AXGroup"] + window, copied: anki, "Anki, before copying ever gave Chinese there (a known copy-only app)")
        say(!EyePolicy.givesTextByCopying("com.example.reader", learned: []) && EyePolicy.givesTextByCopying("com.example.reader", learned: ["com.example.reader"])
            && !EyePolicy.givesTextByCopying(nil, learned: []), "an app not on the list gives text by copying only once it has", "")
        let refused = EyePolicy.copyOnlyApps.filter { !EyePolicy.copyAllowed(appID: $0, category: nil, frameworks: []) }
        say(refused.isEmpty, "every known copy-only app may be sent ⌘C (the copy guard isn't bypassed: it is asked first)", refused.sorted().joined(separator: " "))

        // The roles at a point, reduced.
        let deep = EyePolicy.Pointed(roles: ["AXTabGroup", "AXGroup", "AXTextArea", "AXGroup", "AXWebArea"])
        say(deep.role == "AXTextArea" && deep.inWebArea, "the roles at a point: the nearest that holds text, and whether a web page is among them", "\(deep)")
        let none = EyePolicy.Pointed(roles: [])
        say(none.role == nil && !none.inWebArea, "no roles: nothing there", "\(none)")
        say(EyePolicy.isSign("AXStaticText") && EyePolicy.isSign("AXWebArea") && !EyePolicy.isSign("AXGroup"), "text and a web page end the walk up; a group doesn't", "")

        // Where ⌘C may be sent.
        func copy(_ want: Bool, _ id: String?, category: String? = nil, frameworks: [String] = [], _ what: String) {
            let got = EyePolicy.copyAllowed(appID: id, category: category, frameworks: frameworks)
            say(got == want, (want ? "⌘C      " : "no ⌘C   ") + what, got ? "allowed" : "refused")
        }
        copy(true, "com.tencent.xinWeChat", category: "public.app-category.social-networking", "WeChat")
        copy(true, "com.apple.Preview", category: "public.app-category.productivity", "Preview")
        copy(true, "com.apple.Maps", category: "public.app-category.travel", "Maps (no eye there; the shortcut may still copy)")
        copy(true, "com.valvesoftware.steam", "Steam's own window (a web page)")
        copy(true, nil, "an app with no bundle identifier")
        copy(false, "com.parallels.vm", "a Parallels virtual machine's window")
        copy(false, "com.parallels.winapp.4c56.7f15", "a Windows app shown by Parallels")
        copy(false, "com.parallels.desktop.console", category: "public.app-category.business", "Parallels Desktop")
        copy(false, "com.utmapp.UTM", "UTM")
        copy(false, "com.microsoft.rdc.macos", "a remote desktop")
        copy(false, "com.pocketpair.palworld.mac", category: "public.app-category.games", "a game, by its category")
        copy(false, "com.apple.Chess", category: "public.app-category.board-games", "a board game, by its category")
        copy(false, "com.roblox.RobloxPlayer", "Roblox, which names no category")
        copy(false, "com.example.game", frameworks: ["UnityPlayer.dylib", "libmonobdwgc-2.0.dylib"], "a Unity game with no category")
        return (report, failures)
    }
}
