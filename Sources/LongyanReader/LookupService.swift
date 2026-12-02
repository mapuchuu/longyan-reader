import AppKit

/// "Look Up in Longyan" in the right-click menu: a macOS service (NSServices in the Info.plist
/// that scripts/build-app.sh writes). The app that owns the text hands it over, so this works
/// without Accessibility and without the ⌘C fallback; AppDelegate.serviceLookUp still asks
/// Accessibility for the sentence around it.
final class LookupService: NSObject {
    /// NSPortName in the Info.plist that scripts/build-app.sh writes: the two must match.
    static let portName = NSServiceProviderName("LongyanReader")
    var onText: (String) -> Void = { _ in }

    /// Named by NSMessage in the Info.plist. AppKit calls it on the main thread.
    @objc func lookUp(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string), !text.isEmpty else {
            error.pointee = "No text was selected" as NSString
            return
        }
        // The app waits for this call to return and can't answer Accessibility until it does,
        // so the sentence around the text is read just after, once it's free again.
        let onText = onText
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { onText(text) }
    }
}
