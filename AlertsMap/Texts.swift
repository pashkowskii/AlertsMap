import AlertsCore
import BaseCore
import Foundation

/// Times, numbers, threats and lists of places.
nonisolated extension L10n {
    func oblasts(_ n: Int) -> String { self("\(n) oblasts") }
    func raions(_ n: Int) -> String { self("\(n) raions") }
    func communities(_ n: Int) -> String { self("\(n) hromadas") }

    func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// "19:36" today, "22 Oct" for an alert that started on another day.
    func start(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 20 * 3600 { return time(date) }
        return date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated))
    }

    /// "12 min", "8 h 46 min", "3 d".
    func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 60 { return self("\(minutes) min") }
        if minutes < 48 * 60 { return minutes % 60 == 0 ? self("\(minutes / 60) h") : self("\(minutes / 60) h \(minutes % 60) min") }
        return self("\(minutes / 1440) d")
    }

    /// The menu bar has room for one number.
    func shortDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        return minutes < 60 ? self("\(minutes) min") : minutes < 48 * 60 ? self("\(minutes / 60) h") : self("\(minutes / 1440) d")
    }

    func ago(_ seconds: TimeInterval) -> String {
        let seconds = Int(max(0, seconds))
        return seconds < 60 ? self("\(seconds) s ago") : self("\(duration(TimeInterval(seconds))) ago")
    }

    /// "4–12 min"
    func range(_ newest: TimeInterval, _ oldest: TimeInterval) -> String {
        let (a, b) = (Int(max(0, newest) / 60), Int(max(0, oldest) / 60))
        if a == b { return duration(oldest) }
        if b < 100 { return self("\(a)–\(b) min") }
        if b < 48 * 60 { return a / 60 == b / 60 ? self("\(b / 60) h") : self("\(a / 60)–\(b / 60) h") }
        return self("up to \(b / 1440) d")
    }

    func headline(_ threat: AlertThreat) -> String {
        switch threat {
        case .drones: self("Drone threat")
        case .missiles: self("Missile threat")
        case .ballistic: self("Ballistic threat")
        case .guidedBombs: self("Guided bomb threat")
        case .aircraft: self("Aircraft activity")
        case .mig31k: self("MiG-31K airborne")
        case .airDefence: self("Air defence active")
        case .artillery: self("Artillery threat")
        case .urbanFighting: self("Street fighting threat")
        case .chemical: self("Chemical threat")
        case .nuclear: self("Radiation threat")
        case .unspecified: self("Air raid alert")
        }
    }

    /// The colour of an alert in words. Yellow is always stated, a level that is missing counts as red.
    func level(_ level: AlertLevel, isStated: Bool) -> String {
        level == .yellow ? self("Yellow level") : isStated ? self("Red level") : self("Level not given")
    }

    /// One word before a list of places.
    func prefix(_ threat: AlertThreat) -> String {
        switch threat {
        case .drones: self("Drones")
        case .missiles: self("Missiles")
        case .ballistic: self("Ballistic missiles")
        case .guidedBombs: self("Guided bombs")
        case .aircraft: self("Aircraft")
        case .mig31k: self("MiG-31K")
        case .airDefence: self("Air defence")
        case .artillery: self("Shelling")
        case .urbanFighting: self("Street fighting")
        case .chemical: self("Chemical threat")
        case .nuclear: self("Radiation threat")
        case .unspecified: self("Alert")
        }
    }

    /// The last known state: "Missile threat at 19:46".
    func past(_ threat: AlertThreat, at date: Date) -> String {
        let time = time(date)
        return switch threat {
        case .drones: self("Drone threat at \(time)")
        case .missiles: self("Missile threat at \(time)")
        case .ballistic: self("Ballistic threat at \(time)")
        case .guidedBombs: self("Guided bomb threat at \(time)")
        case .aircraft: self("Aircraft activity at \(time)")
        case .mig31k: self("MiG-31K airborne at \(time)")
        case .airDefence: self("Air defence active at \(time)")
        case .artillery: self("Artillery threat at \(time)")
        case .urbanFighting: self("Street fighting threat at \(time)")
        case .chemical: self("Chemical threat at \(time)")
        case .nuclear: self("Radiation threat at \(time)")
        case .unspecified: self("Air raid alert at \(time)")
        }
    }

    /// For the middle of a sentence. Names like "MiG-31K" keep their capital letters.
    func lowercasedFirst(_ text: String) -> String {
        let word = text.prefix { !$0.isWhitespace }
        return word.dropFirst().contains(where: \.isUppercase) ? text : text.prefix(1).lowercased() + text.dropFirst()
    }

    /// "Bila Tserkva and Obukhiv raions", "Brovary Raion and 3 more".
    func parts(_ places: [RegionID], _ catalog: RegionCatalog, limit: Int = 38) -> String {
        guard let first = places.first else { return "" }
        let isSame = places.allSatisfy { catalog[$0].level == catalog[first].level }
        guard places.count > 1, isSame, catalog[first].level != .oblast else { return listed(places.map { title(catalog[$0]) }, limit: limit) }
        let isRaion = catalog[first].level == .raion
        let names = places.map { title(catalog[$0]).split(separator: " ").dropLast().joined(separator: " ") }
        let list = self("\(names.dropLast().joined(separator: ", ")) and \(names.last!)")
        let all = isRaion ? self("\(list) raions") : self("\(list) hromadas")
        if all.count <= limit { return all }
        return isRaion ? raions(places.count) : communities(places.count)
    }

    /// The names that fit, then "and 4 more".
    func listed(_ names: [String], limit: Int = 36) -> String {
        var shown: [String] = []
        for name in names where shown.count < 6 {
            guard shown.isEmpty || (shown + [name]).joined(separator: ", ").count <= limit else { break }
            shown.append(name)
        }
        let rest = names.count - shown.count, list = shown.joined(separator: ", ")
        return rest > 0 ? self("\(list) and \(rest) more") : list
    }

    /// Without the word for "oblast", for lists of oblasts.
    func shortName(_ region: Region) -> String {
        let title = title(region), last = title.split(separator: " ").last
        return region.level == .oblast && title.contains(" ") ? String(title.dropLast((last?.count ?? 0) + 1)) : title
    }
}
