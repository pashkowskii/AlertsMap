import Foundation

/// The position of a region in map.bin.
public struct RegionID: Hashable, Sendable, Comparable {
    public let index: Int
    public init(_ index: Int) { self.index = index }
    public static func < (a: Self, b: Self) -> Bool { a.index < b.index }
}

public enum RegionLevel: UInt8, Sendable { case oblast, raion, hromada }

public struct Region: Sendable, Identifiable, Equatable {
    public let id: RegionID
    public let level: RegionLevel
    /// The number alerts.in.ua uses. Communities have none in our data.
    public let uid: Int?
    public let name: String
    public let parent: RegionID?
    /// Stays the same when map.bin is rebuilt, so this is what the settings store.
    public let key: String
    /// Luhansk region and Crimea have been under a formal alert since 2022.
    public var isStanding: Bool { uid == 16 || uid == 29 }
    /// The main town, Bila Tserkva for the Bila Tserkva hromada. Empty if the region is not called after a town.
    public let town: String
    public let englishTitle: String
    /// Without the short word for "city" in front of Kyiv and Sevastopol.
    public var title: String { name.hasPrefix("м. ") ? String(name.dropFirst(3)) : name }

    init(id: RegionID, level: RegionLevel, uid: Int?, name: String, town: String, parent: RegionID?, key: String) {
        (self.id, self.level, self.uid, self.name, self.town, self.parent, self.key) = (id, level, uid, name, town, parent, key)
        englishTitle = Self.englishTitle(level: level, uid: uid, name: name, town: town)
    }
}

public struct RegionCatalog: Sendable {
    public let regions: [Region]
    private let byKey: [String: RegionID]
    private let byUID: [Int: RegionID]
    private let childIDs: [RegionID: [RegionID]]
    /// The names people type: the title, the town, the English title.
    private let searchNames: [[String]]
    private let oblastByName: [String: RegionID]
    private let raionsByName: [String: [RegionID]]
    /// By position, like `regions`. Comparing names at every update used to be most of the work of a quiet app.
    private let normalNames: [String]

    public init(regions: [Region]) {
        self.regions = regions
        byKey = Dictionary(regions.map { ($0.key, $0.id) }, uniquingKeysWith: { first, _ in first })
        byUID = Dictionary(regions.compactMap { region in region.uid.map { ($0, region.id) } }, uniquingKeysWith: { first, _ in first })
        childIDs = Dictionary(grouping: regions.filter { $0.parent != nil }, by: { $0.parent! }).mapValues { $0.map(\.id) }
        searchNames = regions.map { [$0.title, $0.town, $0.englishTitle].map(Self.searchable) }
        let names = regions.map { Self.normalized($0.name) }
        normalNames = names
        oblastByName = Dictionary(regions.filter { $0.level == .oblast }.flatMap { [(names[$0.id.index], $0.id), (Self.normalized($0.title), $0.id)] }, uniquingKeysWith: { first, _ in first })
        raionsByName = Dictionary(grouping: regions.filter { $0.level == .raion }.map(\.id), by: { names[$0.index] })
    }

    public subscript(id: RegionID) -> Region { regions[id.index] }
    public var oblasts: [Region] { regions.filter { $0.level == .oblast } }
    public func region(forKey key: String) -> Region? { byKey[key].map { self[$0] } }
    public func region(uid: Int) -> Region? { byUID[uid].map { self[$0] } }
    public func children(of id: RegionID) -> [RegionID] { childIDs[id] ?? [] }

    /// The region itself, then its raion and its oblast.
    public func chain(of id: RegionID) -> [RegionID] {
        var result = [id], current = id
        while let parent = self[current].parent { result.append(parent); current = parent }
        return result
    }

    public func oblast(of id: RegionID) -> RegionID { chain(of: id).last ?? id }

    public func contains(_ outer: RegionID, _ inner: RegionID) -> Bool { chain(of: inner).contains(outer) }

    /// Lower case, with one kind of apostrophe.
    public func normalName(of id: RegionID) -> String { normalNames[id.index] }

    public func oblast(named name: String) -> Region? { oblastByName[Self.normalized(name)].map { self[$0] } }

    public func raion(named name: String, in oblast: RegionID?) -> Region? {
        raionsByName[Self.normalized(name)]?.first { oblast == nil || self[$0].parent == oblast }.map { self[$0] }
    }

    /// What a search found, the best first within each level.
    public struct Matches: Sendable, Equatable {
        /// The part of the names that matched. Shorter than the question if only similar names were found.
        public var wanted = ""
        public var isExact = true
        public var regions: [Region] = []
        public init() {}
    }

    /// People type the name of the town, but communities are called by adjectives:
    /// The name of a town finds its hromada, though the endings differ in Ukrainian.
    /// Both languages always work. The language only decides the order.
    public func search(_ text: String, order language: NameLanguage = .ukrainian) -> Matches {
        var result = Matches()
        let wanted = Self.searchable(text)
        guard !wanted.isEmpty else { return result }
        result.wanted = wanted
        result.regions = find(wanted, language)
        if !result.regions.isEmpty { return result }
        result.isExact = false
        for word in [wanted, Self.joined(wanted), Self.typedInLatin(text).map(Self.searchable)].compactMap(\.self) {
            for length in stride(from: word.count, through: max(3, word.count - 3), by: -1) {
                result.wanted = String(word.prefix(length))
                result.regions = find(result.wanted, language)
                if !result.regions.isEmpty { return result }
            }
        }
        return Matches()
    }

    private func find(_ wanted: String, _ language: NameLanguage) -> [Region] {
        func rank(_ region: Region) -> Int? {
            let names = searchNames[region.id.index]
            let place = names.contains { $0.hasPrefix(wanted) } ? 0 : names.contains { $0.contains(" " + wanted) } ? 1 : nil
            // Whole regions under a permanent alert are rarely what somebody looks for.
            return place.map { $0 * 2 + (self[oblast(of: region.id)].isStanding ? 1 : 0) }
        }
        return regions.compactMap { region in rank(region).map { ($0, region) } }
            .sorted { ($0.1.level.rawValue, $0.0) == ($1.1.level.rawValue, $1.0) ? Self.isBefore($0.1, $1.1, language) : ($0.1.level.rawValue, $0.0) < ($1.1.level.rawValue, $1.0) }
            .map(\.1)
    }

    /// The order of the alphabet of the language. Two communities with one name stay in a fixed order.
    public static func isBefore(_ a: Region, _ b: Region, _ language: NameLanguage = .ukrainian) -> Bool {
        let order = a.title(in: language).compare(b.title(in: language), locale: Locale(identifier: language == .ukrainian ? "uk_UA" : "en_US"))
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
    }

    /// The same number of letters as in the name, so the matching part can be shown.
    public static func searchable(_ text: String) -> String { normalized(text.replacingOccurrences(of: "-", with: " ")) }

    /// A town of two words becomes one stem, the beginning of the name of its hromada.
    private static func joined(_ text: String) -> String? {
        let words = text.split(separator: " ")
        guard words.count == 2, let first = words.first, first.count > 3 else { return nil }
        let stem = first.hasSuffix("ий") || first.hasSuffix("ій") ? first.dropLast(2) : "аяеєіи".contains(first.last!) ? first.dropLast() : first
        return stem + "о" + words[1]
    }

    /// "gjknfdf" is Poltava in Ukrainian, typed with the Latin layout.
    private static func typedInLatin(_ text: String) -> String? {
        guard text.contains(where: { $0.isASCII && $0.isLetter }) else { return nil }
        let keys = Dictionary(uniqueKeysWithValues: zip("qwertyuiop[]asdfghjkl;'zxcvbnm,.", "йцукенгшщзхїфівапролджєячсмитьбю"))
        return String(text.lowercased().map { keys[$0] ?? $0 })
    }

    /// Lower case, one kind of apostrophe, one space between words.
    public static func normalized(_ text: String) -> String {
        var result = text.precomposedStringWithCanonicalMapping.lowercased()
        for apostrophe in ["’", "ʼ", "`", "‘"] { result = result.replacingOccurrences(of: apostrophe, with: "'") }
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
