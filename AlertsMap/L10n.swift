import BaseCore
import SwiftUI

/// The language of the interface. `system` follows the order of languages in System Settings.
nonisolated enum AppLanguage: String, CaseIterable, Sendable {
    case system, ukrainian, english

    /// What `system` means on this Mac.
    static var ofSystem: AppLanguage { Bundle.main.preferredLocalizations.first == "uk" ? .ukrainian : .english }

    /// Its own name, never translated. nil for `system`.
    var ownName: String? {
        switch self { case .system: nil; case .ukrainian: "Українська"; case .english: "English" }
    }
}

/// Texts in the chosen language. The translations and the plural forms are in Localizable.xcstrings.
/// Data texts live in the extensions of this type, so a language is never forgotten: without it there is no text.
nonisolated struct L10n: Sendable, Equatable {
    let names: NameLanguage
    let locale: Locale

    init(_ language: AppLanguage) {
        names = (language == .system ? .ofSystem : language) == .ukrainian ? .ukrainian : .english
        var components = Locale.Components(identifier: names == .ukrainian ? "uk_UA" : "en_US")
        // The time of an alert must be clear without "AM" and "PM".
        components.hourCycle = .zeroToTwentyThree
        locale = Locale(components: components)
    }

    func callAsFunction(_ text: String.LocalizationValue) -> String {
        String(localized: text, bundle: names == .ukrainian ? Self.ukrainian : Self.english, locale: locale)
    }

    /// The main bundle finds a language that is not the first one of the system 60 times slower.
    private static let ukrainian = bundle("uk"), english = bundle("en")
    private static func bundle(_ language: String) -> Bundle {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    func title(_ region: Region) -> String { region.title(in: names) }

    /// Errors are said in steps of 5 km. A finer number would promise too much.
    func rounded(_ km: Double) -> Int { Int((km / 5).rounded(.up)) * 5 }

    /// "System (English)"
    func name(_ language: AppLanguage) -> String {
        language.ownName ?? self("System (\(locale.localizedString(forLanguageCode: AppLanguage.ofSystem == .ukrainian ? "uk" : "en") ?? ""))")
    }
}

extension EnvironmentValues {
    @Entry var l10n = L10n(.system)
}
