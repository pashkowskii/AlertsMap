import AlertsCore
import AppKit
import BaseCore
import Darwin
import Testing
@testable import TargetsCore
@testable import AlertsMap

/// Opens the real window for about half a minute and measures it. Only on request, because it takes over the screen:
/// TEST_RUNNER_LIVE_WINDOW=1 TEST_RUNNER_LIVE_SAMPLES=1 xcodebuild test … -only-testing:AlertsMapTests/LiveWindow SWIFT_OPTIMIZATION_LEVEL=-O
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LIVE_WINDOW"] != nil)) struct LiveWindow {
    /// The time between the frames of the display while something moves.
    private final class Frames: NSObject {
        private var link: CADisplayLink?
        private var last: CFTimeInterval?
        private(set) var gaps: [Double] = []
        init(_ view: NSView) {
            super.init()
            link = view.displayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
        }
        @objc private func frame(_ link: CADisplayLink) {
            let now = CACurrentMediaTime()
            if let last { gaps.append((now - last) * 1000) }
            last = now
        }
        func stop() -> String {
            link?.invalidate()
            let sorted = gaps.sorted()
            guard let slowest = sorted.last else { return "no frames" }
            return String(format: "%d frames, 50 %% %.1f ms, 95 %% %.1f ms, slowest %.1f ms", sorted.count, sorted[sorted.count / 2], sorted[sorted.count * 95 / 100], slowest)
        }
    }

    private static func footprint() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }
    private static func processorTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    /// Own windows may be captured without a permission. The function is no longer in the headers.
    private static func capture(_ window: NSWindow, _ name: String) throws {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        guard let image = unsafeBitCast(symbol, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue() else { return }
        let folder = Picture.root.appending(path: "build/live")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
    }

    /// What the process does during the next seconds, into build/live.
    private static func sample(_ seconds: Int, _ name: String) {
        guard ProcessInfo.processInfo.environment["LIVE_SAMPLES"] != nil else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/sample")
        process.arguments = [String(getpid()), String(seconds), "-mayDie", "-file", Picture.root.appending(path: "build/live/\(name).txt").path]
        process.standardOutput = FileHandle.nullDevice
        try? process.run()
    }

    private static func look(_ name: String) async {
        guard ProcessInfo.processInfo.environment["LIVE_SAMPLES"] != nil else { return }
        let process = Process()
        process.executableURL = Picture.root.appending(path: "build/probe/memory.sh")
        process.arguments = [String(getpid()), name]
        try? process.run()
        while process.isRunning { await pause(100) }
    }

    private static func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    /// XCTest waits in one place, where nothing autoreleased is ever freed. This is what a running app does instead.
    private static var isRunning = false
    private static func runEvents() {
        isRunning = true
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                while isRunning {
                    autoreleasepool {
                        if let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.1), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
                    }
                }
            }
        }
    }

    private static var report: [String] = []
    private func say(_ line: String) { Self.report.append(line) }

    @Test func measure() async throws {
        Self.report = []
        Self.runEvents()
        defer { Self.isRunning = false }
        let began = CACurrentMediaTime()
        let defaults = UserDefaults.standard, wasFullScreen = defaults.object(forKey: "mapIsFullScreen")
        defaults.set(false, forKey: "mapIsFullScreen")
        defer { defaults.set(wasFullScreen, forKey: "mapIsFullScreen") }

        let alerts = AlertsModel(map: testMap, home: testMap.catalog.oblast(named: "м. Київ")?.id, time: SyntheticAttack.time)
        let snapshot = AlertsSnapshot(payload: try AlertsPayload(json: evening), catalog: testMap.catalog, now: eveningTime)
        alerts.consume(AlertsReport(snapshot: snapshot, confirmedAt: .seconds(994), confirmedWall: eveningTime, problem: nil))
        let controller = BigMapController(alerts: alerts, setup: Snapshots.setup(home: "Київ"), time: SyntheticAttack.time)
        controller.consume(SyntheticAttack.snapshot(count: 62))
        await Self.pause(500)
        say(String(format: "prepared in %.0f ms", (CACurrentMediaTime() - began) * 1000))
        let isReleased = try await use(controller)
        await Self.pause(10_000)
        say(String(format: "10 s after closing: %.0f MB", Self.footprint()))
        DetailRenderer.returnFreeMemory()
        say(String(format: "asked again for the free memory: %.0f MB", Self.footprint()))
        await Self.look("closed")
        for turn in 0..<3 {
            if turn == 2 { Self.sample(4, "again"); await Self.pause(1000) }
            await openAgain(controller)
            await Self.pause(6000)
            say(String(format: "closed again: %.0f MB", Self.footprint()))
        }
        say("the map is released: \(isReleased())")
        check(!controller.isOpen && isReleased(), "the closed map is released")
        try Self.report.joined(separator: "\n").write(to: Picture.root.appending(path: "build/live/report.txt"), atomically: true, encoding: .utf8)
    }

    /// Esc goes back step by step, the other keys work without a click.
    @Test func keys() async throws {
        Self.runEvents()
        defer { Self.isRunning = false }
        let defaults = UserDefaults.standard, wasFullScreen = defaults.object(forKey: "mapIsFullScreen")
        defaults.removeObject(forKey: "mapIsFullScreen")
        defer { defaults.set(wasFullScreen, forKey: "mapIsFullScreen") }

        let alerts = AlertsModel(map: testMap, home: testMap.catalog.oblast(named: "м. Київ")?.id, time: SyntheticAttack.time)
        let controller = BigMapController(alerts: alerts, setup: Snapshots.setup(home: "Київ"), time: SyntheticAttack.time)
        controller.consume(SyntheticAttack.snapshot(count: 62))
        check(NSApp.activationPolicy() == .accessory, "NSApp.activationPolicy() == .accessory")
        // Under XCTest macOS needs 5 s for a full screen instead of 0.6 s, and no key arrives before it is done.
        var isTurning = false
        let turns: [(Notification.Name, Bool)] = [
            (NSWindow.willEnterFullScreenNotification, true), (NSWindow.didEnterFullScreenNotification, false), (NSWindow.willExitFullScreenNotification, true), (NSWindow.didExitFullScreenNotification, false),
        ]
        let observers = turns.map { name, value in NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in MainActor.assumeIsolated { isTurning = value } } }
        defer { observers.forEach(NotificationCenter.default.removeObserver) }
        func settle() async {
            await Self.pause(700)
            while isTurning { await Self.pause(50) }
            await Self.pause(300)
        }
        controller.open()
        await settle()
        let model = try #require(controller.model), window = try #require(model.map.window)
        check(model.isFullScreen && window.styleMask.contains(.fullScreen), "the first time the map fills the display")
        check(NSApp.activationPolicy() == .regular && NSApp.mainMenu?.items.count == 4, "NSApp.activationPolicy() == .regular && NSApp.mainMenu?.items.count == 4")
        check(window.isKeyWindow && window.firstResponder === model.map, "window.isKeyWindow && window.firstResponder === model.map")

        func press(_ code: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = []) async {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            await settle()
        }
        let start = model.map.camera
        await press(24, "+", .command)
        check(model.map.camera.metresPerPoint < start.metresPerPoint * 0.6, "⌘+: \(start.metresPerPoint) → \(model.map.camera.metresPerPoint)")
        let zoomed = model.map.camera
        await press(124, "\u{F703}", [.function, .numericPad])
        check(model.map.camera.center.x > zoomed.center.x, "an arrow")
        await press(18, "1", .command)
        check(model.map.camera.metresPerPoint < zoomed.metresPerPoint, "⌘1: \(model.map.camera.metresPerPoint)")
        await press(29, "0", .command)
        check(model.isFarthest, "⌘0")
        await press(1, "s", [.command, .option])
        check(!model.isColumnOpen, "⌥⌘S")
        await press(1, "s", [.command, .option])
        check(model.isColumnOpen, "model.isColumnOpen")

        model.choose(model.rows[0].members)
        await press(53, "\u{1B}")
        check(model.chosen.isEmpty && model.isFullScreen, "the first Esc closes the card")
        await press(3, "f", [.command, .control])
        check(!model.isFullScreen && controller.isOpen, "⌃⌘F")
        await press(53, "\u{1B}")
        check(controller.isOpen, "Esc does not close a window")
        await press(3, "f", [.command, .control])
        check(model.isFullScreen, "model.isFullScreen")
        await press(53, "\u{1B}")
        check(!model.isFullScreen && controller.isOpen, "back to the window: full screen \(model.isFullScreen), open \(controller.isOpen)")
        await press(13, "w", .command)
        check(!controller.isOpen && NSApp.activationPolicy() == .accessory, "⌘W")

        // Opened straight into the full screen: Esc closes the map.
        defaults.set(true, forKey: "mapIsFullScreen")
        controller.open()
        await settle()
        let second = try #require(controller.model?.map.window)
        check(controller.model?.isFullScreen == true, "controller.model?.isFullScreen == true")
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: second.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53) { NSApp.postEvent(event, atStart: false) }
        await settle()
        check(!controller.isOpen, "!controller.isOpen")
        if controller.isOpen { controller.close() }
    }

    /// `#expect` would print every object of the expression, and a map has hundreds of megabytes of them.
    private func check(_ isTrue: Bool, _ what: String) { if !isTrue { Issue.record(Comment(rawValue: what)) } }

    private func openAgain(_ controller: BigMapController) async {
        let start = CACurrentMediaTime()
        controller.open()
        let opened = CACurrentMediaTime()
        while controller.model?.map.hasPicture != true { await Self.pause(5) }
        say(String(format: "opened again in %.0f ms, first picture after %.0f ms", (opened - start) * 1000, (CACurrentMediaTime() - start) * 1000))
        await Self.pause(2000)
        controller.close()
    }

    /// Only here something holds the window, so afterwards it is clear whether the app released it.
    private func use(_ controller: BigMapController) async throws -> () -> Bool {
        Self.sample(5, "opening")
        await Self.pause(700)
        let before = Self.footprint(), start = CACurrentMediaTime()
        controller.open()
        say(String(format: "opened in %.0f ms", (CACurrentMediaTime() - start) * 1000))
        let model = try #require(controller.model)
        while model.map.window == nil { await Self.pause(5) }
        let window = try #require(model.map.window)
        while !model.map.hasPicture { await Self.pause(5) }
        say(String(format: "first picture after %.0f ms", (CACurrentMediaTime() - start) * 1000))
        window.appearance = NSAppearance(named: .darkAqua)
        await Self.pause(1500)
        try Self.capture(window, "window")

        window.toggleFullScreen(nil)
        await Self.pause(2500)
        say("full screen \(model.isFullScreen), \(Int(window.frame.width)) × \(Int(window.frame.height)) @\(window.backingScaleFactor)x")
        try Self.capture(window, "full-screen")
        say(String(format: "memory: %.0f MB before, %.0f MB open", before, Self.footprint()))

        func moving(_ name: String, _ change: (Int) -> Void) async {
            let frames = Frames(model.map)
            for step in 0..<150 { change(step); await Self.pause(8) }
            say("\(name): \(frames.stop())")
        }
        Self.sample(2, "zoom")
        await Self.pause(700)
        await moving("zoom in") { _ in model.map.pinch(by: 1.02, at: CGPoint(x: 900, y: 450)) }
        await model.map.finishPainting()
        await Self.pause(300)
        try Self.capture(window, "town")
        await moving("move") { step in model.map.pan(byX: step < 75 ? 9 : -9, y: 3) }
        await moving("zoom out") { _ in model.map.pinch(by: 1 / 1.02, at: CGPoint(x: 900, y: 450)) }
        let flight = Frames(model.map)
        model.showHome()
        await Self.pause(900)
        say("flight: \(flight.stop())")
        model.choose(model.rows[3].members)
        await Self.pause(900)
        try Self.capture(window, "chosen")
        window.appearance = NSAppearance(named: .aqua)
        await Self.pause(900)
        try Self.capture(window, "light")
        say(String(format: "memory after moving: %.0f MB", Self.footprint()))

        let time = Self.processorTime()
        await Self.pause(6000)
        say(String(format: "still: %.1f %% of one core", (Self.processorTime() - time) / 6 * 100))

        say(String(format: "memory at rest: %.0f MB", Self.footprint()))
        await Self.look("open")
        controller.close()
        return { [weak map = model.map] in map == nil }
    }
}
