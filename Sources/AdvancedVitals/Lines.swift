import Foundation

// The numbers as the menu shows them.

extension Vitals.Processor {
    var line: String { percent(usage) }
}

extension Vitals.Memory {
    var line: String {
        let sizes = "\(gigabytes(used)) of \(gigabytes(size)) GB"
        return pressure == "normal" ? sizes : "\(sizes), \(pressure)"
    }
}

extension Vitals.Power {
    var line: String { "\(watts.formatted(.number.precision(.fractionLength(watts < 10 ? 1 : 0)))) W" }
}

extension Vitals.Battery {
    var line: String {
        let state = isCharging ? ", charging" : isPluggedIn ? ", plugged in" : ""
        return percent(Double(charge)) + state
    }
}

extension Volume {
    var line: String { "\(bytes(free)) of \(bytes(size))" }
}

extension SolidState {
    var line: String { isHealthy ? percent(Double(wear)) : "\(percent(Double(wear))), problem" }

    var details: [String] {
        let health = isHealthy ? "The drive reports no problem" : "The drive reports a problem, make a backup"
        return [
            "\(model), \(isInternal ? "internal" : "external")", health,
            "\(percent(Double(wear))) of its rated life is used", "\(bytes(bytesWritten)) written, \(bytes(bytesRead)) read",
            "\(percent(Double(spare))) of the spare blocks are left",
            "\(powerOnHours.formatted()) hours on, \(powerCycles.formatted()) starts, \(unsafeShutdowns.formatted()) without a shutdown",
            "\(mediaErrors.formatted()) data errors",
        ]
    }
}

private func percent(_ value: Double) -> String { (value / 100).formatted(.percent.precision(.fractionLength(0))) }
private func bytes(_ count: UInt64) -> String { Int64(clamping: count).formatted(.byteCount(style: .file)) }
/// Memory is counted in powers of two.
private func gigabytes(_ count: UInt64) -> String { (Double(count) / 0x4000_0000).formatted(.number.precision(.fractionLength(0...1))) }
