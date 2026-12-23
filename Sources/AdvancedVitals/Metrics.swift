import Foundation

/// The same numbers for Prometheus. It works out averages itself, so here are the plain counters.
enum Metrics {
    private enum Kind: String {
        case counter
        case gauge
    }

    static func text(counters: Counters, drives: Drives) -> String {
        let battery = Vitals.Battery.now
        return text(
            counters: counters, mac: .current, load: Vitals.load, thermalState: Vitals.thermalState, graphics: .now, memory: .now,
            power: .now(isPluggedIn: battery?.isPluggedIn ?? true), volumes: drives.volumes, ssds: drives.ssds, battery: battery)
    }

    static func text(
        counters: Counters, mac: Vitals.Mac, load: [Double], thermalState: String, graphics: Vitals.Graphics?, memory: Vitals.Memory,
        power: Vitals.Power?, volumes: [Volume], ssds: [SolidState], battery: Vitals.Battery?
    ) -> String {
        var text = ""
        func add(_ name: String, _ kind: Kind, _ help: String, _ samples: [([(String, String)], Double)]) {
            guard !samples.isEmpty else { return }
            text += "# HELP mac_\(name) \(help)\n# TYPE mac_\(name) \(kind)\n"
            for (labels, value) in samples {
                let list = labels.map { "\($0)=\"\(escaped($1))\"" }.joined(separator: ",")
                text += "mac_\(name)\(list.isEmpty ? "" : "{\(list)}") \(number(value))\n"
            }
        }
        func add(_ name: String, _ kind: Kind, _ help: String, _ value: Double?) { add(name, kind, help, value.map { [([], $0)] } ?? []) }
        func add(_ name: String, _ kind: Kind, _ help: String, _ value: (SolidState) -> Double) {
            add("ssd_" + name, kind, help, ssds.map { ([("ssd", $0.name), ("model", $0.model)], value($0)) })
        }

        add("info", .gauge, "The Mac and the version of Advanced Vitals.", [([("model", mac.model), ("chip", mac.chip), ("macos", mac.macOS), ("app", Vitals.appVersion)], 1)])
        add("boot_time_seconds", .gauge, "When the Mac started, in Unix time.", mac.startedAt.timeIntervalSince1970)

        let ticks = counters.ticks
        let modes = [("user", ticks.user), ("system", ticks.system), ("nice", ticks.nice), ("idle", ticks.idle)]
        add("cpu_seconds_total", .counter, "Time of all processor cores together.", modes.map { ([("mode", $0)], Double($1) / 100) })
        for (minutes, value) in zip([1, 5, 15], load) { add("load\(minutes)", .gauge, "Average load over \(minutes) min.", value) }
        add("thermal_state", .gauge, "0 nominal, 1 fair, 2 serious, 3 critical.", ["nominal", "fair", "serious", "critical"].firstIndex(of: thermalState).map(Double.init))
        add("gpu_usage_ratio", .gauge, "How busy the graphics processor is right now.", graphics.map { Double($0.usage) / 100 })

        add("memory_size_bytes", .gauge, "Installed memory.", Double(memory.size))
        add("memory_used_bytes", .gauge, "Memory of apps, wired and compressed memory, as in Activity Monitor.", Double(memory.used))
        add("memory_pressure", .gauge, "0 normal, 1 warning, 2 critical.", ["normal", "warning", "critical"].firstIndex(of: memory.pressure).map(Double.init))
        add("swap_used_bytes", .gauge, "Memory moved to the disk.", Double(memory.swapUsed))

        add("power_watts", .gauge, "What the whole Mac uses right now.", power?.watts)
        add("incoming_power_watts", .gauge, "What comes in from the power supply right now, 0 on battery.", power?.incoming)

        add("volume_size_bytes", .gauge, "Size of a disk.", volumes.map { ([("volume", $0.name)], Double($0.size)) })
        add("volume_free_bytes", .gauge, "Free space of a disk.", volumes.map { ([("volume", $0.name)], Double($0.free)) })

        add("wear_ratio", .gauge, "Used part of the endurance that the manufacturer promises. It can go past 1.") { Double($0.wear) / 100 }
        add("spare_ratio", .gauge, "Spare blocks left.") { Double($0.spare) / 100 }
        add("written_bytes_total", .counter, "Data written since the drive was new.") { Double($0.bytesWritten) }
        add("read_bytes_total", .counter, "Data read since the drive was new.") { Double($0.bytesRead) }
        add("power_on_seconds_total", .counter, "How long the drive has been on.") { Double($0.powerOnHours) * 3600 }
        add("power_cycles_total", .counter, "How many times the drive was switched on.") { Double($0.powerCycles) }
        add("unsafe_shutdowns_total", .counter, "How many times the drive lost power without warning.") { Double($0.unsafeShutdowns) }
        add("media_errors_total", .counter, "Data that the drive could not read or write.") { Double($0.mediaErrors) }
        add("healthy", .gauge, "1 while the drive reports no problem.") { $0.isHealthy ? 1 : 0 }

        add("battery_charge_ratio", .gauge, "Charge of the battery.", battery.map { Double($0.charge) / 100 })
        add("battery_health_ratio", .gauge, "What is left of the capacity of a new battery.", battery?.health.map { Double($0) / 100 })
        add("battery_cycles_total", .counter, "Charge cycles of the battery.", battery?.cycles.map(Double.init))
        add("battery_charging", .gauge, "1 while the battery is charging.", battery.map { $0.isCharging ? 1 : 0 })
        add("battery_plugged_in", .gauge, "1 while the Mac is on power.", battery.map { $0.isPluggedIn ? 1 : 0 })

        add("network_received_bytes_total", .counter, "Data received over Wi-Fi and cables since the Mac started.", Double(counters.traffic.received))
        add("network_sent_bytes_total", .counter, "Data sent over Wi-Fi and cables since the Mac started.", Double(counters.traffic.sent))
        return text
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e18 ? String(Int64(value)) : String(value)
    }

    private static func escaped(_ value: String) -> String {
        value.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"").replacing("\n", with: "\\n")
    }
}
