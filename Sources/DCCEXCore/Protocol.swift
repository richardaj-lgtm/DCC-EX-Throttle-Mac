// DCC-EX native protocol (EX-CommandStation 5.4.x), as implemented in
// DCCEXParser.cpp, CommandDistributor.cpp, TrackManager.cpp and EXRAIL2Parser.cpp.
// Commands and replies are framed as <...>; the first character is the opcode.

import Foundation

// MARK: - Framing

/// Splits a raw byte stream into <...> frames. Quote-aware, so a '>' inside a
/// "description" does not end the frame. Text outside frames (ESP AT chatter,
/// diagnostics) is returned as `noise` so the console can still show it.
public struct FrameSplitter {
    private var buffer = ""
    private var inFrame = false
    private var inQuote = false
    private var current = ""
    private var noise = ""

    public init() {}

    public enum Piece: Equatable {
        case frame(String)   // contents between < and >
        case noise(String)   // a line of text outside any frame
    }

    public mutating func feed(_ text: String) -> [Piece] {
        var out: [Piece] = []
        for scalar in text.unicodeScalars {
            let ch = Character(scalar)
            if inFrame {
                if ch == "\"" { inQuote.toggle() }
                if ch == ">" && !inQuote {
                    out.append(.frame(current))
                    current = ""
                    inFrame = false
                } else if ch == "<" && !inQuote {
                    // A new frame started before the old one closed: drop the fragment.
                    current = ""
                } else {
                    current.append(ch)
                    if current.count > 1024 { current = ""; inFrame = false; inQuote = false }
                }
            } else {
                if ch == "<" {
                    flushNoise(into: &out)
                    inFrame = true
                    inQuote = false
                    current = ""
                } else if ch == "\n" || ch == "\r" {
                    flushNoise(into: &out)
                } else {
                    noise.append(ch)
                }
            }
        }
        return out
    }

    private mutating func flushNoise(into out: inout [Piece]) {
        let t = noise.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { out.append(.noise(t)) }
        noise = ""
    }
}

// MARK: - Tokeniser

/// Splits frame contents after the opcode into tokens; quoted strings become one token (quotes removed).
public func tokenise(_ s: Substring) -> [String] {
    var tokens: [String] = []
    var cur = ""
    var inQuote = false
    var hadQuote = false
    for ch in s {
        if ch == "\"" {
            if inQuote { tokens.append(cur); cur = ""; hadQuote = false }
            else { if !cur.isEmpty { tokens.append(cur); cur = "" }; hadQuote = true }
            inQuote.toggle()
            continue
        }
        if inQuote { cur.append(ch); continue }
        if ch == " " || ch == "\t" {
            if !cur.isEmpty { tokens.append(cur); cur = "" }
        } else {
            cur.append(ch)
        }
    }
    if !cur.isEmpty || (inQuote && hadQuote) { tokens.append(cur) }
    return tokens
}

// MARK: - Messages from the command station

public enum RouteKind: Character, Equatable { case route = "R", automation = "A", unknown = "X" }

public enum StationMessage: Equatable {
    case status(version: String, board: String, shield: String, raw: String)  // <iDCC-EX V-5.4.10 / ESP32 / EX8874 G-c389fe9>
    case powerAll(Int)                         // <p0> <p1> <p2>   (2 = some tracks on)
    case powerTrack(on: Bool, track: String)   // <p1 MAIN> <p1 PROG> <p1 JOIN> <p0 A>
    case loco(cab: Int, slot: Int, speedByte: Int, functions: UInt32)   // <l cab slot speedbyte fnmap>
    case forgetLoco(Int)                       // <- cab>
    case turnout(id: Int, thrown: Bool)        // <H id 0|1>
    case turnoutList([Int])                    // <jT 1 2 3>
    case turnoutInfo(id: Int, thrown: Bool, description: String)   // <jT id T|C "desc">
    case turnoutMissing(Int)                   // <jT id X>
    case routeList([Int])                      // <jA 1 2 3>
    case routeInfo(id: Int, kind: RouteKind, description: String)  // <jA id R|A "desc">
    case routeState(id: Int, state: Int)       // <jB id 0|1|2|4>  0 inactive,1 active,2 hidden,4 disabled
    case routeCaption(id: Int, caption: String)// <jB id "caption">
    case rosterList([Int])                     // <jR 3 200>
    case rosterInfo(id: Int, name: String, functions: String)  // <jR id "name" "f0/f1/*f2">
    case trackMode(track: String, mode: String, dcAddress: Int?) // <= A MAIN> <= B DC 3>
    case currents([Int])                       // <jI 120 0>   -1 = overload
    case gauges([Int])                         // <jG 5000 250>
    case sensor(id: Int, active: Bool)         // <Q id> <q id>
    case message(String)                       // <m "text">
    case cvResult(cv: Int, value: Int)         // <r cv value> <v cv value>   value -1 = fail
    case cvBitResult(cv: Int, bit: Int, value: Int) // <v cv bit value>
    case addressRead(Int)                      // <r addr>   -1 = fail
    case addressReadLongUnsupported(Int)       // <r LONG n UNSUPPORTED>
    case addressWritten(Int)                   // <w addr>   -1 = fail
    case clock(minutes: Int, rate: Int?)       // <jC mins rate>
    case ok                                    // <O>
    case fail                                  // <X>
    case diagnostic(String)                    // <* ... *>
    case display(screen: Int, row: Int, text: String) // <@ screen row "text">
    case unknown(String)
}

public enum ProtocolParser {
    public static func parse(_ frame: String) -> StationMessage {
        let trimmed = frame.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let op = trimmed.first else { return .unknown(frame) }
        let rest = trimmed.dropFirst()
        if op == "*" { return .diagnostic(String(rest.dropLast(rest.hasSuffix("*") ? 1 : 0)).trimmingCharacters(in: .whitespaces)) }
        if op == "i" { return parseStatus(String(rest)) }

        let t = tokenise(rest)
        func int(_ i: Int) -> Int? { i < t.count ? Int(t[i]) : nil }

        switch op {
        case "p":
            guard let first = t.first, let state = Int(first) else { break }
            if t.count >= 2 { return .powerTrack(on: state == 1, track: t[1].uppercased()) }
            return .powerAll(state)
        case "l":
            if let cab = int(0), let slot = int(1), let sp = int(2) {
                let fn = t.count > 3 ? (UInt32(t[3]) ?? UInt32(truncatingIfNeeded: Int64(t[3]) ?? 0)) : 0
                return .loco(cab: cab, slot: slot, speedByte: sp, functions: fn)
            }
        case "-":
            if let cab = int(0) { return .forgetLoco(cab) }
        case "H":
            // <H id state>  (also long definition forms; the last token is the thrown state)
            if t.count == 2, let id = int(0), let st = int(1) { return .turnout(id: id, thrown: st != 0) }
            if t.count > 2, let id = int(0), let st = Int(t[t.count - 1]) { return .turnout(id: id, thrown: st != 0) }
        case "Q":
            if let id = int(0) { return .sensor(id: id, active: true) }
        case "q":
            if let id = int(0) { return .sensor(id: id, active: false) }
        case "m":
            return .message(t.joined(separator: " "))
        case "=":
            if t.count >= 2 { return .trackMode(track: t[0], mode: t[1], dcAddress: t.count > 2 ? Int(t[2]) : nil) }
        case "O":
            return .ok
        case "X":
            return .fail
        case "w":
            if let a = int(0) { return .addressWritten(a) }
        case "r":
            if t.count >= 3, t[0] == "LONG", let a = int(1) { return .addressReadLongUnsupported(a) }
            if t.count == 1, let a = int(0) { return .addressRead(a) }
            if t.count == 2, let cv = int(0), let v = int(1) { return .cvResult(cv: cv, value: v) }
            // obsolete callback form <r1|2|3 value>
            if t.count == 2, let v = int(1), t[0].contains("|"), let cv = Int(t[0].split(separator: "|").last ?? "") {
                return .cvResult(cv: cv, value: v)
            }
        case "v":
            if t.count == 2, let cv = int(0), let v = int(1) { return .cvResult(cv: cv, value: v) }
            if t.count == 3, let cv = int(0), let b = int(1), let v = int(2) { return .cvBitResult(cv: cv, bit: b, value: v) }
        case "@":
            if t.count >= 3, let s = int(0), let r = int(1) { return .display(screen: s, row: r, text: t[2]) }
        case "j":
            return parseJ(t, raw: frame)
        default:
            break
        }
        return .unknown(frame)
    }

    private static func parseJ(_ t: [String], raw: String) -> StationMessage {
        guard let sub = t.first else { return .unknown(raw) }
        let args = Array(t.dropFirst())
        let ints = args.compactMap { Int($0) }
        switch sub {
        case "T":
            if args.count >= 2, let id = Int(args[0]), args[1] == "X" { return .turnoutMissing(id) }
            if args.count >= 2, let id = Int(args[0]), args[1] == "T" || args[1] == "C" {
                return .turnoutInfo(id: id, thrown: args[1] == "T", description: args.count > 2 ? args[2] : "")
            }
            return .turnoutList(ints)
        case "A":
            if args.count >= 2, let id = Int(args[0]), let k = args[1].first, Int(args[1]) == nil {
                return .routeInfo(id: id, kind: RouteKind(rawValue: k) ?? .unknown, description: args.count > 2 ? args[2] : "")
            }
            return .routeList(ints)
        case "B":
            if args.count >= 2, let id = Int(args[0]) {
                if let st = Int(args[1]) { return .routeState(id: id, state: st) }
                return .routeCaption(id: id, caption: args[1])
            }
        case "R":
            if args.count >= 2, let id = Int(args[0]), Int(args[1]) == nil || raw.contains("\"") {
                return .rosterInfo(id: id, name: args[1], functions: args.count > 2 ? args[2] : "")
            }
            return .rosterList(ints)
        case "I":
            return .currents(ints)
        case "G":
            return .gauges(ints)
        case "C":
            if let m = ints.first { return .clock(minutes: m, rate: ints.count > 1 ? ints[1] : nil) }
        default:
            break
        }
        return .unknown(raw)
    }

    private static func parseStatus(_ s: String) -> StationMessage {
        // DCC-EX V-5.4.10 / ESP32 / EX8874 G-c389fe9
        let parts = s.components(separatedBy: " / ").map { $0.trimmingCharacters(in: .whitespaces) }
        var version = parts.first ?? s
        if let r = version.range(of: "V-") { version = String(version[r.upperBound...]) }
        let board = parts.count > 1 ? parts[1] : ""
        var shield = parts.count > 2 ? parts[2] : ""
        if let r = shield.range(of: " G-") { shield = String(shield[..<r.lowerBound]) }
        return .status(version: version, board: board, shield: shield, raw: s)
    }
}

// MARK: - Speed byte

/// DCC speed byte as reported in <l>: bit 7 = forward, low 7 bits 0 = stop, 1 = emergency stop, 2..127 = steps 1..126.
public struct SpeedByte: Equatable {
    public var speed: Int        // 0...126 (throttle steps, as sent in <t>)
    public var forward: Bool
    public var emergencyStopped: Bool

    public init(speed: Int, forward: Bool, emergencyStopped: Bool = false) {
        self.speed = speed; self.forward = forward; self.emergencyStopped = emergencyStopped
    }

    public init(byte: Int) {
        forward = (byte & 0x80) != 0
        let s = byte & 0x7F
        emergencyStopped = s == 1
        speed = s <= 1 ? 0 : s - 1
    }

    public var byte: Int {
        let s = emergencyStopped ? 1 : (speed == 0 ? 0 : speed + 1)
        return (forward ? 0x80 : 0) | s
    }
}

// MARK: - Roster function labels

public struct FunctionLabel: Equatable, Identifiable {
    public var id: Int { number }
    public let number: Int
    public let label: String
    public let momentary: Bool

    public init(number: Int, label: String, momentary: Bool) {
        self.number = number; self.label = label; self.momentary = momentary
    }
}

/// Parses an EXRAIL roster function map, e.g. "Lights/*Horn//Bell" — '/' separated, index = function
/// number, '*' prefix = momentary (non-latching). Empty entries are functions with no name.
public func parseFunctionMap(_ s: String) -> [FunctionLabel] {
    guard !s.isEmpty else { return [] }
    var out: [FunctionLabel] = []
    for (i, part) in s.components(separatedBy: "/").enumerated() where i <= 31 {
        var p = part
        var momentary = false
        if p.hasPrefix("*") { momentary = true; p.removeFirst() }
        out.append(FunctionLabel(number: i, label: p, momentary: momentary))
    }
    return out
}
