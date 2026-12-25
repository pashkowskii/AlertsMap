import AlertsCore
import AppKit
import BaseCore
import Observation
import ServiceManagement

/// What the first run and the settings change. It outlives the panel, so nothing typed is lost when the panel closes.
@Observable
final class SetupModel {
    enum Token: Equatable { case missing, locked, unverified, valid, rejected }
    /// The answer about the token in the field.
    enum Check: Equatable { case idle, checking, rejected, malformed, offline, unavailable, notSaved, saved }
    enum Step: Int { case region, token, notifications }

    let preferences: Preferences
    let catalog: RegionCatalog
    let player: SoundPlayer
    private(set) var home: RegionID?
    private(set) var token: Token
    private(set) var check = Check.idle
    private(set) var permission = Notifier.Permission.notAsked
    /// False until macOS has answered for the first time.
    private(set) var knowsPermission = false
    private(set) var opensAtLogin = false
    private(set) var needsLoginApproval = false
    /// In memory only.
    var draft = "" { didSet { if draft != oldValue, check != .checking { check = .idle } } }
    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var results: RegionResults
    var selected: RegionID?
    /// A step of the first run that was opened by hand.
    var openedStep: Step?

    private(set) var location = LocationResult.none
    /// Where the user seems to have travelled to.
    private(set) var travel: RegionID?

    @ObservationIgnored private let map: MapFile
    @ObservationIgnored private let finder = LocationFinder()
    @ObservationIgnored private var declined: RegionID?
    @ObservationIgnored private var lastTravelCheck: ContinuousClock.Instant?
    @ObservationIgnored private let notifier: Notifier
    @ObservationIgnored private let store: TokenStore
    /// Asks the server whether it accepts this token.
    @ObservationIgnored var askServer: (APIToken) async -> FeedProblem? = { _ in .offline }
    @ObservationIgnored var onHome: (RegionID) -> Void = { _ in }
    @ObservationIgnored var onTargets: () -> Void = {}
    @ObservationIgnored var onLanguage: () -> Void = {}
    @ObservationIgnored var onStaysAwake: () -> Void = {}
    /// Shows how the app warns.
    @ObservationIgnored var checkWarning: () -> Void = {}
    @ObservationIgnored var onFinish: () -> Void = {}
    /// macOS asks in the corner where the panel is, so the panel steps aside.
    @ObservationIgnored var stepAside: (Bool) -> Void = { _ in }

    init(preferences: Preferences, map: MapFile, notifier: Notifier, store: TokenStore, home: RegionID?, hasToken: Bool) {
        self.preferences = preferences
        self.map = map
        catalog = map.catalog
        self.notifier = notifier
        self.store = store
        self.home = home
        player = notifier.player
        token = hasToken ? .unverified : .missing
        results = RegionResults(query: "", current: home, catalog: catalog, order: preferences.l10n.names)
        // Suggested at the first run, applied only by the button "Start".
        opensAtLogin = !preferences.isSetUp
        readLoginItem()
    }

    var isReady: Bool { home != nil && token == .valid }
    /// nil when every step is done.
    var step: Step? { openedStep ?? (home == nil ? .region : token != .valid ? .token : permission == .notAsked ? .notifications : nil) }

    // MARK: Region

    func choose(_ region: RegionID) {
        home = region
        preferences.homeKey = catalog[region].key
        openedStep = nil
        location = .none
        endTravel()
        clearSearch()
        onHome(region)
    }

    func clearSearch() {
        query = ""
        search()
    }

    /// Up and down, over all sections.
    func moveSelection(_ step: Int) {
        let all = results.all
        guard !all.isEmpty else { return }
        guard let selected, let index = all.firstIndex(of: selected) else { self.selected = step > 0 ? all.first : nil; return }
        self.selected = all[min(max(index + step, 0), all.count - 1)]
    }

    private func search() {
        results = RegionResults(query: query, current: home, catalog: catalog, order: preferences.l10n.names)
        // Without a question nothing is selected, so Enter cannot change the region by accident.
        selected = results.isList ? nil : results.all.first
    }

    // MARK: Location

    /// Only after a click. macOS asks for permission the first time.
    func findLocation() async {
        guard location != .searching else { return }
        location = .searching
        if !finder.isAsked {
            stepAside(true)
            await finder.ask()
            stepAside(false)
        }
        switch await finder.find() {
        case .failure(.denied): location = .denied
        case .failure(.unavailable): location = .failed
        case .success(let position): location = result(map.locate(position.point, accuracy: position.accuracy))
        }
    }

    func result(_ place: LocatedRegion) -> LocationResult {
        switch place {
        case .inside(let region): return isHome(region) ? .confirmed(region) : .found(region)
        case .near(let regions): return regions.first(where: isHome).map { .confirmed($0) } ?? .near(regions)
        case .outside: return .outside
        case .unclear: return .failed
        }
    }

    /// The chosen region is this one, a part of it or the oblast around it.
    private func isHome(_ region: RegionID) -> Bool { home.map { catalog.contains(region, $0) || catalog.contains($0, region) } ?? false }

    func forgetLocation() { if location != .searching { location = .none } }

    func openLocationSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!) }

    func setSuggestsTravel(_ isOn: Bool) {
        preferences.suggestsTravel = isOn
        guard isOn else { endTravel(); return }
        // The permission is asked for now, while the user is here.
        Task {
            await findLocation()
            if location == .denied { preferences.suggestsTravel = false }
        }
    }

    /// After waking and after a change of the network. It never asks macOS for permission.
    func checkTravel() async {
        guard preferences.suggestsTravel, preferences.isSetUp, let home, finder.isAllowed else { return }
        if let lastTravelCheck, ContinuousClock.now - lastTravelCheck < .seconds(900) { return }
        lastTravelCheck = .now
        guard case .success(let position) = await finder.find(), home == self.home else { return }
        switch map.locate(position.point, accuracy: position.accuracy) {
        case .inside(let region) where !isHome(region):
            guard region != travel, region != declined else { return }
            travel = region
            notifier.announce(.travel(to: catalog[region], from: catalog[home], preferences.l10n))
        case .inside: declined = nil; endTravel()
        default: break
        }
    }

    func declineTravel() {
        declined = travel
        endTravel()
    }

    /// For the pictures in the tests.
    func show(_ location: LocationResult, travel: RegionID?) { (self.location, self.travel) = (location, travel) }

    private func endTravel() {
        guard travel != nil else { return }
        travel = nil
        notifier.withdraw("travel")
    }

    // MARK: Token

    /// The current token stays until the server has accepted the new one.
    func verify() async {
        guard check != .checking, !draft.isEmpty else { return }
        guard let candidate = APIToken(draft) else { check = .malformed; return }
        check = .checking
        switch await askServer(candidate) {
        case nil:
            token = .valid
            if await Task.detached(operation: { [store] in store.save(candidate) }).value {
                draft = ""
                openedStep = nil
                check = .saved
            } else {
                check = .notSaved
            }
        case .tokenRejected: check = .rejected
        case .offline, .timedOut: check = .offline
        default: check = .unavailable
        }
    }

    /// The running app learned something about the token.
    func tokenChanged(_ report: AlertsReport) {
        let new: Token? = switch report.problem {
        case .tokenRejected: .rejected
        case .tokenMissing: .missing
        case .tokenLocked: .locked
        case nil: report.confirmedAt == nil ? nil : .valid
        default: nil
        }
        if let new, new != token { token = new }
    }

    func forgetResult() { if check == .saved { check = .idle } }

    // MARK: System

    func refresh() async {
        let permission = await notifier.permission()
        if permission != self.permission { self.permission = permission }
        if !knowsPermission { knowsPermission = true }
        readLoginItem()
    }

    private func readLoginItem() {
        guard preferences.isSetUp else { return }
        let status = SMAppService.mainApp.status
        opensAtLogin = status == .enabled || status == .requiresApproval
        needsLoginApproval = status == .requiresApproval
    }

    func allowNotifications() async {
        if permission == .notAsked {
            stepAside(true)
            await notifier.ask()
            await refresh()
            stepAside(false)
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!)
        }
    }

    func setOpensAtLogin(_ isOn: Bool) {
        guard preferences.isSetUp else { opensAtLogin = isOn; return }
        // macOS may refuse. The switch then shows the truth.
        if isOn { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        readLoginItem()
    }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    func setShowsTargets(_ isOn: Bool) {
        preferences.showsTargets = isOn
        onTargets()
    }

    func setStaysAwake(_ isOn: Bool) {
        preferences.staysAwake = isOn
        onStaysAwake()
    }

    // MARK: Language

    func setLanguage(_ language: AppLanguage) {
        preferences.language = language
        search()
        onLanguage()
    }

    func finish() {
        guard isReady else { return }
        let opensAtLogin = opensAtLogin
        preferences.isSetUp = true
        draft = ""
        setOpensAtLogin(opensAtLogin)
        onFinish()
    }
}

/// The regions under the search field, in sections.
struct RegionResults: Equatable {
    struct Section: Equatable, Identifiable {
        enum Kind: Equatable {
            case similar, current, oblasts, raions, communities
            func title(_ l10n: L10n) -> String {
                switch self {
                case .similar: l10n("No exact match. Similar names")
                case .current: l10n("Selected now")
                case .oblasts: l10n("Oblasts and cities")
                case .raions: l10n("Raions")
                case .communities: l10n("Hromadas")
                }
            }
        }
        var kind: Kind
        var regions: [Region]
        var id: Kind { kind }
    }
    var sections: [Section] = []
    /// The part of the names that matches.
    var wanted = ""
    /// All oblasts, because nothing was asked.
    var isList: Bool
    var all: [RegionID] { sections.flatMap { $0.regions.map(\.id) } }

    init(query: String, current: RegionID?, catalog: RegionCatalog, order: NameLanguage) {
        isList = RegionCatalog.searchable(query).isEmpty
        if isList {
            func rank(_ region: Region) -> Int { region.uid == 31 ? 0 : region.uid == 29 ? 2 : region.uid == 30 ? 3 : 1 }
            let oblasts = catalog.oblasts.filter { $0.id != current }
                .sorted { rank($0) == rank($1) ? RegionCatalog.isBefore($0, $1, order) : rank($0) < rank($1) }
            if let current { sections.append(Section(kind: .current, regions: [catalog[current]])) }
            sections.append(Section(kind: .oblasts, regions: oblasts))
            return
        }
        let matches = catalog.search(query, order: order)
        wanted = matches.wanted
        for (level, kind) in [(RegionLevel.oblast, Section.Kind.oblasts), (.raion, .raions), (.hromada, .communities)] {
            let regions = matches.regions.filter { $0.level == level }.prefix(40)
            if !regions.isEmpty { sections.append(Section(kind: kind, regions: Array(regions))) }
        }
        if !matches.isExact, !sections.isEmpty { sections[0].kind = .similar }
    }
}
