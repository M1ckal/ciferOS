import AppKit
import Carbon

extension NSEvent {
    /// Whether this key stands for this letter or digit. Greek or Russian keyboards write Latin letters only while Command
    /// is held, and French ones write digits only with Shift.
    func means(_ key: String) -> Bool {
        if let c = characters(byApplyingModifiers: .command)?.lowercased(), c.wholeMatch(of: #/[a-z0-9]/#) != nil { return c == key }
        return characters(byApplyingModifiers: .shift)?.lowercased() == key || charactersIgnoringModifiers?.lowercased() == key
    }
}

/// The desktop uses the same keyboard as the Mac it runs on.
enum Keyboard {
    /// Apple's European keyboards have one key more, and two that report each other's names.
    static var isEuropean: Bool { Dev.keys?.european ?? (KBGetLayoutType(Int16(LMGetKbdType())) == OSType(kKeyboardISO)) }

    static var current: String {
        if let k = Dev.keys?.layout { return k }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "us,mac" }
        let id = (Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String).replacingOccurrences(of: "com.apple.keylayout.", with: "")
        return layouts[id] ?? "us,mac"
    }
    private static let layouts = [
        "ABC": "us,mac", "US": "us,mac", "USInternational-PC": "us,intl", "British": "gb,mac", "British-PC": "gb,", "Irish": "ie,", "Australian": "us,mac",
        "French": "fr,mac", "French-numerical": "fr,mac", "French-PC": "fr,", "ABC-AZERTY": "fr,mac", "CanadianFrench-CSA": "ca,multix", "Canadian-CSA": "ca,multix",
        "SwissFrench": "ch,fr_mac", "SwissGerman": "ch,de_mac", "Belgian": "be,", "German": "de,mac", "German-DIN-2137": "de,mac", "Austrian": "at,mac", "ABC-QWERTZ": "de,mac",
        "Spanish": "es,", "Spanish-ISO": "es,", "LatinAmerican": "latam,", "Italian": "it,mac", "Italian-Pro": "it,mac", "Portuguese": "pt,mac", "Brazilian": "br,",
        "Brazilian-ABNT2": "br,", "Brazilian-Pro": "br,", "Dutch": "nl,mac", "Danish": "dk,mac", "Norwegian": "no,mac", "Swedish": "se,mac", "Swedish-Pro": "se,mac", "Finnish": "fi,mac",
        "Dvorak": "us,dvorak-mac", "Colemak": "us,colemak", "Polish": "pl,", "PolishPro": "pl,", "Turkish-Standard": "tr,", "Turkish-QWERTY-PC": "tr,", "Russian": "ru,mac", "RussianWin": "ru,",
        "Ukrainian": "ua,", "Greek": "gr,", "Hebrew": "il,", "Arabic": "ara,mac", "Arabic-AZERTY": "ara,mac", "ArabicPC": "ara,",
    ]
}
