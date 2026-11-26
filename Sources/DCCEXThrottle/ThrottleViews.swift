import SwiftUI
import DCCEXCore

struct ThrottleArea: View {
    @EnvironmentObject var board: ThrottleBoard

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Throttles").font(.headline)
                Text("⌘↑ ⌘↓ speed · ⌘← ⌘→ direction · ⌘. stop · ⌘0–9 functions · ⌘] next · Esc stops everything")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button {
                    board.addSlot()
                } label: { Label("Add throttle", systemImage: "plus") }
                .disabled(board.slots.count >= ThrottleBoard.maxSlots)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(board.slots) { slot in
                        ThrottlePanel(slot: slot)
                            .frame(width: 330)
                    }
                }
                .padding(10)
            }
        }
    }
}

struct ThrottlePanel: View {
    let slot: ThrottleSlot
    @EnvironmentObject var station: Station
    @EnvironmentObject var board: ThrottleBoard
    @State private var addressText = ""
    @State private var dragSpeed: Double? = nil

    private var cab: Int? { slot.cab }
    private var loco: LocoState? { cab.map { station.state.locos[$0] ?? LocoState(cab: $0) } }
    private var roster: RosterEntry? { cab.flatMap { station.state.roster[$0] } }
    private var isActive: Bool { board.activeID == slot.id }
    private var connected: Bool { station.link.isConnected }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()
            if cab == nil {
                selector
            } else {
                controls
                Divider()
                FunctionGrid(cab: cab!, labels: roster?.functions ?? [])
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isActive ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: isActive ? 2 : 1)
        )
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { board.activeID = slot.id })
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(roster?.title ?? (cab.map { "Loco \($0)" } ?? "No loco"))
                    .font(.title3.bold()).lineLimit(1)
                if let cab {
                    Text("DCC address \(cab)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if cab != nil {
                Button("Release") { release() }
                    .help("Stop this loco and free the throttle")
            }
            if board.slots.count > 1 {
                Button { releaseThen { board.removeSlot(slot.id) } } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Remove this throttle")
            }
        }
    }

    // MARK: Loco selection

    private var selector: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("DCC address (1–10239)", text: $addressText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(selectTyped)
                Button("Select", action: selectTyped)
                    .disabled(Int(addressText) == nil)
            }
            if !station.state.rosterList.isEmpty {
                Text("Roster").font(.subheadline.bold())
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(station.state.rosterList) { e in
                            Button { select(e.id) } label: {
                                HStack {
                                    Image(systemName: "tram.fill")
                                    Text(e.title)
                                    Spacer()
                                    Text("\(e.id)").foregroundStyle(.secondary).monospacedDigit()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 3)
                            .disabled(inUseElsewhere(e.id))
                        }
                    }
                }
                .frame(maxHeight: 260)
            } else if connected {
                Text("No roster on the command station. Add ROSTER(...) lines to myAutomation.h to name your locos and functions, or just type an address.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let recent = board.recentCabs.filter { station.state.roster[$0] == nil }
            if !recent.isEmpty {
                Text("Recent").font(.subheadline.bold())
                HStack {
                    ForEach(recent.prefix(6), id: \.self) { c in
                        Button("\(c)") { select(c) }.disabled(inUseElsewhere(c))
                    }
                }
            }
        }
    }

    private func inUseElsewhere(_ c: Int) -> Bool {
        board.slots.contains { $0.id != slot.id && $0.cab == c }
    }

    private func selectTyped() {
        guard let c = Int(addressText.trimmingCharacters(in: .whitespaces)), (1...10239).contains(c) else { return }
        select(c)
        addressText = ""
    }

    private func select(_ c: Int) {
        guard !inUseElsewhere(c) else { return }
        board.assign(c, to: slot.id)
        station.send(.requestLoco(c))   // <t cab> asks the CS for current speed/functions
    }

    private func release() { releaseThen {} }

    private func releaseThen(_ then: () -> Void) {
        if let cab, let l = loco, connected, l.speed > 0 {
            station.setThrottle(cab: cab, speed: 0, forward: l.forward)
        }
        board.assign(nil, to: slot.id)
        then()
    }

    // MARK: Driving controls

    private var displayedSpeed: Double { dragSpeed ?? Double(loco?.speed ?? 0) }

    private var controls: some View {
        HStack(alignment: .top, spacing: 14) {
            VerticalSpeedSlider(value: displayedSpeed, onChange: { v in
                dragSpeed = v
                drive(Int(v.rounded()))
            }, onEnd: { v in
                drive(Int(v.rounded()))
                dragSpeed = nil
            })
            .frame(height: 240)
            .disabled(!connected)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(displayedSpeed.rounded()))")
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("/ 126").foregroundStyle(.secondary)
                }
                if loco?.emergencyStopped == true {
                    Label("Emergency stopped", systemImage: "exclamationmark.octagon.fill")
                        .foregroundColor(.red).font(.caption.bold())
                }

                HStack(spacing: 6) {
                    directionButton(forward: false)
                    directionButton(forward: true)
                }

                HStack(spacing: 6) {
                    Button("−10") { step(-10) }
                    Button("−1") { step(-1) }
                    Button("+1") { step(1) }
                    Button("+10") { step(10) }
                }
                .buttonStyle(.bordered)

                Button {
                    drive(0)
                } label: {
                    Text("STOP").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    if let cab, let l = loco { station.setThrottle(cab: cab, speed: -1, forward: l.forward) }
                } label: {
                    Text("Emergency stop").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .help("DCC emergency stop for this loco only")

                if let l = loco, !l.inReminders {
                    Text("Not yet driven from any throttle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(!connected)
        }
    }

    private func directionButton(forward: Bool) -> some View {
        let selected = (loco?.forward ?? true) == forward
        return Button {
            guard let cab, let l = loco else { return }
            station.setThrottle(cab: cab, speed: l.speed, forward: forward)
        } label: {
            Label(forward ? "Forward" : "Reverse", systemImage: forward ? "arrowtriangle.right.fill" : "arrowtriangle.left.fill")
                .labelStyle(.titleAndIcon)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(selected ? Color.accentColor : nil)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
    }

    private func step(_ d: Int) {
        guard let l = loco else { return }
        drive(max(0, min(126, l.speed + d)))
    }

    private func drive(_ speed: Int) {
        guard let cab else { return }
        board.activeID = slot.id
        station.setThrottle(cab: cab, speed: speed, forward: loco?.forward ?? true)
    }
}

// MARK: - Speed slider

struct VerticalSpeedSlider: View {
    var value: Double                 // 0...126
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let h = max(geo.size.height, 1)
            let frac = min(max(value / 126, 0), 1)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15))
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: [.green, .yellow, .orange], startPoint: .bottom, endPoint: .top))
                    .frame(height: h * frac)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.primary)
                    .frame(height: 6)
                    .padding(.horizontal, 3)
                    .offset(y: -(h * frac) + 3)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in onChange(Self.value(at: g.location.y, height: h)) }
                    .onEnded { g in onEnd(Self.value(at: g.location.y, height: h)) }
            )
        }
        .frame(width: 58)
        .accessibilityLabel("Speed")
        .accessibilityValue("\(Int(value)) of 126")
    }

    private static func value(at y: CGFloat, height: CGFloat) -> Double {
        let v = (1 - Double(y / height)) * 126
        return min(max(v, 0), 126)
    }
}

// MARK: - Functions

struct FunctionGrid: View {
    let cab: Int
    let labels: [FunctionLabel]
    @EnvironmentObject var station: Station
    @AppStorage("showAllFunctions") private var showAll = true

    private var entries: [FunctionLabel] {
        let named = labels.filter { !$0.label.isEmpty }
        if !named.isEmpty && !showAll { return named }
        return (0...28).map { n in
            if let l = labels.first(where: { $0.number == n }) { return l }
            return FunctionLabel(number: n, label: n == 0 ? "Lights" : "", momentary: false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Functions").font(.subheadline.bold())
                Spacer()
                if labels.contains(where: { !$0.label.isEmpty }) {
                    Toggle("Show all", isOn: $showAll).toggleStyle(.checkbox).font(.caption)
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 6)], spacing: 6) {
                    ForEach(entries) { f in
                        FunctionButton(function: f, on: station.state.locos[cab]?.isOn(f.number) ?? false) { on in
                            station.setFunction(cab: cab, number: f.number, on: on)
                        }
                    }
                }
            }
        }
        .disabled(!station.link.isConnected)
    }
}

struct FunctionButton: View {
    let function: FunctionLabel
    let on: Bool
    let set: (Bool) -> Void
    @State private var pressing = false

    var body: some View {
        if function.momentary {
            face.gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !pressing { pressing = true; set(true) } }
                    .onEnded { _ in pressing = false; set(false) }
            )
            .help("F\(function.number) – hold to sound")
        } else {
            face.onTapGesture { set(!on) }
                .help("F\(function.number) – click to toggle")
        }
    }

    private var face: some View {
        VStack(spacing: 1) {
            Text("F\(function.number)").font(.caption2).monospacedDigit().opacity(0.75)
            Text(function.label.isEmpty ? " " : function.label).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 38)
        .padding(.horizontal, 2)
        .foregroundColor(on ? .white : .primary)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor : Color.secondary.opacity(0.14)))
        .overlay(alignment: .topTrailing) {
            if function.momentary {
                Image(systemName: "hand.point.up.left.fill").font(.system(size: 8)).padding(3).opacity(0.6)
            }
        }
        .contentShape(Rectangle())
    }
}
