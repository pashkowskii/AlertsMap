import Foundation
import Testing
@testable import BaseCore

/// The real map of the app: tests read the same file that is shipped.
let mapData = try! Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../../AlertsMap/Resources/map.bin"))
let map = try! MapFile(data: mapData)

@Suite struct ServerDateTests {
    @Test(arguments: [
        ("2026-12-24T17:40:58Z", 1_798_134_058.0),
        ("2026-12-24T17:40:58.5Z", 1_798_134_058.5),
        ("2026-12-24T17:40:58.123456789Z", 1_798_134_058.123456789),
        ("2026-12-24T19:40:58+02:00", 1_798_134_058.0),
        ("2024-02-29T00:00:00.000Z", 1_709_164_800.0),
        ("1970-01-01T00:00:00Z", 0.0),
    ])
    func reads(_ text: String, _ seconds: Double) throws {
        #expect(abs(try #require(ServerDate.parse(text)).timeIntervalSince1970 - seconds) < 0.000_01)
    }

    @Test(arguments: ["", "2026-12-24", "2026-13-01T00:00:00Z", "2025-02-29T00:00:00Z", "2026-12-24T25:00:00Z", "2026-12-24T17:40:58", "2026-12-24T17:40:58.Z", "2026-12-24T17:40:58Zx", "сьогодні"])
    func refuses(_ text: String) { #expect(ServerDate.parse(text) == nil) }

    @Test func agreesWithTheSystem() {
        let formatter = ISO8601DateFormatter()
        for day in stride(from: 0.0, to: 40_000, by: 13) {
            let date = Date(timeIntervalSince1970: day * 86_400 + 12_345)
            #expect(ServerDate.parse(formatter.string(from: date)) == date)
        }
    }
}

@Suite struct MapTests {
    @Test func hasEveryRegion() {
        let regions = map.catalog.regions
        #expect(regions.count(where: { $0.level == .oblast }) == 27)
        #expect(regions.count(where: { $0.level == .raion }) == 136)
        #expect(regions.count(where: { $0.level == .hromada }) == 1469)
        // Every district of alerts.in.ua has a boundary. The ten in Crimea have no number there.
        #expect(regions.count(where: { $0.level == .raion && $0.uid != nil }) == 126)
        #expect(Set(regions.compactMap(\.uid)).count == 27 + 126)
    }

    @Test(arguments: [
        (50.4501, 30.5234, "м. Київ"), (49.7968, 30.1311, "Київська область/Білоцерківський район/Білоцерківська громада"),
        (49.9935, 36.2304, "Харківська область/Харківський район/Харківська громада"), (46.4825, 30.7233, "Одеська область/Одеський район/Одеська громада"),
        (49.8397, 24.0297, "Львівська область/Львівський район/Львівська громада"), (48.4647, 35.0462, "Дніпропетровська область/Дніпровський район/Дніпровська громада"),
        (47.8388, 35.1396, "Запорізька область/Запорізький район/Запорізька громада"), (48.6208, 22.2879, "Закарпатська область/Ужгородський район/Ужгородська громада"),
        (51.4982, 31.2893, "Чернігівська область/Чернігівський район/Чернігівська громада"), (47.6456, 34.6239, "Дніпропетровська область/Нікопольський район/Марганецька громада"),
    ])
    func placesCities(_ lat: Double, _ lon: Double, _ key: String) throws {
        let region = try #require(map.catalog.region(forKey: key))
        let point = map.geometry.projection.point(GeoPoint(lat: lat, lon: lon))
        for id in map.catalog.chain(of: region.id) {
            let inside = map.geometry.contains(id, point)
            #expect(inside, "\(map.catalog[id].name)")
        }
        let oblasts = map.catalog.oblasts.filter { map.geometry.contains($0.id, point) }
        #expect(oblasts.map(\.id) == [map.catalog.oblast(of: region.id)])
    }

    @Test func centersAreInside() {
        for region in map.catalog.regions {
            let inside = map.geometry.contains(region.id, map.geometry.center(of: region.id))
            #expect(inside, "\(region.key)")
        }
    }

    @Test func measuresKilometres() {
        let p = map.geometry.projection
        let a = p.point(GeoPoint(lat: 49, lon: 31)), b = p.point(GeoPoint(lat: 49.0899, lon: 31))
        #expect(abs(a.distance(to: b) / p.unitsPerKm(atLatitude: 49) - 10) < 0.05)
        #expect(abs(p.latitude(atY: a.y) - 49) < 1e-9)
    }

    @Test func refusesDamagedFiles() {
        #expect(throws: MapFile.Damaged.self) { try MapFile(data: Data()) }
        #expect(throws: MapFile.Damaged.self) { try MapFile(data: mapData.dropLast(1)) }
        #expect(throws: MapFile.Damaged.self) { try MapFile(data: mapData + [0]) }
    }

    @Test func searches() {
        func names(_ text: String) -> [String] { map.catalog.search(text).regions.map(\.name) }
        #expect(names("київ").first == "м. Київ")
        #expect(names("Білоц") == ["Білоцерківський район", "Білоцерківська громада", "Білоцерківська громада"])
        #expect(names("камʼянець").contains("Кам'янець-Подільська громада"))
        #expect(names("подільська").contains("Кам'янець-Подільська громада"))
        #expect(names("  ").isEmpty)
        #expect(names("ґґґ").isEmpty)
        #expect(map.catalog.search("Київ").isExact)
    }

    @Test(arguments: [
        ("м. Київ", "Kyiv"), ("Київська область", "Kyiv Oblast"), ("Закарпатська область", "Zakarpattia Oblast"), ("Автономна Республіка Крим", "Crimea"),
        ("Київська область/Білоцерківський район", "Bila Tserkva Raion"), ("Чернівецька область/Дністровський район", "Dnistrovskyi Raion"),
        ("Івано-Франківська область/Івано-Франківський район", "Ivano-Frankivsk Raion"), ("Одеська область/Білгород-Дністровський район", "Bilhorod-Dnistrovskyi Raion"),
        ("Хмельницька область/Кам'янець-Подільський район", "Kamianets-Podilskyi Raion"), ("Київська область/Вишгородський район/Поліська громада", "Poliska Hromada"),
        ("Дніпропетровська область/Криворізький район/Криворізька громада", "Kryvyi Rih Hromada"),
    ]) func hasEnglishNames(_ key: String, _ english: String) throws {
        #expect(try #require(map.catalog.region(forKey: key)).title(in: .english) == english)
    }

    @Test func everyRegionHasBothNames() {
        for region in map.catalog.regions {
            #expect(region.englishTitle.allSatisfy { $0.isASCII && ($0.isLetter || " -".contains($0)) }, "\(region.key): \(region.englishTitle)")
            #expect(region.englishTitle.first?.isUppercase == true)
        }
        // The settings store the key, so it must lead back to the same region.
        for region in map.catalog.regions { #expect(map.catalog.region(forKey: region.key)?.id == region.id, "\(region.key)") }
    }

    /// The examples of the official table.
    @Test(arguments: [
        ("Алушта", "Alushta"), ("Згорани", "Zghorany"), ("Ґалаґан", "Galagan"), ("Єнакієве", "Yenakiieve"), ("Гаєвич", "Haievych"), ("Їжакевич", "Yizhakevych"),
        ("Кадиївка", "Kadyivka"), ("Йосипівка", "Yosypivka"), ("Стрий", "Stryi"), ("Гоща", "Hoshcha"), ("Юрій", "Yurii"), ("Корюківка", "Koriukivka"),
        ("Яготин", "Yahotyn"), ("Костянтин", "Kostiantyn"), ("Знам'янка", "Znamianka"), ("Феодосія", "Feodosiia"), ("Русь", "Rus"), ("смт. Нове-Яр", "smt. Nove-Yar"),
    ]) func transliterates(_ ukrainian: String, _ latin: String) { #expect(Latin.name(ukrainian) == latin) }

    @Test func searchesInBothLanguages() {
        func first(_ text: String, _ language: NameLanguage = .english) -> String? { map.catalog.search(text, order: language).regions.first?.englishTitle }
        #expect(first("kyiv") == "Kyiv")
        #expect(first("bila tser") == "Bila Tserkva Raion")
        #expect(first("Бровари") == "Brovary Raion")
        #expect(map.catalog.search("Бровари").isExact)
        #expect(first("kryvyi rih", .ukrainian) == "Kryvyi Rih Raion")
        #expect(first("frankivsk") == "Ivano-Frankivsk Oblast")
        #expect(map.catalog.search("Покров").regions.contains { $0.town == "Покров" })
    }

    @Test(arguments: [
        ("Бровари", "Броварська"), ("Біла Церква", "Білоцерківська"), ("Кривий Ріг", "Криворізька"), ("Одеса", "Одеська"), ("Суми", "Сумська"),
        ("Рівне", "Рівненська"), ("Запоріжжя", "Запорізька"), ("Чернівці", "Чернівецька"), ("Кременчук", "Кременчуцька"), ("Буча", "Бучанська"),
        ("Ірпінь", "Ірпінська"), ("Дрогобич", "Дрогобицька"), ("Нова Каховка", "Новокаховська"), ("Івано-Франківськ", "Івано-Франківська"),
        ("Луцьк", "Луцька"), ("Дніпро", "Дніпровська"), ("gjknfdf", "Полтавська"),
    ]) func findsTowns(town: String, community: String) {
        #expect(map.catalog.search(town).regions.contains { $0.name == "\(community) громада" })
    }
}

@Suite struct LocatorTests {
    private func names(_ lat: Double, _ lon: Double, _ accuracy: Double = 60) -> [String] {
        switch map.locate(GeoPoint(lat: lat, lon: lon), accuracy: accuracy) {
        case .inside(let region): [map.catalog[region].name]
        case .near(let regions): ["near"] + regions.map { map.catalog[$0].name }
        case .outside: ["outside"]
        case .unclear: ["unclear"]
        }
    }

    @Test func findsTheDistrict() {
        #expect(names(50.4501, 30.5234) == ["м. Київ"])
        #expect(names(49.7968, 30.1311) == ["Білоцерківський район"])
        #expect(names(49.8397, 24.0297) == ["Львівський район"])
        // By the sea and by the border of the country: water and a neighbour are not another region.
        #expect(names(46.4846, 30.7326) == ["Одеський район"])
        #expect(names(48.6208, 22.2879) == ["Ужгородський район"])
        #expect(names(44.9521, 34.1024) == ["Сімферопольський район"])
    }

    @Test func doesNotGuessAtABorder() {
        // Between Vyshneve and Kyiv.
        let near = names(50.3891, 30.42)
        #expect(near.first == "near")
        #expect(near.contains("м. Київ") && near.contains("Бучанський район"))
        #expect(names(50.4501, 30.5234, 60_000) == ["unclear"])
    }

    @Test func knowsWhenItIsAbroad() {
        #expect(names(52.2297, 21.0122) == ["outside"])
        #expect(names(47.0105, 28.8638) == ["outside"])
        #expect(names(0, 0) == ["outside"])
    }
}
