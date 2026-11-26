import SwiftUI
import DCCEXCore

struct SidePanel: View {
    @Binding var tab: SideTab

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(SideTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            Divider()
            Group {
                switch tab {
                case .turnouts: TurnoutsView()
                case .routes: RoutesView()
                case .lighting: LightingView()
                case .tracks: TracksView()
                case .program: ProgrammingView()
                case .console: ConsoleView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Turnouts

struct TurnoutsView: View {
    @EnvironmentObject var station: Station
    @State private var filter = ""
    @State private var manualID = ""

    private var items: [TurnoutState] {
        let f = filter.lowercased()
        return station.state.turnoutList.filter { f.isEmpty || $0.description.lowercased().contains(f) || "\($0.id)".contains(f) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Filter", text: $filter).textFieldStyle(.roundedBorder)
                Divider().frame(height: 18)
                TextField("ID", text: $manualID).textFieldStyle(.roundedBorder).frame(width: 60)
                Button("Close") { if let id = Int(manualID) { station.setTurnout(id, thrown: false) } }
                Button("Throw") { if let id = Int(manualID) { station.setTurnout(id, thrown: true) } }
            }
            .disabled(!station.link.isConnected)
            .padding(10)
            if items.isEmpty {
                EmptyNote(text: station.link.isConnected
                          ? "No turnouts defined. Define them in myAutomation.h (TURNOUT, SERVO_TURNOUT, PIN_TURNOUT…) and they appear here with their descriptions."
                          : "Connect to a command station to see its turnouts.")
            } else {
                List(items) { t in
                    HStack {
                        Text("\(t.id)").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                        Text(t.description.isEmpty ? "Turnout \(t.id)" : t.description).lineLimit(1)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { t.thrown ?? false },
                            set: { station.setTurnout(t.id, thrown: $0) })) {
                            Text("Closed").tag(false)
                            Text("Thrown").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 140)
                        .opacity(t.thrown == nil ? 0.5 : 1)
                    }
                }
            }
        }
        .disabled(false)
    }
}

// MARK: - Routes and automations

struct RoutesView: View {
    @EnvironmentObject var station: Station
    @EnvironmentObject var board: ThrottleBoard

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button("Pause all") { station.send(.pauseAll) }
                Button("Resume all") { station.send(.resumeAll) }
                Spacer()
                if let cab = board.activeCab {
                    Text("Automations hand off loco \(cab)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Select a loco on a throttle to run automations").font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(!station.link.isConnected)
            .padding(10)
            if station.state.routeList.isEmpty {
                EmptyNote(text: station.link.isConnected
                          ? "No routes or automations. ROUTE(id, \"description\") and AUTOMATION(id, \"description\") in myAutomation.h appear here."
                          : "Connect to a command station to see its routes.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                        ForEach(station.state.routeList) { r in
                            Button { run(r) } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: r.kind == .automation ? "play.circle" : "point.topleft.down.curvedto.point.bottomright.up")
                                    Text(r.title).font(.callout).multilineTextAlignment(.center).lineLimit(2)
                                    Text(r.kind == .automation ? "Automation \(r.id)" : "Route \(r.id)")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 64)
                            }
                            .buttonStyle(.bordered)
                            .tint(r.state == 1 ? Color.green : nil)
                            .disabled(!station.link.isConnected || r.isDisabled || (r.kind == .automation && board.activeCab == nil))
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func run(_ r: RouteState) {
        if r.kind == .automation, let cab = board.activeCab {
            station.send(.startAutomation(id: r.id, cab: cab))
        } else {
            station.send(.startRoute(r.id))
        }
    }
}

// MARK: - Lighting

/// Lighting circuits are virtual turnouts on the command station (ids 9000–9999, Thrown = on),
/// switched by EXRAIL ONTHROW/ONCLOSE handlers in myAutomation.h.
struct LightingView: View {
    @EnvironmentObject var station: Station

    private var lights: [TurnoutState] { station.state.lightList }
    private var scenes: [RouteState] { station.state.lightSceneList }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Trackside lighting").font(.headline)
                Spacer()
                Button("All on") { setAll(true) }
                Button("All off") { setAll(false) }
            }
            .disabled(!station.link.isConnected || lights.isEmpty)
            .padding(10)

            if lights.isEmpty {
                EmptyNote(text: station.link.isConnected
                          ? "No lighting circuits on the command station yet. They are defined in myAutomation.h as VIRTUAL_TURNOUT(9001, \"Light: …\") with ONTHROW/ONCLOSE handlers – see the lighting set-up guide."
                          : "Connect to the command station to see its lighting circuits.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(lights) { l in LightRow(light: l) }

                        if !scenes.isEmpty {
                            Text("Scenes").font(.subheadline.bold()).padding(.top, 8)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                                ForEach(scenes) { r in
                                    Button { station.send(.startRoute(r.id)) } label: {
                                        Label(r.sceneTitle, systemImage: "lightbulb.2")
                                            .frame(maxWidth: .infinity, minHeight: 36)
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(!station.link.isConnected || r.isDisabled)
                                }
                            }
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func setAll(_ on: Bool) {
        for l in lights where l.isLightOn != on { station.setTurnout(l.id, thrown: on) }
    }
}

struct LightRow: View {
    let light: TurnoutState
    @EnvironmentObject var station: Station

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: light.isLightOn ? "lightbulb.fill" : "lightbulb")
                .font(.title2)
                .foregroundColor(light.isLightOn ? .yellow : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(light.lightTitle).lineLimit(2)
                Text(light.thrown == nil ? "State unknown" : (light.isLightOn ? "On" : "Off"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { light.isLightOn },
                set: { station.setTurnout(light.id, thrown: $0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!station.link.isConnected)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(light.isLightOn ? Color.yellow.opacity(0.12) : Color.secondary.opacity(0.06)))
        .help("Lighting circuit \(light.id)")
    }
}

// MARK: - Tracks

struct TracksView: View {
    @EnvironmentObject var station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Track outputs and current").font(.headline)
                Spacer()
                Button("Refresh") {
                    station.send(.trackModes)
                    station.send(.gauges)
                    station.send(.currents)
                }
            }
            .disabled(!station.link.isConnected)
            .padding(10)
            if station.state.trackList.isEmpty {
                EmptyNote(text: "Connect to a command station to see its track outputs.")
            } else {
                List(station.state.trackList) { t in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Track \(t.letter)").font(.headline)
                            Text(t.mode.isEmpty ? "–" : t.mode + (t.dcAddress.map { " (cab \($0))" } ?? ""))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if t.mode != "NONE" && !t.mode.isEmpty {
                                Toggle("Power", isOn: Binding(
                                    get: { t.powered ?? false },
                                    set: { station.send(.raw("\($0 ? 1 : 0) \(t.letter)")) }))
                                .toggleStyle(.switch)
                            }
                        }
                        currentBar(t)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    @ViewBuilder
    private func currentBar(_ t: TrackState) -> some View {
        if let c = t.currentmA {
            if c < 0 {
                Label("Overload – short circuit tripped", systemImage: "bolt.trianglebadge.exclamationmark.fill")
                    .foregroundColor(.red)
            } else {
                let trip = Double(max(t.tripmA ?? 0, 1))
                ProgressView(value: min(Double(c), trip), total: trip) {
                    Text("\(c) mA" + (t.tripmA.map { " of \($0) mA trip" } ?? ""))
                        .font(.caption).monospacedDigit()
                }
                .tint(Double(c) / trip > 0.8 ? .red : (Double(c) / trip > 0.5 ? .orange : .green))
            }
        }
    }
}

// MARK: - Programming

struct ProgrammingView: View {
    @EnvironmentObject var station: Station
    @EnvironmentObject var board: ThrottleBoard
    @State private var newAddress = ""
    @State private var cv = ""
    @State private var value = ""
    @State private var pomCab = ""
    @State private var pomCV = ""
    @State private var pomValue = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let r = station.programmingResult {
                    HStack {
                        Image(systemName: "info.circle")
                        Text(r).textSelection(.enabled)
                        Spacer()
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.12)))
                }

                GroupBox("Programming track") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Put one loco on the programming track. The command station powers it for each read or write.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Read address") { busy(); station.send(.readAddress) }
                            Spacer()
                            TextField("New address", text: $newAddress).textFieldStyle(.roundedBorder).frame(width: 110)
                            Button("Write address") {
                                if let a = Int(newAddress), (1...10239).contains(a) { busy(); station.send(.writeAddress(a)) }
                            }
                        }
                        HStack {
                            TextField("CV", text: $cv).textFieldStyle(.roundedBorder).frame(width: 70)
                            TextField("Value", text: $value).textFieldStyle(.roundedBorder).frame(width: 70)
                            Button("Read CV") { if let c = Int(cv), (1...1024).contains(c) { busy(); station.send(.readCV(c)) } }
                            Button("Write CV") {
                                if let c = Int(cv), let v = Int(value), (1...1024).contains(c), (0...255).contains(v) {
                                    busy(); station.send(.writeCV(cv: c, value: v))
                                }
                            }
                        }
                        Text("Writing the address also clears any consist (CV19) and sets short/long addressing in CV29.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(4)
                }

                AckPanel()

                GroupBox("Programming on the main (POM)") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Writes a CV to a loco anywhere on the main line. DCC gives no read-back on the main, so check the result by driving.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            TextField("Loco", text: $pomCab).textFieldStyle(.roundedBorder).frame(width: 70)
                            TextField("CV", text: $pomCV).textFieldStyle(.roundedBorder).frame(width: 70)
                            TextField("Value", text: $pomValue).textFieldStyle(.roundedBorder).frame(width: 70)
                            Button("Write") {
                                if let c = Int(pomCab), let cvn = Int(pomCV), let v = Int(pomValue), (0...255).contains(v) {
                                    station.send(.writeCVMain(cab: c, cv: cvn, value: v))
                                    station.programmingResult = "Sent CV \(cvn) = \(v) to loco \(c) on the main"
                                }
                            }
                        }
                    }
                    .padding(4)
                }
            }
            .padding(10)
            .disabled(!station.link.isConnected)
        }
        .onAppear { if pomCab.isEmpty, let c = board.activeCab { pomCab = String(c) } }
    }

    private func busy() {
        station.programmingResult = "Working…"
        station.clearAckAnalysis()
    }
}

// MARK: - ACK diagnostics and tuning

struct AckPanel: View {
    @EnvironmentObject var station: Station
    @AppStorage("ackDiagOnConnect") private var diagOnConnect = false
    @State private var limit = ""
    @State private var minUs = ""
    @State private var maxUs = ""
    @State private var retry = ""
    @State private var fine = ""

    var body: some View {
        GroupBox("Decoder acknowledgement (ACK)") {
            VStack(alignment: .leading, spacing: 10) {
                Text("A decoder answers a read by briefly running its motor. The command station counts it as an ACK if the current rises by at least the limit and the pulse lasts between the minimum and maximum time. Diagnostics are sent over USB only.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Toggle("Show ACK diagnostics", isOn: Binding(
                        get: { station.ackDiagnosticsOn },
                        set: { station.setAckDiagnostics($0) }))
                    Spacer()
                    Toggle("Turn on when connecting", isOn: $diagOnConnect).toggleStyle(.checkbox).font(.caption)
                }

                if let v = station.ack.verdict(current: station.ackSettings) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(v.summary).font(.callout.bold())
                        Text(v.detail).font(.caption).fixedSize(horizontal: false, vertical: true)
                        if station.ackSettings.fineTenthsmA > 0, !station.ack.fine.isEmpty {
                            Text(fineSummary)
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if let b = station.ack.baselinemA, let p = station.ack.peakmA {
                            Text("Resting \(b) mA · peak \(p) mA · \(station.ack.ackCount) ACK / \(station.ack.noAckCount) no-ACK checks")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if let sug = v.suggestion {
                            Button(sug.fineTenthsmA > 0
                                   ? "Use suggested settings (fine \(formatTenths(sug.fineTenthsmA)) mA, retry \(sug.retry))"
                                   : "Use suggested settings (limit \(sug.limitmA) mA, \(sug.minPulseUs)–\(sug.maxPulseUs) µs, retry \(sug.retry))") {
                                station.ackSettings = sug
                                loadFields()
                                station.sendAckSettings()
                                station.clearAckAnalysis()
                            }
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.12)))
                } else if station.ackDiagnosticsOn {
                    Text("Diagnostics on – now press Read address.").font(.caption).foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    field("Limit mA", $limit, width: 60)
                    field("Min µs", $minUs, width: 70)
                    field("Max µs", $maxUs, width: 70)
                    field("Retry", $retry, width: 40)
                    field("Fine mA", $fine, width: 60)
                }
                fineStatus
                HStack {
                    Button("Apply") {
                        var s = station.ackSettings
                        if let v = Int(limit), (1...500).contains(v) { s.limitmA = v }
                        if let v = Int(minUs), (100...100_000).contains(v) { s.minPulseUs = v }
                        if let v = Int(maxUs), (100...200_000).contains(v) { s.maxPulseUs = v }
                        if let v = Int(retry), (0...255).contains(v) { s.retry = v }
                        let f = fine.trimmingCharacters(in: .whitespaces)
                        if f.isEmpty { s.fineTenthsmA = 0 }
                        else if let d = Double(f), d >= 0, d <= 50 { s.fineTenthsmA = Int((d * 10).rounded()) }
                        station.ackSettings = s
                        loadFields()
                        station.sendAckSettings()
                    }
                    Button("Firmware defaults") {
                        station.ackSettings = .firmwareDefaults
                        loadFields()
                        station.sendAckSettings()
                    }
                    Spacer()
                    Text("Re-sent on every connect").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(4)
        }
        .onAppear(perform: loadFields)
    }

    private func field(_ title: String, _ text: Binding<String>, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            TextField(title, text: text).textFieldStyle(.roundedBorder).frame(width: width)
        }
    }

    private func loadFields() {
        let s = station.ackSettings
        limit = String(s.limitmA); minUs = String(s.minPulseUs); maxUs = String(s.maxPulseUs); retry = String(s.retry)
        fine = s.fineTenthsmA > 0 ? formatTenths(s.fineTenthsmA) : ""
    }

    private var fineSummary: String {
        let a = station.ack
        let rises: [String] = a.fine.suffix(24).map { f in (f.acked ? "✓" : "") + formatTenths(f.riseTenths) }
        return "Fine mode: \(a.fineAckCount) ACK / \(a.fineNoAckCount) no-ACK · rises (mA): " + rises.joined(separator: " ")
    }

    @ViewBuilder
    private var fineStatus: some View {
        switch station.firmwareHasFineAck {
        case .some(true):
            Label(station.ackSettings.fineTenthsmA > 0
                  ? "FINE ACK firmware fitted – averaged detection on at \(formatTenths(station.ackSettings.fineTenthsmA)) mA (Limit is not used)"
                  : "FINE ACK firmware fitted – enter Fine mA (start at 1.5) to use averaged detection",
                  systemImage: "checkmark.seal")
                .font(.caption).foregroundColor(.green)
        case .some(false):
            Label("Standard firmware – Fine mA needs the modified CommandStation_EX (FINE ACK) flashed to the Arduino",
                  systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
        case .none:
            EmptyView()
        }
    }
}

// MARK: - Console

struct ConsoleView: View {
    @EnvironmentObject var station: Station
    @State private var command = ""
    @AppStorage("hidePolling") private var hidePolling = true
    @AppStorage("hideDiagnostics") private var hideNoise = false

    private var lines: [LogLine] {
        station.log.filter { l in
            if hidePolling && l.isPolling { return false }
            if hideNoise && l.kind == .noise { return false }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("Hide current polling", isOn: $hidePolling).toggleStyle(.checkbox)
                Toggle("Hide non-protocol text", isOn: $hideNoise).toggleStyle(.checkbox)
                Spacer()
                Button("Clear") { station.clearLog() }
            }
            .font(.caption)
            .padding(8)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(lines) { l in
                            HStack(alignment: .top, spacing: 6) {
                                Text(Self.time.string(from: l.time)).foregroundStyle(.secondary)
                                Text(prefix(l.kind)).foregroundColor(colour(l.kind))
                                Text(l.text).foregroundColor(colour(l.kind)).textSelection(.enabled)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .id(l.id)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: station.log.count) { _ in
                    if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            Divider()
            HStack {
                TextField("Command, e.g. <s> or JT or D CMD ON", text: $command)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(sendCommand)
                Button("Send", action: sendCommand)
            }
            .disabled(!station.link.isConnected)
            .padding(8)
        }
    }

    private func sendCommand() {
        let t = command.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        station.send(.raw(t))
        command = ""
    }

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()

    private func prefix(_ k: LogLine.Kind) -> String {
        switch k { case .tx: return "→"; case .rx: return "←"; case .noise: return "·"; case .info: return "i"; case .error: return "!" }
    }
    private func colour(_ k: LogLine.Kind) -> Color {
        switch k { case .tx: return .blue; case .rx: return .primary; case .noise: return .secondary; case .info: return .teal; case .error: return .red }
    }
}

struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)
            .padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
