import Foundation

/// What to do about a selection no reader could read: whether to offer the eye for it, and
/// whether the copy fallback may send ⌘C. Decided here from what the platform's reader found
/// (the focused element's role, the roles at the point, the app), so it is one rule with a test
/// on recorded roles (EyePolicyCheck.swift, at the top of the read check).
///
/// The roles are the Mac's Accessibility names. The Windows app still has its own list
/// (Chip.cs `MayBeText`, ForegroundApp.cs `CopyWorks`).
package enum EyePolicy {
    /// Roles that hold things other than text (files, rows, controls). A drag there selects
    /// those, so an unreadable "selection" with the focus in one isn't text worth offering to
    /// look up, whatever is under the pointer: ⌘C there copies files.
    package static let notTextRoles: Set<String> = [
        "AXList", "AXOutline", "AXBrowser", "AXImage", "AXButton", "AXCheckBox",
        "AXRadioButton", "AXSlider", "AXScrollBar", "AXSplitter", "AXToolbar",
        "AXMenu", "AXMenuBar", "AXMenuItem", "AXPopUpButton", "AXTabGroup",
        "AXWindow", "AXDockItem", "AXColumn", "AXRow",
    ]
    /// Roles that hold text a reader could select.
    package static let textRoles: Set<String> = ["AXStaticText", "AXTextArea", "AXTextField", "AXHeading", "AXLink"]
    package static let webArea = "AXWebArea"
    /// How many elements at the point are asked for their role: the one under it and its
    /// parents. (Notion's page is nine above its text; Preview's window ten above a PDF's.)
    package static let pointedLevels = 12

    /// What is at the point, from the roles of the element there and its parents, nearest first.
    package struct Pointed: Equatable, Sendable {
        /// The nearest role that holds text, else the element's own. Nil: nothing was there.
        package var role: String?
        /// A web page is among them.
        package var inWebArea: Bool

        package init(roles: [String]) {
            role = roles.first(where: EyePolicy.textRoles.contains) ?? roles.first
            inWebArea = roles.contains(EyePolicy.webArea)
        }
    }

    /// Whether this role at the point settles it, so its parents needn't be asked.
    package static func isSign(_ role: String) -> Bool { textRoles.contains(role) || role == webArea }

    /// The focus alone says no: it is in a list of files, a row, a control, a window.
    package static func ruledOut(byFocus role: String?) -> Bool { role.map(notTextRoles.contains) ?? false }

    /// Whether to offer the eye when nothing could be read. Only on a sign of text: the
    /// element under the point holds text or sits in a web page, or this app has given Chinese
    /// by copying before. With no focused element and nothing under the point there is no
    /// sign at all (the shortcut still works). When only the point gave nothing, the focus
    /// stands in for it.
    package static func offer(focusedRole: String?, pointedRole: String?, inWebArea: Bool, appGaveChineseByCopy: Bool) -> Bool {
        if focusedRole == nil, pointedRole == nil { return false }
        if ruledOut(byFocus: focusedRole) { return false }
        if appGaveChineseByCopy || inWebArea { return true }
        return (pointedRole ?? focusedRole).map(isSign) ?? false
    }

    /// Apps that show no text to Accessibility and give it only by copying (report 07), so a
    /// selection there is offered the eye from the first one, before copying has given
    /// Chinese there. A fixed list, apart from the apps learned by copying (Chip.swift), which
    /// follow the history setting. Anki's identifier was read from its Info.plist on the build
    /// Mac. The others weren't installed there and are the identifiers these apps publish; a
    /// wrong one matches nothing, and a right one only brings back what 1.1 did everywhere
    /// (the eye after any selection). To check on a Mac that has them.
    package static let copyOnlyApps: Set<String> = [
        "net.ankiweb.anki",
        "com.tencent.xinWeChat",                       // WeChat
        "ru.keepcoder.Telegram", "org.telegram.desktop",
        "com.amazon.Lassen", "com.amazon.Kindle",      // Kindle, new and classic
        "jp.naver.line.mac",                           // LINE
    ]

    /// Whether `appID` gives its text by copying: a known copy-only app, or one where copying
    /// has given Chinese before (`learned`). The copy guard (`copyAllowed`) still comes first.
    package static func givesTextByCopying(_ appID: String?, learned: [String]) -> Bool {
        guard let appID else { return false }
        return copyOnlyApps.contains(appID) || learned.contains(appID)
    }

    // MARK: The copy fallback

    /// Apps that pass keys on to another computer: ⌘C typed there is Ctrl+C in the guest,
    /// which stops a program in its terminal. By the start of the bundle identifier.
    package static let passesKeysOn = [
        "com.parallels.", "com.vmware.", "com.utmapp.", "org.virtualbox.", "com.microsoft.rdc", "com.apple.ScreenSharing",
        "com.realvnc.", "com.teamviewer.", "com.citrix.", "com.nomachine.", "com.anydesk.", "com.philandro.anydesk",
    ]
    /// Games that name no category (Roblox), by the start of the bundle identifier.
    package static let uncategorisedGames = ["com.roblox."]
    /// A game engine among the app's frameworks.
    package static let gameFrameworks: Set<String> = ["UnityPlayer.dylib", "UnityFramework.framework"]

    /// Whether ⌘C may be sent to this app: not where it isn't "copy". In a game it is the C
    /// key (and whatever ⌘ does there); a virtual machine or a remote desktop passes it on.
    /// `category` is the app's LSApplicationCategoryType, `frameworks` the names in its
    /// Frameworks folder. An app nothing is known about may be sent it, as before.
    package static func copyAllowed(appID: String?, category: String?, frameworks: [String]) -> Bool {
        if let appID, (passesKeysOn + uncategorisedGames).contains(where: appID.hasPrefix) { return false }
        if let category, category.hasSuffix("games") { return false }   // "public.app-category.games", ".board-games", …
        return !frameworks.contains(where: gameFrameworks.contains)
    }
}
