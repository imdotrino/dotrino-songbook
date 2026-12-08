import DotrinoNative
import DotrinoNativeUI
import SwiftUI

@main
struct SongbookApp: App {
    init() {
        // Before any key or store: the phone's Dotrino apps share keychain and files
        // (dotrino-native/docs/DISENO.md §2.1). Without the groups it stops here, instead of
        // silently becoming another device.
        do { try SharedStorage.share(keychainAccessGroup: "P7G853375S.com.dotrino.shared", appGroup: "group.com.dotrino") }
        catch { fatalError("shared storage: \(error)") }
        DotrinoPalette.use(.coolAndCozy)
    }

    var body: some Scene { WindowGroup { RootView() } }
}

/// «Cool & Cozy» (@dotrino/theme), the same as the PWA.
enum Palette {
    static let bg = Color(hex: 0xF4F7F9)
    static let card = Color(hex: 0xFFFFFF)
    static let card2 = Color(hex: 0xF1F4F6)
    static let line = Color(hex: 0xE3E9ED)
    static let line2 = Color(hex: 0xCFD8DE)
    static let text = Color(hex: 0x181C1E)
    static let muted = Color(hex: 0x4A5560)
    static let accent = Color(hex: 0x00658C)
    static let accentSoft = Color(hex: 0x00658C).opacity(0.1)
    static let onAccent = Color.white
    static let danger = Color(hex: 0xBA1A1A)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The app's texts: the SAME as the PWA (src/i18n.js), flattened by `scripts/native-i18n.mjs`
/// (`library.new`). A missing key or variable is an error, not a hole on screen.
enum I18n {
    static let dict: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "i18n", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let d = try? JSONDecoder().decode([String: [String: String]].self, from: data)
        else { preconditionFailure("i18n.json is missing or broken in the app bundle") }
        return d
    }()

    static var lang: String { DotrinoLang.shared.code }
    static func has(_ key: String) -> Bool { dict[lang]?[key] != nil }
}

func t(_ key: String, _ vars: [String: Any] = [:]) -> String {
    let lang = I18n.lang
    guard let s = I18n.dict[lang]?[key] else { preconditionFailure("missing i18n key: \(key) (\(lang))") }
    if vars.isEmpty { return s }
    var out = "", rest = Substring(s)
    while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
        out += rest[..<open]
        let name = String(rest[rest.index(after: open)..<close])
        guard let v = vars[name] else { preconditionFailure("missing i18n var \"\(name)\" for \(key)") }
        out += "\(v)"
        rest = rest[rest.index(after: close)...]
    }
    return out + rest
}

/// A failure's words: the known code, or «Something failed: …».
func errorText(_ e: Error) -> String {
    if let code = errorCode(e), I18n.has("errors.\(code)") { return t("errors.\(code)") }
    return t("errors.other", ["message": "\(e)"])
}

/// The `code` of a failure, the app's or the pillar's (every error of dotrino-native carries one).
func errorCode(_ e: Error) -> String? {
    Mirror(reflecting: e).children.first { $0.label == "code" }?.value as? String
}

/// A failure of the app itself, with a code like the pillar's.
struct SongbookError: Error, CustomStringConvertible { let description: String; let code: String }
