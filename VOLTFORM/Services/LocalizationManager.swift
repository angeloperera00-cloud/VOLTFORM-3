import Combine
import SwiftUI
import UIKit

/// VOLTFORM's language handling.
///
/// * Automatic (default): iOS chooses from the user's preferred languages
///   (system or per-app language in Settings). Location and nationality are
///   never used. Unsupported languages fall back to English.
/// * Manual: Profile → App Preferences → Language stores an override. It is
///   applied on the next launch through `AppleLanguages`, so every string —
///   including the notifications scheduled from then on — uses one language.
///   Changing language never touches workouts, profile or recovery data.
final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()

    struct AppLanguage: Identifiable, Hashable {
        /// .lproj / String Catalog identifier.
        let code: String
        /// Name in its own language.
        let nativeName: String
        var id: String { code }
        var isRightToLeft: Bool { Locale.Language(identifier: code).characterDirection == .rightToLeft }
    }

    /// The 29 supported languages, in the directive's order.
    static let supported: [AppLanguage] = [
        .init(code: "en", nativeName: "English"),
        .init(code: "it", nativeName: "Italiano"),
        .init(code: "es", nativeName: "Español"),
        .init(code: "fr", nativeName: "Français"),
        .init(code: "de", nativeName: "Deutsch"),
        .init(code: "pt-BR", nativeName: "Português"),
        .init(code: "nl", nativeName: "Nederlands"),
        .init(code: "sv", nativeName: "Svenska"),
        .init(code: "nb", nativeName: "Norsk"),
        .init(code: "da", nativeName: "Dansk"),
        .init(code: "fi", nativeName: "Suomi"),
        .init(code: "pl", nativeName: "Polski"),
        .init(code: "ro", nativeName: "Română"),
        .init(code: "ru", nativeName: "Русский"),
        .init(code: "uk", nativeName: "Українська"),
        .init(code: "tr", nativeName: "Türkçe"),
        .init(code: "ar", nativeName: "العربية"),
        .init(code: "hi", nativeName: "हिन्दी"),
        .init(code: "bn", nativeName: "বাংলা"),
        .init(code: "ta", nativeName: "தமிழ்"),
        .init(code: "si", nativeName: "සිංහල"),
        .init(code: "ja", nativeName: "日本語"),
        .init(code: "ko", nativeName: "한국어"),
        .init(code: "zh-Hans", nativeName: "简体中文"),
        .init(code: "zh-Hant", nativeName: "繁體中文"),
        .init(code: "th", nativeName: "ไทย"),
        .init(code: "vi", nativeName: "Tiếng Việt"),
        .init(code: "id", nativeName: "Bahasa Indonesia"),
        .init(code: "ms", nativeName: "Bahasa Melayu"),
    ]

    static let selectionKey = "app.languageSelection"
    private static let appleLanguagesKey = "AppleLanguages"

    /// "" = automatic, otherwise a supported code.
    @Published private(set) var selection: String
    /// The language this launch is actually running in.
    let activeCode: String
    /// True after a manual change, until the app is relaunched.
    @Published private(set) var needsRelaunch = false

    /// Selection in effect when this launch started.
    private let launchSelection: String

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.selectionKey) ?? ""
        selection = stored
        launchSelection = stored
        activeCode = Bundle.main.preferredLocalizations.first ?? "en"
    }

    var selectionDisplayName: String {
        guard let language = Self.supported.first(where: { $0.code == selection }) else {
            return String(localized: "Automatic")
        }
        return language.nativeName
    }

    var activeLanguage: AppLanguage {
        Self.supported.first { $0.code == activeCode } ?? Self.supported[0]
    }

    /// nil = automatic (follow iOS).
    func select(_ code: String?) {
        let defaults = UserDefaults.standard
        if let code, Self.supported.contains(where: { $0.code == code }) {
            defaults.set(code, forKey: Self.selectionKey)
            defaults.set([code], forKey: Self.appleLanguagesKey)
            selection = code
        } else {
            defaults.removeObject(forKey: Self.selectionKey)
            defaults.removeObject(forKey: Self.appleLanguagesKey)
            selection = ""
        }
        needsRelaunch = selection != launchSelection
    }
}

// MARK: - Language screen

struct LanguageSettingsView: View {
    @ObservedObject private var manager = LocalizationManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.voltTextDark)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text(String(localized: "nav.back", defaultValue: "Back")))
                    Text("Language")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color.voltTextDark)
                    Spacer()
                }

                if manager.needsRelaunch {
                    Text("Close and reopen VOLTFORM to finish switching language. Your workouts and progress are not affected.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.voltOnLime)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.voltLime)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                VStack(spacing: 0) {
                    languageRow(title: String(localized: "Automatic (device language)"), subtitle: nil, isSelected: manager.selection.isEmpty) {
                        manager.select(nil)
                    }
                    ForEach(LocalizationManager.supported) { language in
                        Divider().padding(.leading, 16)
                        languageRow(title: language.nativeName,
                                    subtitle: Locale.current.localizedString(forIdentifier: language.code),
                                    isSelected: manager.selection == language.code) {
                            manager.select(language.code)
                        }
                    }
                }
                .background(Color.voltCard)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                Text("Translations other than English were prepared without a professional review and may contain mistakes. You can also choose VOLTFORM's language in iOS Settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.voltTextMuted)
                Button(String(localized: "Open iOS Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.voltLime)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(Color.voltOffWhite)
        .toolbar(.hidden, for: .navigationBar)
    }

    private func languageRow(title: String, subtitle: String?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.voltTextDark)
                    if let subtitle, subtitle != title {
                        Text(verbatim: subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.voltTextMuted)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.voltLime)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
