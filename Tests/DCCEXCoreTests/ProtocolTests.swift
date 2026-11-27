import XCTest
@testable import DCCEXCore

final class ProtocolTests: XCTestCase {

    func testFramingAcrossChunksAndQuotes() {
        var f = FrameSplitter()
        var pieces = f.feed("noise\r\n<p1 MA")
        pieces += f.feed("IN>\n<jT 17 C \"Coal > yard\"><l 3 0 1")
        pieces += f.feed("30 5>")
        XCTAssertEqual(pieces, [.noise("noise"), .frame("p1 MAIN"), .frame("jT 17 C \"Coal > yard\""), .frame("l 3 0 130 5")])
    }

    func testStatus() {
        let m = ProtocolParser.parse("iDCC-EX V-5.4.10 / ESP32 / EX8874 G-c389fe9")
        guard case let .status(v, b, s, _) = m else { return XCTFail("\(m)") }
        XCTAssertEqual(v, "5.4.10"); XCTAssertEqual(b, "ESP32"); XCTAssertEqual(s, "EX8874")
    }

    func testPower() {
        XCTAssertEqual(ProtocolParser.parse("p1"), .powerAll(1))
        XCTAssertEqual(ProtocolParser.parse("p1 JOIN"), .powerTrack(on: true, track: "JOIN"))
        XCTAssertEqual(ProtocolParser.parse("p0 B"), .powerTrack(on: false, track: "B"))
    }

    func testLocoAndSpeedByte() {
        XCTAssertEqual(ProtocolParser.parse("l 3 0 130 5"), .loco(cab: 3, slot: 0, speedByte: 130, functions: 5))
        let s = SpeedByte(byte: 130)
        XCTAssertEqual(s.speed, 1); XCTAssertTrue(s.forward); XCTAssertFalse(s.emergencyStopped)
        let e = SpeedByte(byte: 1)
        XCTAssertTrue(e.emergencyStopped); XCTAssertFalse(e.forward); XCTAssertEqual(e.speed, 0)
        XCTAssertEqual(SpeedByte(speed: 126, forward: true).byte, 255)
        XCTAssertEqual(SpeedByte(speed: 0, forward: false).byte, 0)
        // never-throttled reply
        XCTAssertEqual(ProtocolParser.parse("l 200 -1 128 0"), .loco(cab: 200, slot: -1, speedByte: 128, functions: 0))
    }

    func testThrottleAssists() {
        XCTAssertEqual(ProtocolParser.parse("jT 1 17 22 19"), .turnoutList([1, 17, 22, 19]))
        XCTAssertEqual(ProtocolParser.parse("jT 17 T \"Coal yard exit\""), .turnoutInfo(id: 17, thrown: true, description: "Coal yard exit"))
        XCTAssertEqual(ProtocolParser.parse("jT 17 C \"\""), .turnoutInfo(id: 17, thrown: false, description: ""))
        XCTAssertEqual(ProtocolParser.parse("jT 17 X"), .turnoutMissing(17))
        XCTAssertEqual(ProtocolParser.parse("jT"), .turnoutList([]))
        XCTAssertEqual(ProtocolParser.parse("jA 13 16 23"), .routeList([13, 16, 23]))
        XCTAssertEqual(ProtocolParser.parse("jA 13 A \"Shunt yard\""), .routeInfo(id: 13, kind: .automation, description: "Shunt yard"))
        XCTAssertEqual(ProtocolParser.parse("jB 13 1"), .routeState(id: 13, state: 1))
        XCTAssertEqual(ProtocolParser.parse("jB 13 \"Go\""), .routeCaption(id: 13, caption: "Go"))
        XCTAssertEqual(ProtocolParser.parse("jR 3 200 6336"), .rosterList([3, 200, 6336]))
        XCTAssertEqual(ProtocolParser.parse("jR"), .rosterList([]))
        XCTAssertEqual(ProtocolParser.parse("jR 200 \"Thomas\" \"whistle/*bell/squeal/panic\""),
                       .rosterInfo(id: 200, name: "Thomas", functions: "whistle/*bell/squeal/panic"))
        XCTAssertEqual(ProtocolParser.parse("jR 47 \"47\" \"\""), .rosterInfo(id: 47, name: "47", functions: ""))
        XCTAssertEqual(ProtocolParser.parse("jI 250 -1"), .currents([250, -1]))
        XCTAssertEqual(ProtocolParser.parse("jG 5000 250"), .gauges([5000, 250]))
    }

    func testMisc() {
        XCTAssertEqual(ProtocolParser.parse("H 5 1"), .turnout(id: 5, thrown: true))
        XCTAssertEqual(ProtocolParser.parse("= A MAIN"), .trackMode(track: "A", mode: "MAIN", dcAddress: nil))
        XCTAssertEqual(ProtocolParser.parse("= B DC 3"), .trackMode(track: "B", mode: "DC", dcAddress: 3))
        XCTAssertEqual(ProtocolParser.parse("r 3"), .addressRead(3))
        XCTAssertEqual(ProtocolParser.parse("r 29 6"), .cvResult(cv: 29, value: 6))
        XCTAssertEqual(ProtocolParser.parse("v 1 3"), .cvResult(cv: 1, value: 3))
        XCTAssertEqual(ProtocolParser.parse("w -1"), .addressWritten(-1))
        XCTAssertEqual(ProtocolParser.parse("m \"Hello there\""), .message("Hello there"))
        XCTAssertEqual(ProtocolParser.parse("Q 7"), .sensor(id: 7, active: true))
        XCTAssertEqual(ProtocolParser.parse("X"), .fail)
        XCTAssertEqual(ProtocolParser.parse("* Free RAM=12345 *"), .diagnostic("Free RAM=12345"))
    }

    func testFunctionMap() {
        let f = parseFunctionMap("Lights/*Horn//Bell")
        XCTAssertEqual(f.count, 4)
        XCTAssertEqual(f[1], FunctionLabel(number: 1, label: "Horn", momentary: true))
        XCTAssertEqual(f[2].label, "")
        XCTAssertEqual(f[3].label, "Bell")
    }

    func testCommands() {
        XCTAssertEqual(Command.power(on: true, target: .all).text, "<1>")
        XCTAssertEqual(Command.power(on: false, target: .prog).text, "<0 PROG>")
        XCTAssertEqual(Command.throttle(cab: 3, speed: 200, forward: true).text, "<t 3 126 1>")
        XCTAssertEqual(Command.throttle(cab: 3, speed: -1, forward: false).text, "<t 3 -1 0>")
        XCTAssertEqual(Command.function(cab: 3, number: 2, on: true).text, "<F 3 2 1>")
        XCTAssertEqual(Command.startAutomation(id: 13, cab: 3).text, "</START 3 13>")
        XCTAssertEqual(Command.raw("JT").text, "<JT>")
        XCTAssertEqual(Command.raw(" <s> ").text, "<s>")
    }

    func testStateReducer() {
        var s = StationState()
        s.apply(.trackMode(track: "A", mode: "MAIN", dcAddress: nil))
        s.apply(.trackMode(track: "B", mode: "PROG", dcAddress: nil))
        // power broadcast for main only on
        for m in ["p1 A", "p0 B", "p1 MAIN"].map(ProtocolParser.parse) { s.apply(m) }
        XCTAssertTrue(s.mainOn); XCTAssertFalse(s.progOn); XCTAssertFalse(s.joined)
        for m in ["p0 A", "p0 B", "p0"].map(ProtocolParser.parse) { s.apply(m) }
        XCTAssertFalse(s.mainOn)
        for m in ["p1 A", "p1 B", "p1", "p1 JOIN"].map(ProtocolParser.parse) { s.apply(m) }
        XCTAssertTrue(s.joined); XCTAssertEqual(s.powerAll, 1)

        let follow = s.apply(.rosterList([3, 200]))
        XCTAssertEqual(follow, [.rosterInfo(3), .rosterInfo(200)])
        s.apply(.rosterInfo(id: 200, name: "Thomas", functions: "Lights/*Horn"))
        XCTAssertEqual(s.rosterList.map(\.title), ["Loco 3", "Thomas"])

        s.apply(.loco(cab: 3, slot: 0, speedByte: 0x80 | 51, functions: 0b101))
        XCTAssertEqual(s.locos[3]?.speed, 50)
        XCTAssertEqual(s.locos[3]?.forward, true)
        XCTAssertEqual(s.locos[3]?.isOn(2), true)
        XCTAssertEqual(s.locos[3]?.isOn(1), false)

        s.apply(.routeList([1, 2]))
        s.apply(.routeInfo(id: 1, kind: .route, description: "Yard"))
        s.apply(.routeInfo(id: 2, kind: .automation, description: "Loop"))
        s.apply(.routeState(id: 2, state: 2))
        XCTAssertEqual(s.routeList.map(\.id), [1])

        s.apply(.currents([300, 20]))
        XCTAssertEqual(s.tracks["B"]?.currentmA, 20)
    }
}

final class TranscriptTests: XCTestCase {
    func testMockTranscript() {
        let transcript = "<iDCC-EX V-5.4.10 / MOCK / NO_SHIELD G-mock>\n<H 1 0>\n<H 2 1>\n<H 17 0>\n<= A MAIN>\n<= B PROG>\n<jG 5000 250>\n<jR 3 47 6336>\n<jT 1 2 17>\n<jA 100 101 200>\n<jR 47 \"Class 47 Brush\" \"Lights/*Horn hi/*Horn lo/Engine/Cab light\">\n<jT 2 T \"Coal yard exit\">\n<jA 200 A \"Shuttle in the loop\">\n<p1 A>\n<p0 B>\n<p1 MAIN>\n<l 47 0 179 0>\n<l 47 0 179 2>\n<jI 244 0>\n<p1 A>\n<p1 B>\n<p1>\n<p1 JOIN>\n<p1 A>\n<p1 B>\n<p1>\n<p1 MAIN>\n<p1 PROG>\n<p0 A>\n<p0 B>\n<p0>\n<jB 200 1>\n<m \"Started Shuttle in the loop\">\n<H 2 0>\n<r 3>\n<r 29 38>\n<l 47 0 129 2>\n<l 47 0 1 0>\n<- 47>\n"
        var f = FrameSplitter()
        var s = StationState()
        var follow: [Command] = []
        // feed in awkward 7-character chunks to exercise framing
        var chunk = ""
        for ch in transcript { chunk.append(ch); if chunk.count == 7 { for p in f.feed(chunk) { if case .frame(let fr) = p { follow += s.apply(ProtocolParser.parse(fr)) } }; chunk = "" } }
        for p in f.feed(chunk) { if case .frame(let fr) = p { follow += s.apply(ProtocolParser.parse(fr)) } }
        XCTAssertEqual(s.version, "5.4.10")
        XCTAssertEqual(s.rosterOrder, [3, 47, 6336])
        XCTAssertEqual(s.roster[47]?.name, "Class 47 Brush")
        XCTAssertEqual(s.roster[47]?.functions[1].momentary, true)
        XCTAssertEqual(s.turnouts[2]?.thrown, false)
        XCTAssertEqual(s.turnouts[2]?.description, "Coal yard exit")
        XCTAssertEqual(s.routes[200]?.kind, .automation)
        XCTAssertEqual(s.routes[200]?.state, 1)
        XCTAssertFalse(s.mainOn); XCTAssertFalse(s.progOn); XCTAssertFalse(s.joined)
        XCTAssertEqual(s.powerAll, 0)
        XCTAssertNil(s.locos[47])
        XCTAssertEqual(s.tracks["A"]?.mode, "MAIN")
        XCTAssertEqual(s.tracks["B"]?.tripmA, 250)
        XCTAssertEqual(s.lastMessage, "Started Shuttle in the loop")
        XCTAssertTrue(follow.contains(.rosterInfo(6336)))
    }
}

final class AckTests: XCTestCase {
    func testWeakPulse() {
        var a = AckAnalysis()
        a.feed("ACK baseline=12/9mA Threshold=78/59mA Duration between 2000us and 20000us")
        a.feed("NO-ACK after 26mS max=50/38mA pulse=0uS samples=200 gaps=0")
        a.feed("NO-ACK after 26mS max=45/35mA pulse=0uS samples=200 gaps=0")
        XCTAssertEqual(a.baselinemA, 9); XCTAssertEqual(a.peakRisemA, 29)
        let v = a.verdict(current: AckSettings())!
        XCTAssertTrue(v.summary.contains("too weak"), v.summary)
        XCTAssertEqual(v.suggestion?.limitmA, 20)
    }
    func testNoSense() {
        var a = AckAnalysis()
        a.feed("ACK baseline=0/0mA Threshold=66/50mA Duration between 2000us and 20000us")
        a.feed("NO-ACK after 26mS max=0/0mA pulse=0uS samples=200 gaps=0")
        XCTAssertTrue(a.verdict(current: AckSettings())!.summary.contains("no current"))
    }
    func testLongPulse() {
        var a = AckAnalysis()
        a.feed("ACK baseline=12/9mA Threshold=78/59mA Duration between 2000us and 20000us")
        a.feed("NO-ACK after 60mS max=300/230mA pulse=30000uS samples=200 gaps=0")
        let v = a.verdict(current: AckSettings())!
        XCTAssertEqual(v.suggestion?.maxPulseUs, 45000)
    }
    func testOK() {
        var a = AckAnalysis()
        a.feed("ACK baseline=12/9mA Threshold=78/59mA Duration between 2000us and 20000us")
        a.feed("ACK after 9mS max=160/120mA pulse=6120uS samples=80 gaps=0")
        XCTAssertTrue(a.verdict(current: AckSettings())!.summary.contains("detected"))
        XCTAssertEqual(AckSettings().commands.first?.text, "<D ACK LIMIT 50>")
    }
}

final class FineAckTests: XCTestCase {
    func testFineParsingAndVerdicts() {
        var a = AckAnalysis()
        a.feed("ACK baseline=29/86mA Threshold=46/137mA Duration between 2000us and 20000us")
        a.feed("FINE baseline=86.3mA threshold=+1.5mA step=2.9mA Duration between 2000us and 20000us")
        a.feed("FINE NO-ACK after 40mS base=86.3mA rise=+0.4mA pulse=0uS")
        a.feed("NO-ACK after 40mS max=29/86mA pulse=0uS samples=80 gaps=0")
        a.feed("FINE ACK after 18mS base=86.1mA rise=+2.6mA pulse=6032uS")
        a.feed("ACK after 18mS max=30/89mA pulse=6032uS samples=30 gaps=0")
        a.feed("FINE NO-ACK after 40mS base=86.2mA rise=-0.3mA pulse=0uS")
        XCTAssertEqual(a.fine.count, 3)
        XCTAssertEqual(a.fine[1], FineSample(acked: true, baseTenths: 861, riseTenths: 26, pulseUs: 6032))
        XCTAssertEqual(a.fine[2].riseTenths, -3)
        XCTAssertEqual(a.fineStepTenths, 29)
        var s = AckSettings(); s.fineTenthsmA = 15
        let v = a.verdict(current: s)!
        XCTAssertTrue(v.summary.contains("separating"), v.summary)
        XCTAssertNil(v.suggestion)   // midpoint of 0.4 and 2.6 is 1.5, already the setting
        XCTAssertEqual(formatTenths(-3), "-0.3")
    }
    func testFineAllNoAck() {
        var a = AckAnalysis()
        a.feed("FINE NO-ACK after 40mS base=86.3mA rise=+1.2mA pulse=0uS")
        a.feed("FINE NO-ACK after 40mS base=86.3mA rise=+1.0mA pulse=0uS")
        var s = AckSettings(); s.fineTenthsmA = 20
        let v = a.verdict(current: s)!
        XCTAssertEqual(v.suggestion?.fineTenthsmA, 7)
    }
    func testSuggestFineWhenTiny() {
        var a = AckAnalysis()
        a.feed("ACK baseline=29/86mA Threshold=46/137mA Duration between 2000us and 20000us")
        a.feed("NO-ACK after 40mS max=30/89mA pulse=0uS samples=80 gaps=0")
        let v = a.verdict(current: AckSettings())!
        XCTAssertEqual(v.suggestion?.fineTenthsmA, 15)
        XCTAssertEqual(AckSettings().commands.last?.text, "<D ACK FINE 0>")
    }
}

final class LightingTests: XCTestCase {
    func testLightsSeparatedFromTurnouts() {
        var s = StationState()
        s.apply(.turnoutList([1, 9001, 9002, 40]))
        s.apply(.turnoutInfo(id: 1, thrown: false, description: "Yard throat"))
        s.apply(.turnoutInfo(id: 9001, thrown: false, description: "Light: Circuit A - station platform"))
        s.apply(.turnoutInfo(id: 9002, thrown: true, description: ""))
        s.apply(.turnoutInfo(id: 40, thrown: false, description: "Lights - goods shed"))
        XCTAssertEqual(s.turnoutList.map(\.id), [1])
        XCTAssertEqual(s.lightList.map(\.id), [9001, 9002, 40])
        XCTAssertEqual(s.lightList.map(\.lightTitle), ["Circuit A - station platform", "Light 9002", "goods shed"])
        XCTAssertEqual(s.lightList.map(\.isLightOn), [false, true, false])
        s.apply(.turnout(id: 9001, thrown: true))
        XCTAssertTrue(s.turnouts[9001]!.isLightOn)

        s.apply(.routeList([5, 9101]))
        s.apply(.routeInfo(id: 5, kind: .route, description: "Yard to main"))
        s.apply(.routeInfo(id: 9101, kind: .route, description: "Lights: all on"))
        XCTAssertEqual(s.routeList.map(\.id), [5])
        XCTAssertEqual(s.lightSceneList.map(\.sceneTitle), ["all on"])
    }
}

final class DapolAckTests: XCTestCase {
    // Real diagnostics from a Dapol factory-fitted decoder, FINE 10.5 mA, read address = 5 (verified).
    let lines = [
        "FINE ACK after 40mS base=37.9mA rise=+18.6mA pulse=3132uS",
        "FINE ACK after 89mS base=39.4mA rise=+14.0mA pulse=3248uS",
        "FINE ACK after 49mS base=38.0mA rise=+16.9mA pulse=3072uS",
        "FINE ACK after 38mS base=37.9mA rise=+17.0mA pulse=2900uS",
        "FINE ACK after 48mS base=36.7mA rise=+20.0mA pulse=3016uS",
        "FINE ACK after 21mS base=38.2mA rise=+15.5mA pulse=3132uS",
        "FINE ACK after 39mS base=37.5mA rise=+14.6mA pulse=3132uS",
        "FINE NO-ACK after 148mS base=38.6mA rise=+14.6mA pulse=1220uS",
        "FINE ACK after 45mS base=39.2mA rise=+13.8mA pulse=2728uS",
        "FINE NO-ACK after 149mS base=38.8mA rise=+15.9mA pulse=1392uS",
        "FINE ACK after 7mS base=38.8mA rise=+14.2mA pulse=2784uS",
    ]
    func testSeparatesByPulseLength() {
        var a = AckAnalysis()
        lines.forEach { a.feed($0) }
        var s = AckSettings(); s.fineTenthsmA = 105
        let v = a.verdict(current: s)!
        XCTAssertTrue(v.summary.contains("pulse length"), v.summary)
        XCTAssertNil(v.suggestion)
    }
    func testAllAckAtLowThresholdSuggestsHalfTheStrongestRise() {
        var a = AckAnalysis()
        for r in ["7.5", "12.5", "8.3", "18.9", "22.5", "5.2"] {
            a.feed("FINE ACK after 40mS base=40.1mA rise=+\(r)mA pulse=3000uS")
        }
        var s = AckSettings(); s.fineTenthsmA = 20
        let v = a.verdict(current: s)!
        XCTAssertTrue(v.summary.contains("noise"), v.summary)
        XCTAssertEqual(v.suggestion?.fineTenthsmA, 112)
    }
}
