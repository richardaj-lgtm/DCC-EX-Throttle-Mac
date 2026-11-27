// Reads the firmware's ACK diagnostics (<D ACK ON>, DCCACK.cpp) and explains why a
// programming-track read or write failed.
//
//   <* ACK baseline=12/9mA Threshold=78/59mA Duration between 2000us and 20000us *>
//   <* NO-ACK after 26mS max=30/23mA pulse=0uS samples=200 gaps=0 *>
//   <* ACK after 9mS max=160/120mA pulse=6120uS samples=80 gaps=0 *>

import Foundation

public struct AckSettings: Equatable {
    public var limitmA: Int = 50          // DCCACK::ackLimitmA
    public var minPulseUs: Int = 2000     // DCCACK::minAckPulseDuration
    public var maxPulseUs: Int = 20000    // DCCACK::maxAckPulseDuration
    public var retry: Int = 2             // DCCACK::ackRetry
    public var fineTenthsmA: Int = 0      // modified firmware only: <D ACK FINE n>, 0 = off
    public init() {}
    public static let firmwareDefaults = AckSettings()

    public var commands: [Command] {
        [.raw("D ACK LIMIT \(limitmA)"), .raw("D ACK MIN \(minPulseUs)"),
         .raw("D ACK MAX \(maxPulseUs)"), .raw("D ACK RETRY \(retry)"),
         .raw("D ACK FINE \(fineTenthsmA)")]
    }
}

public struct AckSample: Equatable {
    public let acked: Bool
    public let peakmA: Int
    public let pulseUs: Int
}

/// One averaged check from the FINE ACK firmware, all in tenths of a mA.
public struct FineSample: Equatable {
    public let acked: Bool
    public let baseTenths: Int
    public let riseTenths: Int
    public let pulseUs: Int
}

public func formatTenths(_ t: Int) -> String {
    let sign = t < 0 ? "-" : ""
    let a = abs(t)
    return "\(sign)\(a / 10).\(a % 10)"
}

public struct AckAnalysis: Equatable {
    public private(set) var baselinemA: Int? = nil
    public private(set) var thresholdmA: Int? = nil
    public private(set) var minUs: Int? = nil
    public private(set) var maxUs: Int? = nil
    public private(set) var samples: [AckSample] = []
    public private(set) var fine: [FineSample] = []
    public private(set) var fineStepTenths: Int? = nil   // mA per ADC step, in tenths

    public init() {}

    public mutating func reset() { self = AckAnalysis() }

    /// Feed one diagnostic line (contents of <* ... *>). Returns true if it was an ACK line.
    @discardableResult
    public mutating func feed(_ line: String) -> Bool {
        if line.hasPrefix("FINE ") { return feedFine(line) }
        if line.hasPrefix("ACK baseline=") {
            let n = Self.numbers(in: line)       // raw, mA, raw, mA, min, max
            if n.count >= 6 {
                baselinemA = n[1]; thresholdmA = n[3]; minUs = n[4]; maxUs = n[5]
            }
            return true
        }
        if line.hasPrefix("ACK after") || line.hasPrefix("NO-ACK after") {
            let n = Self.numbers(in: line)       // after, maxraw, maxmA, pulse, samples, gaps
            if n.count >= 4 {
                samples.append(AckSample(acked: line.hasPrefix("ACK"), peakmA: n[2], pulseUs: n[3]))
                if samples.count > 200 { samples.removeFirst(samples.count - 200) }
            }
            return true
        }
        return false
    }

    /// FINE baseline=86.3mA threshold=+1.5mA step=2.9mA Duration between 2000us and 20000us
    /// FINE NO-ACK after 26mS base=86.3mA rise=+0.8mA pulse=0uS
    private mutating func feedFine(_ line: String) -> Bool {
        var kv: [String: String] = [:]
        for tok in line.split(separator: " ") where tok.contains("=") {
            let parts = tok.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { kv[String(parts[0])] = String(parts[1]) }
        }
        func tenths(_ key: String) -> Int? {
            guard var v = kv[key] else { return nil }
            v = v.replacingOccurrences(of: "mA", with: "").replacingOccurrences(of: "+", with: "")
            guard let d = Double(v) else { return nil }
            return Int((d * 10).rounded())
        }
        if line.hasPrefix("FINE baseline=") {
            fineStepTenths = tenths("step")
            return true
        }
        let words = line.split(separator: " ")
        guard words.count > 1, let base = tenths("base"), let rise = tenths("rise") else { return false }
        let pulse = Int((kv["pulse"] ?? "0").filter(\.isNumber)) ?? 0
        fine.append(FineSample(acked: words[1] == "ACK", baseTenths: base, riseTenths: rise, pulseUs: pulse))
        if fine.count > 200 { fine.removeFirst(fine.count - 200) }
        return true
    }

    private static func numbers(in s: String) -> [Int] {
        var out: [Int] = []
        var cur = ""
        for ch in s {
            if ch.isNumber || (ch == "-" && cur.isEmpty) { cur.append(ch) }
            else { if let v = Int(cur) { out.append(v) }; cur = "" }
        }
        if let v = Int(cur) { out.append(v) }
        return out
    }

    public var hasData: Bool { baselinemA != nil || !samples.isEmpty || !fine.isEmpty }
    public var fineAckCount: Int { fine.filter(\.acked).count }
    public var fineNoAckCount: Int { fine.filter { !$0.acked }.count }
    public var ackCount: Int { samples.filter(\.acked).count }
    public var noAckCount: Int { samples.filter { !$0.acked }.count }
    public var peakmA: Int? { samples.map(\.peakmA).max() }
    /// Strongest pulse above the resting current.
    public var peakRisemA: Int? {
        guard let p = peakmA, let b = baselinemA else { return nil }
        return p - b
    }

    public struct Verdict: Equatable {
        public let summary: String
        public let detail: String
        public let suggestion: AckSettings?
    }

    private func fineVerdict(current: AckSettings) -> Verdict {
        let rises = fine.map(\.riseTenths)
        let maxRise = rises.max() ?? 0
        let base = fine.last?.baseTenths ?? 0
        let thr = current.fineTenthsmA
        let acks = fineAckCount, naks = fineNoAckCount
        let ackRises = fine.filter(\.acked).map(\.riseTenths)
        let nakRises = fine.filter { !$0.acked }.map(\.riseTenths)
        let spread = "ACK checks rose \(range(ackRises)) mA, no-ACK checks \(range(nakRises)) mA (resting \(formatTenths(base)) mA)."
        if acks == 0 {
            if maxRise >= 8 {
                var s = current
                s.fineTenthsmA = max(5, Int(Double(maxRise) * 0.6))
                return Verdict(summary: "Fine mode: strongest rise \(formatTenths(maxRise)) mA, under the \(formatTenths(thr)) mA threshold",
                               detail: "No check crossed the threshold. Lower it to about 60% of the strongest rise. " + spread,
                               suggestion: s)
            }
            return Verdict(summary: "Fine mode: nothing above \(formatTenths(maxRise)) mA",
                           detail: "Even averaged, the current hardly moves when the decoder is asked. Either the decoder isn't answering "
                               + "(check it runs on the main), or its pulse is lost in the shield's noise. A load resistor across the "
                               + "motor leads is the dependable fix. " + spread,
                           suggestion: nil)
        }
        if naks == 0 {
            // A read always contains some "no" answers, so all-ACK means noise is being counted.
            var s = current
            s.fineTenthsmA = max(thr + 5, maxRise / 2)
            return Verdict(summary: "Fine mode: every check counted as an ACK, so noise is getting through",
                           detail: "A read always includes some \"no\" answers, so the threshold is too low for this decoder. Raise it to about half the strongest rise. " + spread,
                           suggestion: s)
        }
        // Mixed: what a read should look like (some bits 1, some 0). First see whether pulse
        // LENGTH separates them: some decoders give a short bump of similar size for "no".
        let ackPulses = fine.filter(\.acked).map(\.pulseUs)
        let nakPulses = fine.filter { !$0.acked && $0.pulseUs > 0 }.map(\.pulseUs)
        if let shortestAck = ackPulses.min(), let longestNak = nakPulses.max(),
           shortestAck >= current.minPulseUs, longestNak < current.minPulseUs, shortestAck - longestNak >= 500 {
            return Verdict(summary: "Fine mode is separating ACKs from no-ACKs by pulse length (\(acks) ACK, \(naks) no-ACK)",
                           detail: "ACK pulses last \(shortestAck)–\(ackPulses.max() ?? shortestAck) µs; the decoder's \"no\" bumps last at most \(longestNak) µs, under the \(current.minPulseUs) µs minimum. Detection is trustworthy. " + spread,
                           suggestion: nil)
        }
        // Otherwise by size.
        let lowAck = ackRises.min() ?? 0, highNak = nakRises.max() ?? 0
        let gap = lowAck - highNak
        if gap >= 3 {
            var s = current
            s.fineTenthsmA = max(3, (lowAck + highNak) / 2)
            let same = s.fineTenthsmA == thr
            return Verdict(summary: "Fine mode is separating ACKs from no-ACKs (\(acks) ACK, \(naks) no-ACK)",
                           detail: "There is a clear gap between the two groups, so detection is trustworthy. " + spread,
                           suggestion: same ? nil : s)
        }
        return Verdict(summary: "Fine mode: ACK and no-ACK rises overlap (\(acks) ACK, \(naks) no-ACK)",
                       detail: "The decoder's pulse and the noise are about the same size, so some bits will be misread. Reads verify "
                           + "their result, so expect failures rather than wrong values; RETRY 4 helps. " + spread,
                       suggestion: current.retry < 4 ? { var s = current; s.retry = 4; return s }() : nil)
    }

    private func range(_ v: [Int]) -> String {
        guard let lo = v.min(), let hi = v.max() else { return "–" }
        return lo == hi ? formatTenths(lo) : "\(formatTenths(lo)) to \(formatTenths(hi))"
    }

    /// Plain-English reading of the last attempt, with suggested settings where tuning could help.
    public func verdict(current: AckSettings) -> Verdict? {
        guard hasData else { return nil }
        if current.fineTenthsmA > 0 && !fine.isEmpty { return fineVerdict(current: current) }
        let b = baselinemA ?? 0
        let peak = peakmA ?? 0
        if samples.isEmpty {
            return Verdict(summary: "No ACK checks seen yet",
                           detail: "Run Read address with ACK diagnostics on.", suggestion: nil)
        }
        if ackCount > 0 && noAckCount == 0 {
            return Verdict(summary: "ACKs are being detected",
                           detail: "Every check saw the decoder's pulse (resting \(b) mA, peak \(peak) mA).", suggestion: nil)
        }
        if b <= 1 && peak <= 1 {
            return Verdict(
                summary: "The command station measures no current on the programming track",
                detail: "Resting and peak current both read 0 mA, so the motor shield's current sense is not reaching the Arduino. "
                    + "Check MOTOR_SHIELD_TYPE in config.h matches the shield actually fitted, that the shield's current-sense output "
                    + "is connected (some clones and L298/IBT-2 style boards need a sense wire or jumper), and that the loco is on the "
                    + "PROG output (track B). Lowering the ACK limit cannot help until current is being measured.",
                suggestion: nil)
        }
        let rise = peak - b
        let limit = current.limitmA
        // Pulses long enough but not tall enough.
        if rise < limit {
            if rise < 6 && current.fineTenthsmA == 0 {
                var s = current
                s.fineTenthsmA = 15
                return Verdict(
                    summary: "Response too small to measure normally (peak only \(rise) mA above \(b) mA resting)",
                    detail: "That's about one step of the shield's current reading. If the modified (FINE ACK) firmware is on the "
                        + "command station, averaged detection at 1.5 mA can pick it up. If not, check the decoder is fitted and "
                        + "answering, or fit a load resistor across the motor leads while programming.",
                    suggestion: s)
            }
            if rise < 6 {
                return Verdict(
                    summary: "Almost no response from the decoder (peak only \(rise) mA above \(b) mA resting)",
                    detail: "A decoder answers by pulsing the motor, usually 60 mA or more. A rise this small usually means the decoder "
                        + "isn't answering: no decoder fitted (a DC loco hums on DCC – don't leave it there), the blanking plug still in, "
                        + "dirty wheels or track, or a decoder that needs a motor load it doesn't have. Check the loco runs on the main "
                        + "under its address first.",
                    suggestion: nil)
            }
            var s = current
            s.limitmA = max(10, Int(Double(rise) * 0.7))
            return Verdict(
                summary: "Decoder pulses are too weak: peak \(rise) mA above resting, threshold is \(limit) mA",
                detail: "The decoder is answering but its pulse doesn't reach the \(limit) mA ACK limit – common with small "
                    + "coreless or N gauge motors. Lowering the limit to about 70% of the measured rise usually fixes it.",
                suggestion: s)
        }
        // Tall enough but outside the timing window.
        let tall = samples.filter { !$0.acked && $0.pulseUs > 0 }
        if let longest = tall.map(\.pulseUs).max(), longest > current.maxPulseUs {
            var s = current
            s.maxPulseUs = min(100_000, Int(Double(longest) * 1.5))
            return Verdict(summary: "Pulses are longer than the \(current.maxPulseUs) µs maximum (\(longest) µs seen)",
                           detail: "Some decoders, often sound decoders, hold the pulse longer than the standard 6 ms.",
                           suggestion: s)
        }
        if let shortest = tall.map(\.pulseUs).min(), shortest < current.minPulseUs {
            var s = current
            s.minPulseUs = max(500, Int(Double(shortest) * 0.7))
            return Verdict(summary: "Pulses are shorter than the \(current.minPulseUs) µs minimum (\(shortest) µs seen)",
                           detail: "The decoder's pulse is brief; lowering the minimum duration lets it count.",
                           suggestion: s)
        }
        return Verdict(summary: "Mixed results: \(ackCount) ACK, \(noAckCount) no-ACK",
                       detail: "Peak \(peak) mA against \(b) mA resting. Intermittent ACKs usually point to dirty wheels or track, "
                           + "or pickups. Raising RETRY to 4 can also help.",
                       suggestion: { var s = current; s.retry = max(current.retry, 4); return s }())
    }
}
