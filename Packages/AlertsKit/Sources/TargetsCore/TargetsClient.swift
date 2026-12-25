import BaseCore
import Foundation

/// Keeps the connection to NEPTUN while somebody looks at the map. It cannot reach anything about alerts.
public actor TargetsClient {
    static let linger = Duration.seconds(60)
    static let silence = Duration.seconds(30)
    static let firstSnapshot = Duration.seconds(15)
    static let publishEvery = Duration.seconds(2)
    static let pollEvery = Duration.seconds(15)
    static let pauses: [Double] = [1, 2, 4, 8, 15, 30, 60]

    /// For one consumer.
    public nonisolated let snapshots: AsyncStream<TargetsSnapshot>
    private let output: AsyncStream<TargetsSnapshot>.Continuation
    private let connect: @Sendable () -> any MessageSocket
    private let rest: any HTTPTransport
    private let decoder: TargetDecoder
    private let userAgent: String
    private let time: TimeSource
    private let jitter: @Sendable () -> Double

    private var snapshot = TargetsSnapshot()
    private var store = TargetsStore()
    private var isWanted = false
    /// Grows with every start and stop. Work of an older one is thrown away.
    private var generation = 0

    private var loop, nap, watchdog, fallback, lingering, delayedOutput: Task<Void, Never>?
    private var socket: (any MessageSocket)?
    private var attempt = 0
    private var isHurried = false
    private var openedAt = Duration.zero
    private var lastFrameAt = Duration.zero
    private var liveSince: Duration?
    private var snapshotsRead = 0
    private var lastOutput: Duration?
    private var clockSamples: [Double] = []
    private var etag: String?
    private var lastReply: (epoch: String?, seq: Int?)

    init(
        connect: @escaping @Sendable () -> any MessageSocket, rest: any HTTPTransport, catalog: RegionCatalog, userAgent: String,
        time: TimeSource = .live, jitter: @escaping @Sendable () -> Double = { .random(in: 0.8...1.2) }
    ) {
        self.connect = connect
        self.rest = rest
        self.userAgent = userAgent
        self.time = time
        self.jitter = jitter
        decoder = TargetDecoder(catalog: catalog)
        (snapshots, output) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    // MARK: Commands

    /// The panel is open and the layer is on. After `false` the connection stays for a minute, so reopening is instant.
    public func setWanted(_ wanted: Bool) {
        isWanted = wanted
        lingering?.cancel()
        lingering = nil
        if wanted { return start() }
        guard loop != nil else { return }
        lingering = Task { [time] in
            guard (try? await time.sleep(Self.linger, .seconds(5))) != nil, !Task.isCancelled else { return }
            if !isWanted { stop() }
        }
    }

    /// The layer was switched off, or the Mac goes to sleep.
    public func stop() {
        generation += 1
        for task in [loop, nap, watchdog, fallback, lingering, delayedOutput] { task?.cancel() }
        (loop, nap, watchdog, fallback, lingering, delayedOutput) = (nil, nil, nil, nil, nil, nil)
        socket?.close()
        socket = nil
        store = TargetsStore()
        snapshot = TargetsSnapshot()
        clockSamples = []
        etag = nil
        lastReply = (nil, nil)
        attempt = 0
        publish()
    }

    /// The Mac woke up, the network changed, or the person asked for it.
    public func retryNow(dropsConnection: Bool) {
        guard isWanted else { return }
        guard loop != nil else { return start() }
        attempt = 0
        if dropsConnection {
            isHurried = true
            socket?.close()
        }
        nap?.cancel()
    }

    // MARK: Connection

    private func start() {
        guard loop == nil else { return }
        generation += 1
        snapshot.isOn = true
        publish()
        loop = Task { [generation] in await run(generation) }
    }

    private func run(_ generation: Int) async {
        while generation == self.generation {
            let socket = connect()
            self.socket = socket
            isHurried = false
            openedAt = time.uptime()
            liveSince = nil
            watch(socket, generation)
            let pauseAtLeast = await read(socket, generation)
            socket.close()
            guard generation == self.generation else { return }
            watchdog?.cancel()

            // Only a connection that worked for a while proves that the server is well.
            if let liveSince, time.uptime() - liveSince >= .seconds(30) { attempt = 0 }
            liveSince = nil
            var pause = Duration.seconds(Self.pauses[min(attempt, Self.pauses.count - 1)] * jitter())
            attempt += 1
            if let pauseAtLeast { pause = max(pause, pauseAtLeast) }
            if !snapshot.hasFailed || snapshot.isRefused != (pauseAtLeast != nil) {
                snapshot.hasFailed = true
                snapshot.isRefused = pauseAtLeast != nil
                publish()
            }
            if isHurried { continue }
            startFallback(generation)
            let nap = Task { [time, pause] in _ = try? await time.sleep(pause, .milliseconds(100)) }
            self.nap = nap
            await nap.value
        }
    }

    /// Reads until the connection ends. Returns the least pause before the next one if the server asked to slow down.
    private func read(_ socket: any MessageSocket, _ generation: Int) async -> Duration? {
        var badInARow = 0, second = Duration.zero, inSecond = 0, busySeconds = 0
        while true {
            let data: Data
            do { data = try await socket.receive() } catch SocketFailure.refused(let retryAfter) {
                return max(.seconds(60), retryAfter ?? .zero)
            } catch { return nil }
            guard generation == self.generation else { return nil }

            lastFrameAt = time.uptime()
            if lastFrameAt - second >= .seconds(1) {
                busySeconds = inSecond > 200 && lastFrameAt - second < .seconds(2) ? busySeconds + 1 : 0
                (second, inSecond) = (lastFrameAt, 0)
            }
            inSecond += 1
            if busySeconds >= 5 { return .seconds(60) }

            do {
                let frame = try decoder.frame(data, clock: serverNow)
                badInARow = 0
                receive(frame)
            } catch {
                badInARow += 1
                if badInARow == 3 { return nil }
            }
        }
    }

    private func receive(_ frame: TargetFrame) {
        // Before the first full list a change says nothing.
        if case .snapshot = frame {
            snapshotsRead += 1
            fallback?.cancel()
            fallback = nil
            if liveSince == nil { liveSince = lastFrameAt }
        } else if liveSince == nil { return }

        let isFirst = snapshot.confirmedAt == nil || snapshot.hasFailed
        snapshot.confirmedAt = lastFrameAt
        snapshot.hasFailed = false
        snapshot.isRefused = false
        let changed = store.apply(frame, serverNow: serverNow(TargetFrameTime(sentAt: nil, isPrompt: false)))
        if isFirst { publish() } else if changed || frame == .heartbeat { publishSoon() }
    }

    /// Two missed heartbeats mean that the connection is dead, even if it looks open.
    private func watch(_ socket: any MessageSocket, _ generation: Int) {
        watchdog?.cancel()
        watchdog = Task { [time] in
            while !Task.isCancelled {
                let deadline = liveSince == nil ? openedAt + Self.firstSnapshot : lastFrameAt + Self.silence
                let left = deadline - time.uptime()
                guard left > .zero else { return socket.close() }
                _ = try? await time.sleep(left, .milliseconds(500))
            }
        }
    }

    // MARK: Requests while there is no connection

    private func startFallback(_ generation: Int) {
        guard fallback == nil else { return }
        fallback = Task { [time] in
            while !Task.isCancelled {
                await poll(generation)
                _ = try? await time.sleep(Self.pollEvery, .seconds(1))
            }
        }
    }

    private func poll(_ generation: Int) async {
        var request = Neptun.request(Neptun.threats, userAgent: userAgent)
        request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        let started = time.uptime(), read = snapshotsRead
        guard let (data, response) = try? await rest.data(for: request), !Task.isCancelled,
              generation == self.generation, read == snapshotsRead else { return }

        if response.statusCode == 200, let reply = try? decoder.reply(data, clock: replyClock) {
            if reply.epoch != nil, reply.epoch == lastReply.epoch, let new = reply.seq, let old = lastReply.seq, new < old { return }
            lastReply = (reply.epoch, reply.seq)
            etag = response.value(forHTTPHeaderField: "ETag")
            _ = store.apply(.snapshot(reply.targets, rejected: reply.rejected), serverNow: serverNow(TargetFrameTime(sentAt: nil, isPrompt: false)))
        } else if response.statusCode != 304 || snapshot.confirmedAt == nil {
            return
        }
        snapshot.confirmedAt = started
        publish()
    }

    // MARK: Clock

    /// The best sample is the one that travelled the shortest time.
    private func serverNow(_ frame: TargetFrameTime) -> Date {
        let uptime = time.uptime().seconds
        if frame.isPrompt, let sentAt = frame.sentAt {
            clockSamples = clockSamples.suffix(7) + [sentAt.timeIntervalSince1970 - uptime]
            snapshot.serverStart = clockSamples.max().map(Date.init(timeIntervalSince1970:))
        }
        return snapshot.serverNow(uptime: time.uptime()) ?? time.wall()
    }

    /// Replies come through a cache and are some seconds old, so they set the clock only when nothing better is known.
    private func replyClock(_ serverTime: Date?) -> Date {
        if clockSamples.isEmpty, let serverTime { snapshot.serverStart = serverTime.addingTimeInterval(-time.uptime().seconds) }
        return snapshot.serverNow(uptime: time.uptime()) ?? time.wall()
    }

    // MARK: Output

    /// The first change goes out at once, the next ones together two seconds later.
    private func publishSoon() {
        guard delayedOutput == nil else { return }
        let wait = (lastOutput ?? .seconds(-60)) + Self.publishEvery - time.uptime()
        guard wait > .zero else { return publish() }
        delayedOutput = Task { [time] in
            guard (try? await time.sleep(wait, .milliseconds(200))) != nil, !Task.isCancelled else { return }
            publish()
        }
    }

    private func publish() {
        delayedOutput?.cancel()
        delayedOutput = nil
        lastOutput = time.uptime()
        if snapshot.isOn {
            if snapshot.serverStart == nil { snapshot.serverStart = time.wall().addingTimeInterval(-time.uptime().seconds) }
            store.dropExpired(serverNow: serverNow(TargetFrameTime(sentAt: nil, isPrompt: false)))
        }
        snapshot.targets = store.targets.values.sorted { $0.id < $1.id }
        snapshot.isTruncated = store.isTruncated
        snapshot.isPartlyUnreadable = store.isPartlyUnreadable
        output.yield(snapshot)
    }
}
