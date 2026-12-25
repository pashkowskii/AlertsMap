import Foundation

/// The current records and the rules by which messages change them. No clocks and no network here.
struct TargetsStore: Sendable {
    static let limit = 500
    private(set) var targets: [String: Target] = [:]
    private(set) var isTruncated = false
    private(set) var isPartlyUnreadable = false
    /// Removed records. A late message must not bring one back.
    private var removed: [String: (updatedAt: Date?, until: Date)] = [:]

    /// Returns whether anything changed.
    mutating func apply(_ frame: TargetFrame, serverNow: Date) -> Bool {
        let before = targets
        switch frame {
        case .snapshot(let list, let rejected):
            isTruncated = false
            isPartlyUnreadable = rejected >= 3 && rejected > list.count
            removed = [:]
            targets = [:]
            for target in list where !isOlder(target, than: targets[target.id]) { targets[target.id] = target }
            for id in targets.keys { if let old = before[id] { targets[id]?.firstSeen = old.firstSeen } }

        case .upsert(var target):
            removed = removed.filter { $0.value.until > serverNow }
            if let tombstone = removed[target.id] {
                guard let new = target.updatedAt, new > tombstone.updatedAt ?? .distantPast else { return false }
                removed[target.id] = nil
            }
            if let old = targets[target.id] {
                if isOlder(target, than: old) { return false }
                target.firstSeen = old.firstSeen
                if target.position == nil, !target.isAreaOnly {
                    // Something newer exists, but we could not read where.
                    targets[target.id]?.isStale = true
                    break
                }
            }
            targets[target.id] = target

        case .remove(let id):
            guard let old = targets.removeValue(forKey: id) else { return false }
            removed[id] = (old.updatedAt, serverNow.addingTimeInterval(60))

        case .heartbeat, .ignored:
            return false
        }
        dropExpired(serverNow: serverNow)
        dropOldest()
        return targets != before
    }

    mutating func dropExpired(serverNow: Date) {
        targets = targets.filter { $0.value.age(at: serverNow) <= 3600 }
    }

    /// Equal times are not older: the service changes records without touching the time.
    private func isOlder(_ new: Target, than old: Target?) -> Bool {
        guard let old = old?.updatedAt, let new = new.updatedAt else { return false }
        return new < old
    }

    private mutating func dropOldest() {
        guard targets.count > Self.limit else { return }
        isTruncated = true
        let newest = targets.values.sorted { ($1.updatedAt ?? .distantPast, $0.id) < ($0.updatedAt ?? .distantPast, $1.id) }.prefix(Self.limit)
        targets = Dictionary(uniqueKeysWithValues: newest.map { ($0.id, $0) })
    }
}
