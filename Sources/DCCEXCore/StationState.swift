// Pure state model of the command station, updated from parsed broadcasts.
// Kept free of UI frameworks so it can be unit tested on any platform.

import Foundation

public struct LocoState: Equatable {
    public var cab: Int
    public var speed: Int = 0          // 0...126
    public var forward: Bool = true
    public var emergencyStopped = false
    public var functions: UInt32 = 0
    public var inReminders = false     // slot >= 0 in the CS speed table

    public init(cab: Int) { self.cab = cab }

    public func isOn(_ fn: Int) -> Bool { fn >= 0 && fn < 32 && (functions >> UInt32(fn)) & 1 == 1 }
}

public struct TurnoutState: Equatable, Identifiable {
    public let id: Int
    public var description: String = ""
    public var thrown: Bool? = nil
    public init(id: Int) { self.id = id }
}

/// Lighting convention shared with myAutomation.h: ids 9000–9999, or a description starting "Light".
public let lightingIDs = 9000...9999

func isLightingDescription(_ d: String) -> Bool {
    d.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("light")
}

/// "Light: Circuit A - station platform" -> "Circuit A - station platform"
public func lightingTitle(_ d: String, fallback: String) -> String {
    var t = d.trimmingCharacters(in: .whitespaces)
    for p in ["lights:", "light:", "lights -", "light -", "lights", "light"] where t.lowercased().hasPrefix(p) {
        t = String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        break
    }
    return t.isEmpty ? fallback : t
}

extension TurnoutState {
    public var isLighting: Bool { lightingIDs.contains(id) || isLightingDescription(description) }
    public var isLightOn: Bool { thrown == true }
    public var lightTitle: String { lightingTitle(description, fallback: "Light \(id)") }
}

public struct RouteState: Equatable, Identifiable {
    public let id: Int
    public var kind: RouteKind = .unknown
    public var description: String = ""
    public var caption: String? = nil
    public var state: Int = 0          // 0 inactive, 1 active, 2 hidden, 4 disabled
    public init(id: Int) { self.id = id }
    public var isHidden: Bool { state == 2 }
    public var isDisabled: Bool { state == 4 }
    public var title: String { caption ?? (description.isEmpty ? "\(kind == .automation ? "Automation" : "Route") \(id)" : description) }
    public var isLighting: Bool { lightingIDs.contains(id) || isLightingDescription(description) }
    public var sceneTitle: String { caption ?? lightingTitle(description, fallback: "Scene \(id)") }
}

public struct RosterEntry: Equatable, Identifiable {
    public let id: Int                 // DCC address
    public var name: String = ""
    public var functionMap: String = ""
    public init(id: Int) { self.id = id }
    public var functions: [FunctionLabel] { parseFunctionMap(functionMap) }
    public var title: String { name.isEmpty ? "Loco \(id)" : name }
}

public struct TrackState: Equatable, Identifiable {
    public var id: String { letter }
    public let letter: String          // A...H
    public var mode: String = ""       // MAIN, PROG, DC, DCX, NONE, BOOST...
    public var dcAddress: Int? = nil
    public var powered: Bool? = nil
    public var currentmA: Int? = nil   // -1 = overload
    public var tripmA: Int? = nil
    public init(letter: String) { self.letter = letter }
}

public struct StationState: Equatable {
    public var version = ""
    public var board = ""
    public var shield = ""
    public var powerAll: Int? = nil    // 0 off, 1 on, 2 mixed
    public var mainOn = false
    public var progOn = false
    public var joined = false
    public var locos: [Int: LocoState] = [:]
    public var turnouts: [Int: TurnoutState] = [:]
    public var turnoutOrder: [Int] = []
    public var routes: [Int: RouteState] = [:]
    public var routeOrder: [Int] = []
    public var roster: [Int: RosterEntry] = [:]
    public var rosterOrder: [Int] = []
    public var tracks: [String: TrackState] = [:]
    public var sensors: [Int: Bool] = [:]
    public var lastMessage: String? = nil
    public var clockMinutes: Int? = nil
    public var clockRate: Int? = nil

    public init() {}

    public var trackList: [TrackState] { tracks.values.sorted { $0.letter < $1.letter } }
    /// Real turnouts only – lighting circuits (ids 9000–9999 or "Light…" descriptions) are listed separately.
    public var turnoutList: [TurnoutState] { turnoutOrder.compactMap { turnouts[$0] }.filter { !$0.isLighting } }
    public var routeList: [RouteState] { routeOrder.compactMap { routes[$0] }.filter { !$0.isHidden && !$0.isLighting } }
    /// Lighting circuits: virtual turnouts on the command station, Thrown = on.
    public var lightList: [TurnoutState] { turnoutOrder.compactMap { turnouts[$0] }.filter(\.isLighting) }
    /// Lighting scenes: routes in the lighting id range or described "Light…".
    public var lightSceneList: [RouteState] { routeOrder.compactMap { routes[$0] }.filter { !$0.isHidden && $0.isLighting } }
    public var rosterList: [RosterEntry] { rosterOrder.compactMap { roster[$0] } }

    /// Applies a message; returns any follow-up commands needed (e.g. detail requests for new list entries).
    @discardableResult
    public mutating func apply(_ m: StationMessage) -> [Command] {
        var follow: [Command] = []
        switch m {
        case let .status(v, b, s, _):
            version = v; board = b; shield = s
        case let .powerAll(st):
            powerAll = st
            if st == 0 { mainOn = false; progOn = false; joined = false }
            if st == 0 || st == 1 { for k in tracks.keys { tracks[k]?.powered = st == 1 } }
        case let .powerTrack(on, track):
            switch track {
            case "MAIN": mainOn = on
            case "PROG": progOn = on
            case "JOIN": joined = on; if on { mainOn = true; progOn = true }
            default:
                if track.count == 1 {
                    // A power broadcast lists every track (A first), then <p0|1>, then only the
                    // MAIN/PROG/JOIN lines that are ON. So track A starts a fresh picture.
                    if track == "A" { mainOn = false; progOn = false; joined = false }
                    if tracks[track] == nil { tracks[track] = TrackState(letter: track) }
                    tracks[track]?.powered = on
                    if on, let mode = tracks[track]?.mode {
                        if mode == "MAIN" { mainOn = true }
                        if mode == "PROG" { progOn = true }
                    }
                }
            }
        case let .loco(cab, slot, sb, fn):
            var l = locos[cab] ?? LocoState(cab: cab)
            let s = SpeedByte(byte: sb)
            l.speed = s.speed; l.forward = s.forward; l.emergencyStopped = s.emergencyStopped
            l.functions = fn
            l.inReminders = slot >= 0
            locos[cab] = l
        case let .forgetLoco(cab):
            locos[cab] = nil
        case let .turnout(id, thrown):
            var t = turnouts[id] ?? TurnoutState(id: id)
            t.thrown = thrown
            turnouts[id] = t
        case let .turnoutList(ids):
            turnoutOrder = ids
            for id in ids where turnouts[id] == nil { turnouts[id] = TurnoutState(id: id) }
            follow += ids.map { .turnoutInfo($0) }
        case let .turnoutInfo(id, thrown, desc):
            var t = turnouts[id] ?? TurnoutState(id: id)
            t.thrown = thrown; t.description = desc
            turnouts[id] = t
            if !turnoutOrder.contains(id) { turnoutOrder.append(id) }
        case let .turnoutMissing(id):
            turnoutOrder.removeAll { $0 == id }
            turnouts[id] = nil
        case let .routeList(ids):
            routeOrder = ids
            for id in ids where routes[id] == nil { routes[id] = RouteState(id: id) }
            follow += ids.map { .routeInfo($0) }
        case let .routeInfo(id, kind, desc):
            var r = routes[id] ?? RouteState(id: id)
            r.kind = kind; r.description = desc
            routes[id] = r
            if !routeOrder.contains(id) && kind != .unknown { routeOrder.append(id) }
        case let .routeState(id, st):
            var r = routes[id] ?? RouteState(id: id)
            r.state = st
            routes[id] = r
        case let .routeCaption(id, cap):
            var r = routes[id] ?? RouteState(id: id)
            r.caption = cap
            routes[id] = r
        case let .rosterList(ids):
            rosterOrder = ids
            for id in ids where roster[id] == nil { roster[id] = RosterEntry(id: id) }
            follow += ids.map { .rosterInfo($0) }
        case let .rosterInfo(id, name, fns):
            var e = roster[id] ?? RosterEntry(id: id)
            e.name = name; e.functionMap = fns
            roster[id] = e
            if !rosterOrder.contains(id) { rosterOrder.append(id) }
        case let .trackMode(track, mode, dc):
            var t = tracks[track] ?? TrackState(letter: track)
            t.mode = mode; t.dcAddress = dc
            tracks[track] = t
        case let .currents(values):
            for (i, v) in values.enumerated() {
                let letter = String(UnicodeScalar(UInt8(65 + min(i, 25))))
                var t = tracks[letter] ?? TrackState(letter: letter)
                t.currentmA = v
                tracks[letter] = t
            }
        case let .gauges(values):
            for (i, v) in values.enumerated() {
                let letter = String(UnicodeScalar(UInt8(65 + min(i, 25))))
                var t = tracks[letter] ?? TrackState(letter: letter)
                t.tripmA = v
                tracks[letter] = t
            }
        case let .sensor(id, active):
            sensors[id] = active
        case let .message(text):
            lastMessage = text
        case let .clock(mins, rate):
            clockMinutes = mins
            if let rate { clockRate = rate }
        default:
            break
        }
        return follow
    }
}

/// The commands a throttle sends straight after connecting, to learn the layout.
public let initialQueries: [Command] = [.status, .trackModes, .gauges, .listRoster, .listTurnouts, .listRoutes]
