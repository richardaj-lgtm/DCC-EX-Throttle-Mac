// TCP link to an EX-CommandStation over WiFi (native DCC-EX protocol, default port 2560),
// plus the observable layout state the views draw from.

import Foundation
import Network
import DCCEXCore

struct LogLine: Identifiable {
    enum Kind { case tx, rx, noise, info, error }
    let id = UUID()
    let time = Date()
    let kind: Kind
    let text: String
    var isPolling: Bool { text == "<JI>" || text.hasPrefix("<jI") }
}

enum LinkState: Equatable {
    case disconnected
    case connecting(String)
    case connected(String)
    case failed(String)

    var isConnected: Bool { if case .connected = self { return true }; return false }
    var summary: String {
        switch self {
        case .disconnected: return "Not connected"
        case .connecting(let l): return "Connecting to \(l)…"
        case .connected(let l): return "Connected to \(l)"
        case .failed(let e): return "Connection failed: \(e)"
        }
    }
}

@MainActor
final class Station: ObservableObject {
    @Published private(set) var link: LinkState = .disconnected
    @Published private(set) var state = StationState()
    @Published private(set) var log: [LogLine] = []
    @Published var programmingResult: String? = nil
    @Published var banner: String? = nil
    @Published var autoReconnect = true
    @Published private(set) var ack = AckAnalysis()
    @Published private(set) var ackDiagnosticsOn = false
    /// nil = unknown, true = command station answered "Ack fine…" (modified firmware), false = asked and got nothing
    @Published private(set) var firmwareHasFineAck: Bool? = nil
    private var fineProbe: DispatchWorkItem?
    @Published var ackSettings: AckSettings = Station.loadAckSettings() { didSet { saveAckSettings() } }

    private enum Target { case tcp(NWEndpoint), serial(String) }
    private var connection: NWConnection?
    private var serial: SerialPort?
    private var target: Target?
    private var serialStartup: DispatchWorkItem?
    @Published private(set) var isSerial = false
    private var endpointLabel = ""
    private var splitter = FrameSplitter()
    private let netQueue = DispatchQueue(label: "dccex.network")
    private var pollTimer: Timer?
    private var reconnectWork: DispatchWorkItem?
    private var userClosed = false

    // Paced queue for bulk queries, so a Mega + ESP-01 is not flooded with roster/turnout requests.
    private var slowQueue: [Command] = []
    private var slowTimer: Timer?

    // Throttle rate limiting: the slider can generate hundreds of events a second.
    private var pendingThrottle: [Int: Command] = [:]
    private var lastThrottleSend: [Int: Date] = [:]
    private var throttleTimer: Timer?
    private let throttleInterval: TimeInterval = 0.08

    // MARK: Connect / disconnect

    func connect(host: String, port: Int) {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, let p = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            link = .failed("Enter a host name or IP address")
            return
        }
        connect(to: .hostPort(host: NWEndpoint.Host(h), port: p), label: "\(h):\(port)")
    }

    func connect(to endpoint: NWEndpoint, label: String) {
        tearDown()
        userClosed = false
        target = .tcp(endpoint)
        endpointLabel = label
        open()
    }

    /// USB serial. Opening the port resets an Uno/Mega (DTR), so the first queries wait for it to boot.
    func connectSerial(path: String) {
        tearDown()
        userClosed = false
        target = .serial(path)
        endpointLabel = (path as NSString).lastPathComponent.replacingOccurrences(of: "cu.", with: "") + " (USB)"
        open()
    }

    func disconnect() {
        userClosed = true
        reconnectWork?.cancel()
        tearDown()
        link = .disconnected
        info("Disconnected")
    }

    private func open() {
        guard let target else { return }
        switch target {
        case .tcp(let endpoint): openTCP(endpoint)
        case .serial(let path): openSerial(path)
        }
    }

    private func openSerial(_ path: String) {
        isSerial = true
        link = .connecting(endpointLabel)
        info("Opening \(path) at 115200 baud")
        let port = SerialPort(path: path, queue: netQueue)
        port.onData = { [weak self, weak port] data in
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in
                guard let self, let port, self.serial === port else { return }
                self.ingest(text)
                // The firmware prints its <iDCC-EX ...> banner when it has finished booting.
                // ...then give it half a second to finish starting before the queries go out.
                if self.serialStartup != nil, text.contains("<iDCC-EX") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.fireSerialStartup() }
                }
            }
        }
        port.onClose = { [weak self, weak port] reason in
            Task { @MainActor in
                guard let self, let port, self.serial === port else { return }
                self.lost(reason)
            }
        }
        do {
            try port.open()
        } catch {
            link = .failed(error.localizedDescription)
            self.error(error.localizedDescription)
            scheduleReconnect()
            return
        }
        serial = port
        state = StationState()
        splitter = FrameSplitter()
        link = .connected(endpointLabel)
        info("Port open – waiting for the command station to start")
        // Mega/Uno reboot on open; ESP32/Nano Every usually don't. Send queries on the boot banner
        // or after 4 s, whichever comes first.
        let w = DispatchWorkItem { [weak self] in Task { @MainActor in self?.fireSerialStartup() } }
        serialStartup = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
    }

    private func fireSerialStartup() {
        guard let w = serialStartup else { return }
        w.cancel()
        serialStartup = nil
        guard link.isConnected else { return }
        for q in initialQueries { send(q) }
        applyAckSettingsOnConnect()
        startPolling()
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.link.isConnected else { return }
                self.send(.currents)
            }
        }
    }

    private func openTCP(_ endpoint: NWEndpoint) {
        isSerial = false
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        tcp.connectionTimeout = 8
        let params = NWParameters(tls: nil, tcp: tcp)
        let c = NWConnection(to: endpoint, using: params)
        connection = c
        link = .connecting(endpointLabel)
        info("Connecting to \(endpointLabel)")
        c.stateUpdateHandler = { [weak self] st in
            Task { @MainActor in self?.handle(st, for: c) }
        }
        c.start(queue: netQueue)
    }

    private func tearDown() {
        pollTimer?.invalidate(); pollTimer = nil
        slowTimer?.invalidate(); slowTimer = nil
        throttleTimer?.invalidate(); throttleTimer = nil
        slowQueue.removeAll()
        pendingThrottle.removeAll()
        serialTimer?.invalidate(); serialTimer = nil
        serialQueue.removeAll()
        serialStartup?.cancel(); serialStartup = nil
        serial?.close(); serial = nil
        if let c = connection {
            c.stateUpdateHandler = nil
            c.cancel()
        }
        connection = nil
    }

    private func handle(_ st: NWConnection.State, for c: NWConnection) {
        guard c === connection else { return }
        switch st {
        case .ready:
            link = .connected(endpointLabel)
            info("Connected to \(endpointLabel)")
            state = StationState()
            splitter = FrameSplitter()
            receive(on: c)
            for q in initialQueries { send(q) }
            applyAckSettingsOnConnect()
            startPolling()
        case .waiting(let err):
            lost("\(err.localizedDescription)")
        case .failed(let err):
            lost("\(err.localizedDescription)")
        case .cancelled:
            break
        default:
            break
        }
    }

    private func lost(_ reason: String) {
        tearDown()
        link = .failed(reason)
        error("Link lost: \(reason)")
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard autoReconnect, !userClosed, target != nil else { return }
        reconnectWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.userClosed, !self.link.isConnected else { return }
                self.open()
            }
        }
        reconnectWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
        info("Retrying in 3 s…")
    }

    private func receive(on c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, err in
            Task { @MainActor in
                guard let self, c === self.connection else { return }
                if let data, !data.isEmpty {
                    self.ingest(String(decoding: data, as: UTF8.self))
                }
                if let err {
                    self.lost(err.localizedDescription)
                } else if isComplete {
                    self.lost("Closed by the command station")
                } else {
                    self.receive(on: c)
                }
            }
        }
    }

    // MARK: Incoming

    private func ingest(_ text: String) {
        for piece in splitter.feed(text) {
            switch piece {
            case .noise(let n):
                append(.noise, n)
            case .frame(let f):
                append(.rx, "<\(f)>")
                let m = ProtocolParser.parse(f)
                let follow = state.apply(m)
                for cmd in follow { enqueueSlow(cmd) }
                react(to: m)
            }
        }
    }

    private func react(to m: StationMessage) {
        switch m {
        case .addressRead(let a):
            programmingResult = a < 0 ? "Read address failed (no loco on the programming track, or no ACK)" : "Loco address: \(a)"
        case .addressReadLongUnsupported(let a):
            programmingResult = "Decoder reports long address \(a), which this command station cannot use as long"
        case .addressWritten(let a):
            programmingResult = a < 0 ? "Write address failed" : "Address written: \(a)"
        case let .cvResult(cv, v):
            programmingResult = v < 0 ? "CV \(cv): failed" : "CV \(cv) = \(v)"
        case let .cvBitResult(cv, b, v):
            programmingResult = v < 0 ? "CV \(cv) bit \(b): failed" : "CV \(cv) bit \(b) = \(v)"
        case .message(let t):
            banner = t
        case .diagnostic(let t):
            if t.hasPrefix("Ack diag") { ackDiagnosticsOn = t.hasSuffix("on") }
            if t.hasPrefix("Ack fine") { firmwareHasFineAck = true; fineProbe?.cancel(); fineProbe = nil }
            ack.feed(t)
        default:
            break
        }
    }

    // MARK: Outgoing

    func send(_ cmd: Command) {
        guard link.isConnected else { return }
        let text = cmd.text
        if serial != nil {
            append(.tx, text)
            enqueueSerial(text, cmd: cmd)
            return
        }
        guard let c = connection else { return }
        append(.tx, text)
        c.send(content: Data((text + "\n").utf8), completion: .contentProcessed { [weak self] err in
            if let err { Task { @MainActor in self?.error("Send failed: \(err.localizedDescription)") } }
        })
    }

    // MARK: USB serial pacing
    //
    // An Arduino Mega has a 64-byte serial receive buffer and reads it between other work, so a
    // burst of commands (the start-up queries, or the five ACK settings) overflows it and the
    // later commands arrive garbled or not at all. Over USB, commands therefore go one at a time,
    // `serialGap` apart. Stops and power-off jump the queue; a newer speed for a loco replaces
    // one still waiting.

    private struct SerialLine { let text: String; let throttleCab: Int? }
    private var serialQueue: [SerialLine] = []
    private var serialTimer: Timer?
    private var lastSerialWrite = Date.distantPast
    private let serialGap: TimeInterval = 0.06

    private func enqueueSerial(_ text: String, cmd: Command) {
        var cab: Int? = nil
        var urgent = false
        switch cmd {
        case .emergencyStopAll: urgent = true
        case .power(false, _): urgent = true
        case let .throttle(c, speed, _):
            cab = c
            urgent = speed <= 0
            serialQueue.removeAll { $0.throttleCab == c }   // only the newest speed matters
        default: break
        }
        let line = SerialLine(text: text, throttleCab: cab)
        if urgent { serialQueue.insert(line, at: 0) } else { serialQueue.append(line) }
        pumpSerial()
    }

    private func pumpSerial() {
        guard let serial, link.isConnected else { serialQueue.removeAll(); return }
        if !serialQueue.isEmpty, Date().timeIntervalSince(lastSerialWrite) >= serialGap {
            serial.write(Data((serialQueue.removeFirst().text + "\n").utf8))
            lastSerialWrite = Date()
        }
        if serialQueue.isEmpty {
            serialTimer?.invalidate(); serialTimer = nil
        } else if serialTimer == nil {
            serialTimer = Timer.scheduledTimer(withTimeInterval: serialGap, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.pumpSerial() }
            }
        }
    }

    private func enqueueSlow(_ cmd: Command) {
        slowQueue.append(cmd)
        guard slowTimer == nil else { return }
        slowTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] t in
            Task { @MainActor in
                guard let self else { t.invalidate(); return }
                if self.slowQueue.isEmpty || !self.link.isConnected {
                    self.slowTimer?.invalidate(); self.slowTimer = nil
                    return
                }
                self.send(self.slowQueue.removeFirst())
            }
        }
    }

    /// Throttle command with rate limiting; the last value always gets through.
    func setThrottle(cab: Int, speed: Int, forward: Bool) {
        let cmd = Command.throttle(cab: cab, speed: speed, forward: forward)
        // Optimistic local update so the UI tracks the slider without waiting for the echo.
        var l = state.locos[cab] ?? LocoState(cab: cab)
        l.speed = max(0, speed); l.forward = forward; l.emergencyStopped = speed < 0
        state.locos[cab] = l

        let now = Date()
        if speed <= 0 || now.timeIntervalSince(lastThrottleSend[cab] ?? .distantPast) >= throttleInterval {
            pendingThrottle[cab] = nil
            lastThrottleSend[cab] = now
            send(cmd)
            return
        }
        pendingThrottle[cab] = cmd
        guard throttleTimer == nil else { return }
        throttleTimer = Timer.scheduledTimer(withTimeInterval: throttleInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.throttleTimer = nil
                let pending = self.pendingThrottle
                self.pendingThrottle.removeAll()
                for (cab, c) in pending {
                    self.lastThrottleSend[cab] = Date()
                    self.send(c)
                }
            }
        }
    }

    func setFunction(cab: Int, number: Int, on: Bool) {
        var l = state.locos[cab] ?? LocoState(cab: cab)
        if on { l.functions |= (1 << UInt32(number)) } else { l.functions &= ~(1 << UInt32(number)) }
        state.locos[cab] = l
        send(.function(cab: cab, number: number, on: on))
    }

    func setTurnout(_ id: Int, thrown: Bool) {
        send(.turnout(id: id, thrown: thrown))
    }

    func refreshLayout() {
        for q in initialQueries { send(q) }
    }

    func clearLog() { log.removeAll() }

    // MARK: ACK (programming track) diagnostics

    func setAckDiagnostics(_ on: Bool) {
        send(.raw("D ACK \(on ? "ON" : "OFF")"))
        ackDiagnosticsOn = on
    }

    func clearAckAnalysis() { ack.reset() }

    func sendAckSettings() {
        for c in ackSettings.commands { send(c) }
        // Standard firmware ignores <D ACK FINE n> silently; the modified one replies "Ack fine …".
        if firmwareHasFineAck != true {
            fineProbe?.cancel()
            let w = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self, self.firmwareHasFineAck != true, self.link.isConnected else { return }
                    self.firmwareHasFineAck = false
                }
            }
            fineProbe = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
        }
    }

    /// The firmware forgets ACK tuning on every restart (and a Mega restarts when USB opens).
    private func applyAckSettingsOnConnect() {
        ackDiagnosticsOn = false
        firmwareHasFineAck = nil
        // Always send: this also tells us whether the FINE ACK firmware is fitted.
        sendAckSettings()
        if UserDefaults.standard.bool(forKey: "ackDiagOnConnect") { setAckDiagnostics(true) }
    }

    nonisolated private static func loadAckSettings() -> AckSettings {
        let d = UserDefaults.standard
        var s = AckSettings()
        if d.object(forKey: "ackLimit") != nil { s.limitmA = d.integer(forKey: "ackLimit") }
        if d.object(forKey: "ackMin") != nil { s.minPulseUs = d.integer(forKey: "ackMin") }
        if d.object(forKey: "ackMax") != nil { s.maxPulseUs = d.integer(forKey: "ackMax") }
        if d.object(forKey: "ackRetry") != nil { s.retry = d.integer(forKey: "ackRetry") }
        if d.object(forKey: "ackFine") != nil { s.fineTenthsmA = d.integer(forKey: "ackFine") }
        return s
    }

    private func saveAckSettings() {
        let d = UserDefaults.standard
        d.set(ackSettings.limitmA, forKey: "ackLimit")
        d.set(ackSettings.minPulseUs, forKey: "ackMin")
        d.set(ackSettings.maxPulseUs, forKey: "ackMax")
        d.set(ackSettings.retry, forKey: "ackRetry")
        d.set(ackSettings.fineTenthsmA, forKey: "ackFine")
    }

    // MARK: Log

    private func append(_ kind: LogLine.Kind, _ text: String) {
        log.append(LogLine(kind: kind, text: text))
        if log.count > 3000 { log.removeFirst(log.count - 2500) }
    }
    private func info(_ t: String) { append(.info, t) }
    private func error(_ t: String) { append(.error, t) }
}
