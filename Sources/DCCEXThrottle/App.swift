import SwiftUI
import AppKit
import DCCEXCore

@main
struct DCCEXThrottleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var station = Station()
    @StateObject private var board = ThrottleBoard()
    @StateObject private var discovery = Discovery()

    var body: some Scene {
        Window("DCC-EX Throttle", id: "main") {
            ContentView()
                .environmentObject(station)
                .environmentObject(board)
                .environmentObject(discovery)
                .frame(minWidth: 1020, minHeight: 660)
                .onAppear {
                    AppDelegate.station = station
                    AppDelegate.board = board
                }
        }
        .commands {
            ThrottleCommands(station: station, board: board)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var station: Station?
    static weak var board: ThrottleBoard?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Stop the locos this Mac is driving before quitting, so nothing runs away unattended.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let stopOnQuit = UserDefaults.standard.object(forKey: "stopOnQuit") as? Bool ?? true
        guard stopOnQuit, let station = Self.station, let board = Self.board, station.link.isConnected else {
            return .terminateNow
        }
        for cab in board.slots.compactMap(\.cab) {
            let fwd = station.state.locos[cab]?.forward ?? true
            station.send(.throttle(cab: cab, speed: 0, forward: fwd))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

struct ThrottleCommands: Commands {
    @ObservedObject var station: Station
    @ObservedObject var board: ThrottleBoard

    private var canDrive: Bool { station.link.isConnected && board.activeCab != nil }

    var body: some Commands {
        CommandMenu("Throttle") {
            Button("Faster") { nudge(4) }
                .keyboardShortcut(.upArrow, modifiers: .command).disabled(!canDrive)
            Button("Slower") { nudge(-4) }
                .keyboardShortcut(.downArrow, modifiers: .command).disabled(!canDrive)
            Button("Forward") { setDirection(true) }
                .keyboardShortcut(.rightArrow, modifiers: .command).disabled(!canDrive)
            Button("Reverse") { setDirection(false) }
                .keyboardShortcut(.leftArrow, modifiers: .command).disabled(!canDrive)
            Button("Stop loco") { stop() }
                .keyboardShortcut(".", modifiers: .command).disabled(!canDrive)
            Divider()
            ForEach(0..<10, id: \.self) { n in
                Button("Toggle F\(n)") { toggle(n) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
                    .disabled(!canDrive)
            }
            Divider()
            Button("Next throttle") { cycleThrottle() }
                .keyboardShortcut("]", modifiers: .command)
        }
        CommandMenu("Layout") {
            Button("Emergency stop all locos") { station.send(.emergencyStopAll) }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!station.link.isConnected)
            Divider()
            Button("Track power on") { station.send(.power(on: true, target: .all)) }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!station.link.isConnected)
            Button("Track power off") { station.send(.power(on: false, target: .all)) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!station.link.isConnected)
            Divider()
            Button("Refresh roster, turnouts and routes") { station.refreshLayout() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!station.link.isConnected)
            Button("Disconnect") { station.disconnect() }
                .disabled(station.link == .disconnected)
        }
    }

    private func current() -> (Int, LocoState)? {
        guard let cab = board.activeCab else { return nil }
        return (cab, station.state.locos[cab] ?? LocoState(cab: cab))
    }
    private func nudge(_ d: Int) {
        guard case let (cab, l)? = current() else { return }
        station.setThrottle(cab: cab, speed: max(0, min(126, l.speed + d)), forward: l.forward)
    }
    private func setDirection(_ fwd: Bool) {
        guard case let (cab, l)? = current() else { return }
        station.setThrottle(cab: cab, speed: l.speed, forward: fwd)
    }
    private func stop() {
        guard case let (cab, l)? = current() else { return }
        station.setThrottle(cab: cab, speed: 0, forward: l.forward)
    }
    private func toggle(_ n: Int) {
        guard case let (cab, l)? = current() else { return }
        station.setFunction(cab: cab, number: n, on: !l.isOn(n))
    }
    private func cycleThrottle() {
        guard !board.slots.isEmpty else { return }
        let i = board.slots.firstIndex { $0.id == board.activeID } ?? -1
        board.activeID = board.slots[(i + 1) % board.slots.count].id
    }
}
