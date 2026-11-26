// Commands sent to EX-CommandStation (native protocol). See Release_Notes/CommandRef.md.

import Foundation

public enum PowerTarget: String, CaseIterable, Identifiable {
    case all = "", main = "MAIN", prog = "PROG", join = "JOIN"
    public var id: String { rawValue }
}

public enum Command: Equatable {
    case status                                 // <s>
    case power(on: Bool, target: PowerTarget)   // <1> <1 MAIN> <1 JOIN> <0 PROG>
    case emergencyStopAll                       // <!>
    case throttle(cab: Int, speed: Int, forward: Bool)   // <t cab speed dir>  speed -1 = e-stop, 0..126
    case requestLoco(Int)                       // <t cab>
    case function(cab: Int, number: Int, on: Bool)       // <F cab fn 1|0>
    case forgetLoco(Int)                        // <- cab>
    case turnout(id: Int, thrown: Bool)         // <T id 1|0>
    case listTurnouts                           // <JT>
    case turnoutInfo(Int)                       // <JT id>
    case listRoutes                             // <JA>
    case routeInfo(Int)                         // <JA id>
    case startRoute(Int)                        // </START id>
    case startAutomation(id: Int, cab: Int)     // </START id cab>
    case pauseAll                               // </PAUSE>
    case resumeAll                              // </RESUME>
    case listRoster                             // <JR>
    case rosterInfo(Int)                        // <JR id>
    case trackModes                             // <=>
    case currents                               // <JI>
    case gauges                                 // <JG>
    case readAddress                            // <R>
    case writeAddress(Int)                      // <W addr>
    case readCV(Int)                            // <R cv>  (verify-based read)
    case writeCV(cv: Int, value: Int)           // <W cv value>
    case writeCVMain(cab: Int, cv: Int, value: Int)      // <w cab cv value>  (POM)
    case writeCVBitMain(cab: Int, cv: Int, bit: Int, value: Int) // <b cab cv bit value>
    case accessory(address: Int, on: Bool)      // <a linear 1|0>
    case raw(String)                            // anything typed in the console

    public var text: String {
        switch self {
        case .status: return "<s>"
        case let .power(on, target):
            return target == .all ? "<\(on ? 1 : 0)>" : "<\(on ? 1 : 0) \(target.rawValue)>"
        case .emergencyStopAll: return "<!>"
        case let .throttle(cab, speed, forward):
            let s = max(-1, min(126, speed))
            return "<t \(cab) \(s) \(forward ? 1 : 0)>"
        case let .requestLoco(cab): return "<t \(cab)>"
        case let .function(cab, n, on): return "<F \(cab) \(n) \(on ? 1 : 0)>"
        case let .forgetLoco(cab): return "<- \(cab)>"
        case let .turnout(id, thrown): return "<T \(id) \(thrown ? 1 : 0)>"
        case .listTurnouts: return "<JT>"
        case let .turnoutInfo(id): return "<JT \(id)>"
        case .listRoutes: return "<JA>"
        case let .routeInfo(id): return "<JA \(id)>"
        case let .startRoute(id): return "</START \(id)>"
        case let .startAutomation(id, cab): return "</START \(cab) \(id)>"
        case .pauseAll: return "</PAUSE>"
        case .resumeAll: return "</RESUME>"
        case .listRoster: return "<JR>"
        case let .rosterInfo(id): return "<JR \(id)>"
        case .trackModes: return "<=>"
        case .currents: return "<JI>"
        case .gauges: return "<JG>"
        case .readAddress: return "<R>"
        case let .writeAddress(a): return "<W \(a)>"
        case let .readCV(cv): return "<R \(cv)>"
        case let .writeCV(cv, v): return "<W \(cv) \(v)>"
        case let .writeCVMain(cab, cv, v): return "<w \(cab) \(cv) \(v)>"
        case let .writeCVBitMain(cab, cv, b, v): return "<b \(cab) \(cv) \(b) \(v)>"
        case let .accessory(addr, on): return "<a \(addr) \(on ? 1 : 0)>"
        case let .raw(s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("<") { return t }
            return "<\(t)>"
        }
    }
}
