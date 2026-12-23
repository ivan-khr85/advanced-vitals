import Foundation
import Testing
@testable import AdvancedVitals

struct TicksTests {
    @Test func averagesTheTimeBetweenTwoMoments() {
        let start = Ticks(user: 100, system: 50, idle: 850, nice: 0), end = Ticks(user: 130, system: 60, idle: 900, nice: 10)
        #expect(Ticks.usage(from: start, to: end) == 50)
    }

    @Test func isZeroWithoutTimeBetween() {
        let moment = Ticks(user: 1, system: 2, idle: 3, nice: 4)
        #expect(Ticks.usage(from: moment, to: moment) == 0)
        #expect(Ticks.usage(from: moment, to: Ticks()) == 0)
    }

    @Test func thisMacCounts() {
        let ticks = Ticks.now
        #expect(ticks.user > 0 && ticks.system > 0 && ticks.idle > 0)
    }
}

struct MeterTests {
    private let now = ContinuousClock.now

    private func counters(secondsAgo seconds: Double) -> Counters {
        Counters(time: now - .seconds(seconds), ticks: Ticks(), traffic: Traffic())
    }

    @Test func givesEveryReaderTheirOwnAverages() {
        var meter = Meter()
        meter.remember(.sample, counters(secondsAgo: 60), for: "a", pause: .zero)
        meter.remember(.sample, counters(secondsAgo: 5), for: "b", pause: .zero)
        #expect(meter.start(for: "a", at: now) == counters(secondsAgo: 60))
        #expect(meter.start(for: "b", at: now) == counters(secondsAgo: 5))
        #expect(meter.start(for: "c", at: now) == nil)
    }

    @Test(arguments: [0.2, 901]) func startsAgainWhenTheLastRequestIsTooCloseOrTooOld(seconds: Double) {
        var meter = Meter()
        meter.remember(.sample, counters(secondsAgo: seconds), for: "a", pause: .zero)
        #expect(meter.start(for: "a", at: now) == nil)
    }

    @Test func forgetsTheReaderWhoAskedLongestAgo() {
        var meter = Meter()
        for reader in 0..<40 { meter.remember(.sample, counters(secondsAgo: Double(100 - reader)), for: "\(reader)", pause: .zero) }
        #expect(meter.start(for: "0", at: now) == nil)
        #expect(meter.start(for: "39", at: now) != nil)
    }

    @Test func repeatsTheLastAnswerOnlyDuringThePause() {
        var meter = Meter()
        meter.remember(.sample, counters(secondsAgo: 40), for: "a", pause: .seconds(50))
        meter.remember(.sample, counters(secondsAgo: 40), for: "b", pause: .seconds(30))
        meter.remember(.sample, counters(secondsAgo: 0), for: "c", pause: .zero)
        #expect(meter.vitals(for: "a", at: now)?.json == Vitals.sample.json)
        #expect(meter.vitals(for: "b", at: now) == nil)
        #expect(meter.vitals(for: "c", at: now) == nil)
        #expect(meter.vitals(for: "d", at: now) == nil)
        #expect(meter.start(for: "a", at: now) == counters(secondsAgo: 40))
    }

    private func pause(usage: Double, period: Double) -> Double {
        Vitals.Processor(usage: usage, period: period, load: [], thermalState: "nominal").pause / .seconds(1)
    }

    /// More than a second either way doesn't change how often somebody gets new numbers who asks every 5.
    @Test(arguments: [(12.0, 5.0), (49.9, 5), (50, 10), (79.9, 10), (80, 15), (100, 15)])
    func measuresLessOftenOnABusyMac(usage: Double, seconds: Double) {
        let pause = pause(usage: usage, period: 5)
        #expect([5.0, 10, 15].first { $0 - 1.5 > pause } == seconds)
        #expect([5.0, 10, 15].first { $0 + 1.5 > pause } == seconds)
    }

    @Test func doesNotTrustTheFirstSecond() {
        #expect(pause(usage: 100, period: 1) == 0)
    }
}

struct DriveTests {
    @Test func countsTheUsedPartOfAVolume() {
        #expect(Volume(name: "Disk", isStartupDisk: true, size: 1000, free: 250).usage == 75)
        #expect(Volume(name: "Empty", isStartupDisk: false, size: 0, free: 0).usage == 0)
        #expect(Volume(name: "Strange", isStartupDisk: false, size: 10, free: 20).usage == 0)
    }

    @Test func asksAnSSDTwiceADayAtMost() {
        #expect(HealthLogs.interval >= .seconds(12 * 3600))
        #expect(Drives.now.ssds == Drives.now.ssds)
    }

    @Test func findsTheStartupDisk() {
        let volumes = Drives.now.volumes
        #expect(volumes.first?.isStartupDisk == true)
        #expect(volumes.filter(\.isStartupDisk).count == 1)
    }
}

struct PowerTests {
    /// Between a sleeping laptop and a Mac Studio at full load.
    @Test func makesSenseWhenThereIsAny() {
        guard let power = Vitals.Power.now(isPluggedIn: true) else { return }
        #expect(power.watts > 0 && power.watts < 600)
        #expect(Vitals.Power.now(isPluggedIn: false)?.incoming == 0)
    }

    @Test(arguments: [(2.34, 1), (87.2, 0)])
    func showsTenthsOnlyWhenTheyMatter(watts: Double, digits: Int) {
        #expect(Vitals.Power(watts: watts, incoming: nil).line == "\(watts.formatted(.number.precision(.fractionLength(digits)))) W")
    }
}

struct ChargerTests {
    private let details: [String: Any] = ["Name": "96W USB-C Power Adapter", "Watts": 94, "SerialString": "C4H1234567890", "Manufacturer": "Apple Inc.", "Model": "0x7002"]

    @Test func isTheSameEveryTimeButKeepsItsSerialNumberToItself() {
        let charger = Vitals.Charger(details: details)
        #expect(charger == Vitals.Charger(details: details))
        #expect(charger.name == "96W USB-C Power Adapter" && charger.watts == 94)
        #expect(!"\(charger)".contains("C4H"))
        #expect(charger.id != Vitals.Charger(details: details.merging(["SerialString": "C4H0987654321"]) { $1 }).id)
    }

    @Test func hasANameEvenWhenItDoesNotTellIt() {
        #expect(Vitals.Charger(details: ["Watts": 60]).name == "60W charger")
        #expect(Vitals.Charger(details: [:]).name == "Charger")
    }
}

struct BatteryTests {
    @Test func roundsHealthDownAndStopsAtAHundred() {
        #expect(Vitals.Battery.health(now: 5436, new: 6075) == 89)
        #expect(Vitals.Battery.health(now: 6100, new: 6075) == 100)
        #expect(Vitals.Battery.health(now: nil, new: 6075) == nil)
    }
}

struct JSONTests {
    /// The names are a promise to everybody who reads the API: change them only in a new version of the path.
    @Test func keepsTheNamesOfVersionOne() throws {
        var fields: Set<String> = []
        func collect(_ value: Any, _ path: String) {
            if let object = value as? [String: Any] {
                for (key, value) in object { collect(value, path.isEmpty ? key : "\(path).\(key)") }
            } else if let list = value as? [[String: Any]] {
                for value in list { collect(value, "\(path)[]") }
            } else {
                fields.insert(path)
            }
        }
        collect(try JSONSerialization.jsonObject(with: Vitals.sample.json), "")
        #expect(fields == [
            "app", "time", "battery.charge", "battery.charger.id", "battery.charger.name", "battery.charger.watts", "battery.cycles", "battery.health", "battery.isCharging", "battery.isPluggedIn", "graphics.usage",
            "mac.chip", "mac.cores", "mac.macOS", "mac.model", "mac.startedAt", "memory.pressure", "memory.size", "memory.swapUsed", "memory.usage", "memory.used",
            "network.bytesReceived", "network.bytesSent", "network.receivedPerSecond", "network.sentPerSecond",
            "power.incoming", "power.watts", "processor.load", "processor.period", "processor.thermalState", "processor.usage",
            "ssds[].bytesRead", "ssds[].bytesWritten", "ssds[].isHealthy", "ssds[].isInternal", "ssds[].mediaErrors", "ssds[].model", "ssds[].name",
            "ssds[].powerCycles", "ssds[].powerOnHours", "ssds[].spare", "ssds[].spareThreshold", "ssds[].unsafeShutdowns", "ssds[].wear",
            "volumes[].free", "volumes[].isStartupDisk", "volumes[].name", "volumes[].size", "volumes[].usage",
        ])
    }

    @Test func tellsNothingPersonal() {
        let text = String(decoding: Vitals.sample.json, as: UTF8.self).lowercased()
        for name in [NSUserName(), NSFullUserName(), Address.current.name, Address.current.host] where name.count > 3 {
            #expect(!text.contains(name.lowercased()))
        }
        #expect(!text.contains("serial"))
    }
}

struct MetricsTests {
    @Test func writesEveryFamilyOnceWithItsType() {
        let lines = Metrics.sample.split(separator: "\n")
        let types = lines.filter { $0.hasPrefix("# TYPE ") }.map { $0.split(separator: " ")[2] }
        #expect(Set(types).count == types.count)
        #expect(lines.contains("mac_cpu_seconds_total{mode=\"user\"} 1.5"))
        #expect(lines.contains("mac_ssd_wear_ratio{ssd=\"Macintosh HD\",model=\"APPLE SSD\"} 0.04"))
        #expect(lines.contains("mac_battery_charge_ratio 0.8"))
        #expect(lines.contains("mac_power_watts 27.7"))
        #expect(lines.contains("mac_incoming_power_watts 29.1"))
        #expect(Metrics.sample.hasSuffix("\n"))
    }

    @Test func escapesNames() {
        #expect(Metrics.sample.contains("mac_volume_free_bytes{volume=\"My \\\"fast\\\" \\\\ disk\"} 250"))
    }
}

struct HomeAssistantTests {
    private let address = Address(name: "Anna’s Mac", host: "Annas-Mac")

    @Test func namesThingsAfterTheMac() {
        let text = HomeAssistant(address: address, url: address.url(for: .network, port: 48257)).configuration(for: .sample)
        #expect(text.contains("resource: http://Annas-Mac.local:48257/v1/vitals"))
        #expect(text.contains("Authorization: !secret advanced_vitals_annas_mac"))
        #expect(text.contains("unique_id: advanced_vitals_annas_mac_macintosh_hd_ssd_wear"))
        #expect(text.contains("name: \"Anna’s Mac processor\""))
    }

    @Test func asksOnlyForWhatThisMacHas() {
        let text = HomeAssistant(address: address, url: "http://localhost:1").configuration(for: .desktop)
        #expect(!text.contains("battery"))
        #expect(!text.contains("graphics"))
        #expect(!text.contains("power"))
        #expect(HomeAssistant(address: address, url: "http://localhost:1").configuration(for: .sample).contains("value_json.power.watts"))
    }

    @Test func logsNoErrorsWhileTheMacSleeps() {
        let lines = HomeAssistant(address: address, url: "http://localhost:1").configuration(for: .sample).split(separator: "\n").filter { $0.contains("availability:") }
        #expect(!lines.isEmpty)
        #expect(lines.allSatisfy { $0.contains("{{ value_json is defined and ") })
    }

    @Test func survivesQuotesInTheNameOfADisk() {
        let text = HomeAssistant(address: address, url: "http://localhost:1").configuration(for: .sample)
        #expect(text.contains(#"selectattr('name', 'eq', 'My \"fast\" \\\\ disk')"#))
    }

    @Test func givesALocalAddressWhenOnlyThisMacMayAsk() {
        #expect(address.url(for: .mac, port: 1) == "http://localhost:1")
        #expect(Address(name: "Mac", host: "localhost").url(for: .network, port: 1) == "http://localhost:1")
    }
}

extension Vitals {
    static let sample = example(battery: .sample, graphics: Graphics(usage: 7), power: Power(watts: 27.7, incoming: 29.1))
    static let desktop = example(battery: nil, graphics: nil, power: nil)

    private static func example(battery: Battery?, graphics: Graphics?, power: Power?) -> Vitals {
        Vitals(
            time: Date(timeIntervalSince1970: 1_800_000_000), app: "1.0", mac: .sample,
            processor: Processor(usage: 23.4, period: 60, load: [4.3, 5, 6], thermalState: "nominal"), graphics: graphics, memory: .sample,
            power: power, volumes: Drives.sampleVolumes, ssds: [.sample], battery: battery,
            network: Network(bytesReceived: 5_000_000_000, bytesSent: 1000, receivedPerSecond: 10, sentPerSecond: 5))
    }
}

extension Vitals.Mac {
    static let sample = Vitals.Mac(model: "Mac1,1", chip: "Apple M9", cores: 10, macOS: "27.2", startedAt: Date(timeIntervalSince1970: 1_790_000_000))
}

private extension Vitals.Battery {
    static let sample = Vitals.Battery(
        charge: 80, isCharging: false, isPluggedIn: true, health: 89, cycles: 180, charger: Vitals.Charger(details: ["Name": "96W USB-C Power Adapter", "Watts": 94]))
}

extension Vitals.Memory {
    static let sample = Vitals.Memory(size: 16 << 30, used: 8 << 30, usage: 50, swapUsed: 0, pressure: "normal")
}

extension Drives {
    static let sampleVolumes = [
        Volume(name: "Macintosh HD", isStartupDisk: true, size: 1000, free: 250), Volume(name: #"My "fast" \ disk"#, isStartupDisk: false, size: 1000, free: 250),
    ]
}

extension SolidState {
    static let sample = SolidState(
        name: "Macintosh HD", model: "APPLE SSD", isInternal: true, wear: 4, spare: 100, spareThreshold: 99, bytesWritten: 89_600_000_000_000,
        bytesRead: 215_500_000_000_000, powerOnHours: 5405, powerCycles: 308, unsafeShutdowns: 18, mediaErrors: 0, isHealthy: true)
}

extension Metrics {
    static let sample = text(
        counters: Counters(time: .now, ticks: Ticks(user: 150, system: 50, idle: 800, nice: 0), traffic: Traffic(received: 5_000_000_000, sent: 1)),
        mac: .sample, load: [1, 2, 3], thermalState: "nominal", graphics: Vitals.Graphics(usage: 7), memory: .sample,
        power: Vitals.Power(watts: 27.7, incoming: 29.1), volumes: Drives.sampleVolumes, ssds: [.sample], battery: .sample)
}
