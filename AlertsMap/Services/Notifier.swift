import AlertsCore
import AppKit
import BaseCore
import Observation
import UserNotifications

/// Banners from the system, sounds from the app itself: those also play in "Do Not Disturb".
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let preferences: Preferences
    let player = SoundPlayer()
    private var center: UNUserNotificationCenter { .current() }
    var onOpen: () -> Void = {}
    /// Topics known to have no message. Asking macOS every 15 seconds would be wasted work.
    private var withdrawn: Set<String> = []

    init(preferences: Preferences) {
        self.preferences = preferences
        super.init()
        center.delegate = self
    }

    func announce(_ message: Announcement) {
        if let sound = message.sound, preferences.plays(sound) { player.play(sound) }
        withdrawn.remove(message.topic)
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.interruptionLevel = message.isUrgent ? .timeSensitive : .active
        center.add(UNNotificationRequest(identifier: message.topic, content: content, trigger: nil))
    }

    /// The connection is back, so its message is no longer true.
    func withdraw(_ topic: String) {
        if withdrawn.insert(topic).inserted { center.removeDeliveredNotifications(withIdentifiers: [topic]) }
    }

    enum Permission { case notAsked, allowed, denied }

    func permission() async -> Permission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    func ask() async { _ = try? await center.requestAuthorization(options: [.alert]) }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await opened()
    }

    private func opened() { onOpen() }
}

/// Simple tones made by the app. They are not like the siren, so nobody takes one for the other.
@Observable
final class SoundPlayer: NSObject, NSSoundDelegate {
    private struct Note { var frequency: Double; var seconds: Double }
    /// What the settings play right now.
    private(set) var preview: Preferences.Sound?
    @ObservationIgnored private var playing: NSSound?

    func toggle(_ sound: Preferences.Sound) {
        if preview == sound { stop() } else { play(sound); preview = sound }
    }

    func stop() {
        playing?.stop()
        playing = nil
        preview = nil
    }

    nonisolated func sound(_ sound: NSSound, didFinishPlaying isComplete: Bool) {
        let id = ObjectIdentifier(sound)
        Task { @MainActor in if self.playing.map(ObjectIdentifier.init) == id { self.preview = nil } }
    }

    /// A real alert replaces a preview.
    func play(_ sound: Preferences.Sound) {
        stop()
        let (notes, volume): ([Note], Float) = switch sound {
        case .red: (Array(repeating: [Note(frequency: 988, seconds: 0.22), Note(frequency: 740, seconds: 0.22), Note(frequency: 988, seconds: 0.22), Note(frequency: 0, seconds: 0.3)], count: 3).flatMap(\.self), 1)
        case .yellow: ([Note(frequency: 740, seconds: 0.18), Note(frequency: 880, seconds: 0.3)], 0.7)
        case .part: ([Note(frequency: 587, seconds: 0.3)], 0.35)
        case .clear: ([Note(frequency: 659, seconds: 0.18), Note(frequency: 523, seconds: 0.18), Note(frequency: 392, seconds: 0.4)], 0.6)
        }
        playing = NSSound(data: Self.wave(notes))
        playing?.volume = volume
        playing?.delegate = self
        playing?.play()
    }

    /// A WAV file in memory: 44.1 kHz, 16 bits, one channel.
    private static func wave(_ notes: [Note]) -> Data {
        let rate = 44_100.0
        var samples: [Int16] = []
        for note in notes {
            let count = Int(note.seconds * rate), edge = 0.012 * rate
            for i in 0..<count {
                let t = Double(i) / rate * note.frequency * 2 * .pi
                let fade = min(1, Double(i) / edge, Double(count - i) / edge)
                samples.append(Int16((sin(t) + 0.35 * sin(2 * t) + 0.2 * sin(3 * t)) / 1.55 * fade * 30_000))
            }
        }
        var data = Data()
        func add(_ value: some FixedWidthInteger) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: "RIFF".utf8); add(36 + bytes); data.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate) * 2); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: "data".utf8); add(bytes)
        for sample in samples { add(sample) }
        return data
    }
}
