import CryptoKit
import Foundation
import Hardware
import IOKit
import IOKit.ps

/// Everything the app knows about this Mac at one moment. This is also the answer of `/v1/vitals`, so a new version may
/// add fields here but not change or remove them. No names of people, computers or networks and no serial numbers.
struct Vitals: Encodable {
    struct Mac: Encodable, Equatable {
        /// Apple's name of the model, such as `Mac17,16`.
        let model: String
        let chip: String
        let cores: Int
        let macOS: String
        let startedAt: Date
    }

    struct Processor: Encodable, Equatable {
        /// The average over `period`, in percent of all cores.
        let usage: Double
        /// In seconds.
        let period: Double
        /// How many processes wanted to run at once, on average over 1, 5 and 15 minutes.
        let load: [Double]
        /// How hot the Mac is: nominal, fair, serious or critical. From serious on macOS slows it down.
        let thermalState: String
    }

    struct Graphics: Encodable, Equatable {
        /// At this moment, in percent.
        let usage: Int
    }

    struct Memory: Encodable, Equatable {
        let size: UInt64
        /// As Activity Monitor counts it: apps, wired and compressed memory.
        let used: UInt64
        /// In percent.
        let usage: Double
        let swapUsed: UInt64
        /// normal, warning or critical.
        let pressure: String
    }

    struct Power: Encodable, Equatable {
        /// What the whole Mac uses at this moment.
        let watts: Double
        /// What comes in from the power supply, with what goes into the battery. Zero on battery.
        let incoming: Double?
    }

    struct Battery: Encodable, Equatable {
        /// In percent.
        let charge: Int
        let isCharging: Bool
        let isPluggedIn: Bool
        /// What is left of the capacity of a new battery, in percent.
        let health: Int?
        let cycles: Int?
        /// Missing on battery.
        let charger: Charger?
    }

    struct Charger: Encodable, Equatable {
        /// Tells one charger from another without giving away its serial number.
        let id: String
        let name: String
        let watts: Int?
    }

    struct Network: Encodable, Equatable {
        let bytesReceived: UInt64
        let bytesSent: UInt64
        let receivedPerSecond: Double
        let sentPerSecond: Double
    }

    let time: Date
    let app: String
    let mac: Mac
    let processor: Processor
    let graphics: Graphics?
    let memory: Memory
    /// Missing in a virtual machine.
    var power: Power?
    let volumes: [Volume]
    let ssds: [SolidState]
    /// Null on a Mac without a battery.
    let battery: Battery?
    let network: Network
}

extension Vitals {
    init(from start: Counters, to end: Counters, drives: Drives) {
        let seconds = max((end.time - start.time) / .seconds(1), 0.001)
        time = Date()
        app = Self.appVersion
        mac = .current
        processor = Processor(
            usage: Ticks.usage(from: start.ticks, to: end.ticks), period: seconds.rounded(toPlaces: 1), load: Self.load,
            thermalState: Self.thermalState)
        graphics = .now
        memory = .now
        battery = .now
        power = .now(isPluggedIn: battery?.isPluggedIn ?? true)
        volumes = drives.volumes
        ssds = drives.ssds
        // The counters start again when an interface goes away.
        func speed(_ start: UInt64, _ end: UInt64) -> Double { end > start ? (Double(end - start) / seconds).rounded() : 0 }
        network = Network(
            bytesReceived: end.traffic.received, bytesSent: end.traffic.sent,
            receivedPerSecond: speed(start.traffic.received, end.traffic.received), sentPerSecond: speed(start.traffic.sent, end.traffic.sent))
    }

    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    static var load: [Double] {
        var averages = [Double](repeating: 0, count: 3)
        getloadavg(&averages, 3)
        return averages.map { $0.rounded(toPlaces: 2) }
    }

    static var thermalState: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    var json: Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Only numbers and texts, so there is nothing that can't be encoded.
        return (try? encoder.encode(self)) ?? Data()
    }
}

extension Vitals.Processor {
    /// How long the numbers of a busy Mac stay good enough, because measuring again would only add to the load. Somebody who
    /// asks every 5 seconds gets new ones every 5, 10 or 15: a pause ends well before the question that it has to let through.
    var pause: Duration {
        // The first second after a start or a sleep says too little about how busy the Mac is.
        guard period >= 3 else { return .zero }
        return switch usage {
        case 80...: .seconds(12)
        case 50...: .seconds(7)
        default: .zero
        }
    }
}

extension Vitals.Mac {
    static let current: Vitals.Mac = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let number = [version.majorVersion, version.minorVersion] + (version.patchVersion > 0 ? [version.patchVersion] : [])
        return Vitals.Mac(
            model: Kernel.text("hw.model") ?? "Mac", chip: Kernel.text("machdep.cpu.brand_string") ?? "",
            cores: ProcessInfo.processInfo.processorCount, macOS: number.map(String.init).joined(separator: "."),
            startedAt: Date(timeIntervalSince1970: TimeInterval(Kernel.value("kern.boottime", timeval())?.tv_sec ?? 0)))
    }()
}

extension Vitals.Memory {
    static var now: Vitals.Memory {
        var pages = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &pages) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        let size = ProcessInfo.processInfo.physicalMemory
        let apps = UInt64(pages.internal_page_count) - min(UInt64(pages.purgeable_count), UInt64(pages.internal_page_count))
        let used = min((apps + UInt64(pages.wire_count) + UInt64(pages.compressor_page_count)) * UInt64(getpagesize()), size)
        let pressure = switch Kernel.number("kern.memorystatus_vm_pressure_level") {
        case 2: "warning"
        case 4: "critical"
        default: "normal"
        }
        return Vitals.Memory(
            size: size, used: used, usage: (Double(used) / Double(size) * 100).rounded(toPlaces: 1),
            swapUsed: Kernel.value("vm.swapusage", xsw_usage())?.xsu_used ?? 0, pressure: pressure)
    }
}

extension Vitals.Power {
    private static let smc = SMCOpen()

    static func now(isPluggedIn: Bool) -> Vitals.Power? {
        guard let watts = read(SMCSystemPower), watts > 0 else { return nil }
        return Vitals.Power(watts: watts, incoming: isPluggedIn ? read(SMCIncomingPower) : 0)
    }

    private static func read(_ power: SMCPower) -> Double? {
        var watts: Float = 0
        guard smc != 0, SMCReadPower(smc, power, &watts), watts >= 0 else { return nil }
        return Double(watts).rounded(toPlaces: 1)
    }
}

extension Vitals.Graphics {
    static var now: Vitals.Graphics? {
        let usage = RegistryEntry.services(ofClass: "IOAccelerator").compactMap {
            ($0["PerformanceStatistics"] as? [String: Any])?["Device Utilization %"] as? Int
        }
        return usage.max().map(Vitals.Graphics.init)
    }
}

extension Vitals.Charger {
    init(details: [String: Any]) {
        watts = details["Watts"] as? Int
        name = details["Name"] as? String ?? watts.map { "\($0)W charger" } ?? "Charger"
        let marks = ["Manufacturer", "Model", "SerialString"].map { details[$0] as? String ?? "" } + [name]
        id = SHA256.hash(data: Data(marks.joined(separator: "|").utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}

extension Vitals.Battery {
    static var now: Vitals.Battery? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        let battery = sources.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
            .first { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }
        guard let battery, let charge = battery[kIOPSCurrentCapacityKey] as? Int else { return nil }
        let device = RegistryEntry.services(ofClass: "AppleSmartBattery").first
        let details = device?["BatteryData"] as? [String: Any]
        func capacity(_ key: String) -> Double? { ((details?[key] ?? device?[key]) as? Int).flatMap { $0 > 0 ? Double($0) : nil } }
        let isPluggedIn = battery[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        return Vitals.Battery(
            charge: charge, isCharging: battery[kIOPSIsChargingKey] as? Bool == true, isPluggedIn: isPluggedIn,
            health: health(now: capacity("NominalChargeCapacity"), new: capacity("DesignCapacity")), cycles: device?["CycleCount"] as? Int,
            charger: isPluggedIn ? (device?["AdapterDetails"] as? [String: Any]).map(Vitals.Charger.init) : nil)
    }

    /// Rounded down and at most 100, as System Settings shows it.
    static func health(now: Double?, new: Double?) -> Int? {
        guard let now, let new else { return nil }
        return min(Int(now / new * 100), 100)
    }
}
