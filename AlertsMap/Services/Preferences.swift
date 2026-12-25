import AlertsCore
import Foundation
import Observation

/// The settings. The token is not here, it lives in the Keychain.
@Observable
final class Preferences {
    enum Sound: String, CaseIterable { case red, yellow, part, clear }

    @ObservationIgnored private let store: UserDefaults
    var homeKey: String? { didSet { store.set(homeKey, forKey: "home") } }
    var showsTargets: Bool { didSet { store.set(showsTargets, forKey: "targets") } }
    /// Nothing connects to NEPTUN before the first run is finished, where the targets can be turned off.
    var loadsTargets: Bool { isSetUp && showsTargets }
    var isSetUp: Bool { didSet { store.set(isSetUp, forKey: "isSetUp") } }
    var language: AppLanguage { didSet { store.set(language.rawValue, forKey: "language"); l10n = L10n(language) } }
    private(set) var l10n: L10n
    /// The banner above all windows during a red alert.
    var showsBanner: Bool { didSet { store.set(showsBanner, forKey: "banner") } }
    var wakesDisplay: Bool { didSet { store.set(wakesDisplay, forKey: "wakesDisplay") } }
    var staysAwake: Bool { didSet { store.set(staysAwake, forKey: "staysAwake") } }
    /// Off by default. The region itself never changes without a click.
    var suggestsTravel: Bool { didSet { store.set(suggestsTravel, forKey: "suggestsTravel") } }
    private var silenced: Set<String> { didSet { store.set(silenced.sorted(), forKey: "silenced") } }

    init(store: UserDefaults = .standard) {
        self.store = store
        homeKey = store.string(forKey: "home")
        showsTargets = store.object(forKey: "targets") as? Bool ?? true
        isSetUp = store.bool(forKey: "isSetUp")
        let language = store.string(forKey: "language").flatMap(AppLanguage.init) ?? .system
        self.language = language
        l10n = L10n(language)
        showsBanner = store.object(forKey: "banner") as? Bool ?? true
        wakesDisplay = store.object(forKey: "wakesDisplay") as? Bool ?? true
        suggestsTravel = store.bool(forKey: "suggestsTravel")
        staysAwake = store.bool(forKey: "staysAwake")
        silenced = Set(store.stringArray(forKey: "silenced") ?? [])
    }

    func plays(_ sound: Sound) -> Bool { !silenced.contains(sound.rawValue) }
    func set(_ sound: Sound, plays: Bool) {
        if plays { silenced.remove(sound.rawValue) } else { silenced.insert(sound.rawValue) }
    }
}
