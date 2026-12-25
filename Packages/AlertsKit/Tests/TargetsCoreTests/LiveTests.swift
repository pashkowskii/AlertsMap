import BaseCore
import Foundation
import Testing
import TestSupport
@testable import TargetsCore

/// Talks to the real NEPTUN. Runs only on request: LIVE=1 swift test --filter LiveTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] == "1")) struct LiveTests {
    @Test(.timeLimit(.minutes(1))) func connects() async throws {
        let client = Neptun.client(catalog: catalog, userAgent: "AlertsMap/1.0"), start = ContinuousClock.now
        await client.setWanted(true)
        for await snapshot in client.snapshots where snapshot.confirmedAt != nil {
            print("LIVE after \(ContinuousClock.now - start): \(snapshot.targets.count) targets, unreadable: \(snapshot.isPartlyUnreadable)")
            for target in snapshot.targets.prefix(5) { print("LIVE", target.kind, target.place.title(in: .ukrainian) ?? "-", target.isUnconfirmed) }
            break
        }
        await client.stop()
    }
}
