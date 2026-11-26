import SwiftUI
import Combine
import DCCEXCore

enum SideTab: String, CaseIterable, Identifiable {
    case turnouts = "Turnouts", routes = "Routes", lighting = "Lighting", tracks = "Tracks", program = "Program", console = "Console"
    var id: String { rawValue }
}

struct ContentView: View {
    @EnvironmentObject var station: Station
    @EnvironmentObject var board: ThrottleBoard
    @EnvironmentObject var discovery: Discovery
    @State private var showConnect = false
    @State private var tab: SideTab = .turnouts
    @AppStorage("lastHost") private var lastHost = ""
    @AppStorage("lastPort") private var lastPort = 2560
    @AppStorage("lastService") private var lastService = ""
    @AppStorage("autoConnect") private var autoConnect = true
    @AppStorage("lastKind") private var lastKind = ""        // usb | tcp | service
    @AppStorage("lastSerial") private var lastSerial = ""
    @State private var launched = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(showConnect: $showConnect)
            Divider()
            if let b = station.banner {
                HStack {
                    Image(systemName: "text.bubble")
                    Text(b)
                    Spacer()
                    Button { station.banner = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.yellow.opacity(0.25))
            }
            HSplitView {
                ThrottleArea()
                    .frame(minWidth: 560, idealWidth: 700)
                SidePanel(tab: $tab)
                    .frame(minWidth: 420, idealWidth: 460)
            }
        }
        .sheet(isPresented: $showConnect) { ConnectSheet(isPresented: $showConnect) }
        .onAppear(perform: launch)
        .onReceive(discovery.$found) { found in
            // Reconnect on launch to a station found by name last time.
            guard autoConnect, lastKind == "service", !lastService.isEmpty, station.link == .disconnected,
                  let f = found.first(where: { $0.name == lastService }) else { return }
            station.connect(to: f.endpoint, label: f.name)
            showConnect = false
        }
    }

    private func launch() {
        guard !launched else { return }
        launched = true
        station.autoReconnect = autoConnect
        guard autoConnect else { showConnect = true; return }
        switch lastKind {
        case "usb" where !lastSerial.isEmpty:
            station.connectSerial(path: lastSerial)
        case "tcp" where !lastHost.isEmpty:
            station.connect(host: lastHost, port: lastPort)
        case "service" where !lastService.isEmpty:
            discovery.start()      // connects in onReceive when the station is found
        default:
            showConnect = true
        }
    }
}

// MARK: - Top bar

struct TopBar: View {
    @EnvironmentObject var station: Station
    @Binding var showConnect: Bool

    private var connected: Bool { station.link.isConnected }

    var body: some View {
        HStack(spacing: 14) {
            Button { showConnect = true } label: {
                HStack(spacing: 6) {
                    Circle().fill(statusColour).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(station.link.summary).font(.callout).lineLimit(1)
                        if connected && !station.state.version.isEmpty {
                            Text("EX-CommandStation \(station.state.version) · \(station.state.board) · \(station.state.shield)")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .help("Connection settings")

            Spacer()

            Group {
                PowerButton(title: "Main", on: station.state.mainOn) {
                    station.send(.power(on: !station.state.mainOn, target: .main))
                }
                PowerButton(title: "Prog", on: station.state.progOn && !station.state.joined) {
                    station.send(.power(on: !(station.state.progOn && !station.state.joined), target: .prog))
                }
                PowerButton(title: "Join", on: station.state.joined) {
                    // <1 PROG> clears JOIN and leaves the programming track powered.
                    station.send(station.state.joined ? .power(on: true, target: .prog) : .power(on: true, target: .join))
                }
                .help("Drive the programming track as part of the main line")
                Button("All off") { station.send(.power(on: false, target: .all)) }
            }
            .disabled(!connected)

            Button {
                station.send(.emergencyStopAll)
            } label: {
                Label("STOP ALL", systemImage: "exclamationmark.octagon.fill")
                    .font(.headline)
                    .padding(.horizontal, 10).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(!connected)
            .help("Emergency stop every loco (Esc)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var statusColour: Color {
        switch station.link {
        case .connected: return .green
        case .connecting: return .orange
        case .failed: return .red
        case .disconnected: return .gray
        }
    }
}

struct PowerButton: View {
    let title: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "power").foregroundColor(on ? .green : .secondary)
                Text(title)
            }
            .frame(minWidth: 56)
        }
        .buttonStyle(.bordered)
        .tint(on ? Color.green : nil)
        .help(on ? "\(title) power is on – click to switch off" : "\(title) power is off – click to switch on")
    }
}

// MARK: - Connect sheet

struct ConnectSheet: View {
    @EnvironmentObject var station: Station
    @EnvironmentObject var discovery: Discovery
    @Binding var isPresented: Bool
    @AppStorage("lastHost") private var lastHost = ""
    @AppStorage("lastPort") private var lastPort = 2560
    @AppStorage("lastService") private var lastService = ""
    @AppStorage("autoConnect") private var autoConnect = true
    @AppStorage("stopOnQuit") private var stopOnQuit = true
    @AppStorage("lastKind") private var lastKind = ""
    @AppStorage("lastSerial") private var lastSerial = ""
    @AppStorage("connectMode") private var mode = "usb"
    @State private var host = ""
    @State private var port = "2560"
    @State private var serialDevices: [SerialDevice] = []
    private let rescan = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect to EX-CommandStation").font(.title2.bold())

            Picker("", selection: $mode) {
                Text("USB cable").tag("usb")
                Text("Network (WiFi / Ethernet)").tag("network")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: mode) { m in if m == "network" { discovery.start() } }

            if mode == "usb" { usbSection } else { networkSection }

            Toggle("Reconnect automatically (and on launch)", isOn: $autoConnect)
                .onChange(of: autoConnect) { v in station.autoReconnect = v }
            Toggle("Stop my locos when I quit", isOn: $stopOnQuit)

            HStack {
                if station.link != .disconnected {
                    Button("Disconnect") { station.disconnect() }
                }
                Spacer()
                Button("Close") { isPresented = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 580)
        .onAppear {
            host = lastHost.isEmpty ? "192.168.4.1" : lastHost
            port = String(lastPort)
            station.autoReconnect = autoConnect
            serialDevices = SerialDevice.list()
            if mode == "network" { discovery.start() }
        }
        .onReceive(rescan) { _ in if mode == "usb" { serialDevices = SerialDevice.list() } }
    }

    private var usbSection: some View {
        GroupBox("USB serial ports") {
            VStack(alignment: .leading, spacing: 6) {
                if serialDevices.isEmpty {
                    Text("No USB serial ports found. Plug the command station into the Mac; this list updates by itself.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(serialDevices) { d in
                    HStack {
                        Image(systemName: "cable.connector")
                        Text(d.name).lineLimit(1)
                        Spacer()
                        Button("Connect") {
                            lastSerial = d.path
                            lastKind = "usb"
                            station.connectSerial(path: d.path)
                            isPresented = false
                        }
                    }
                }
                Text("115200 baud. Close the Arduino IDE Serial Monitor first – only one program can use the port. A Mega or Uno restarts when the port opens (track power goes off), so give it a few seconds.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    @ViewBuilder
    private var networkSection: some View {
            GroupBox("Found on this network") {
                VStack(alignment: .leading, spacing: 6) {
                    if discovery.found.isEmpty {
                        Text(discovery.status.isEmpty ? "Searching…" : discovery.status)
                            .foregroundStyle(.secondary)
                        Text("Command stations advertise themselves as WiThrottle services. If yours is in access-point mode, join its DCCEX_… WiFi network on this Mac first.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(discovery.found) { f in
                        HStack {
                            Image(systemName: "dot.radiowaves.left.and.right")
                            Text(f.name)
                            Spacer()
                            Button("Connect") {
                                lastService = f.name
                                lastKind = "service"
                                station.connect(to: f.endpoint, label: f.name)
                                isPresented = false
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox("Connect by address") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("Host or IP, e.g. 192.168.4.1 or dccex.local", text: $host)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(connectManual)
                        TextField("Port", text: $port)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 70)
                        Button("Connect", action: connectManual).keyboardShortcut(.defaultAction)
                    }
                    Text("WiFi access-point mode: 192.168.4.1. Home WiFi or Ethernet: the IP address the command station prints at start-up (or IP_ADDRESS in config.h). Port 2560 unless you changed IP_PORT. macOS asks once to allow local network access – choose Allow.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(4)
            }
    }

    private func connectManual() {
        let p = Int(port) ?? 2560
        lastHost = host.trimmingCharacters(in: .whitespaces)
        lastPort = p
        lastService = ""
        lastKind = "tcp"
        station.connect(host: lastHost, port: p)
        isPresented = false
    }
}
