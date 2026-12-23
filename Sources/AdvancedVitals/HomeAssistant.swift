import Foundation

/// The configuration for Home Assistant, ready for this Mac: one request every 10 seconds feeds all its sensors.
struct HomeAssistant {
    let address: Address
    let url: String

    private struct Sensor {
        let name: String
        let template: String
        var options: [(String, String)] = []
        /// When the disk behind it may be unplugged.
        var isAvailable: String?
    }

    func configuration(for vitals: Vitals) -> String {
        let secret = "advanced_vitals_\(address.key)"
        var lines = [
            "# Advanced Vitals on \(address.name)",
            "# 1. Put this into configuration.yaml. If it already has rest:, add only the list below to it.",
            "# 2. Put the token into secrets.yaml:",
            "#    \(secret): Bearer PASTE-THE-TOKEN-HERE",
            "# 3. Restart Home Assistant.",
            "rest:",
            "  - resource: \(url)/v1/vitals",
            "    headers:",
            "      Authorization: !secret \(secret)",
            "    scan_interval: 10",
            "    timeout: 20",
            "    sensor:",
        ]
        lines += sensors(for: vitals).flatMap(yaml)
        lines += ["    binary_sensor:"] + problems(for: vitals).flatMap(yaml)
        return lines.joined(separator: "\n") + "\n"
    }

    private func sensors(for vitals: Vitals) -> [Sensor] {
        let percent = [("unit_of_measurement", "%"), ("state_class", "measurement")]
        let written = [("device_class", "data_size"), ("unit_of_measurement", "TB"), ("state_class", "total_increasing")]
        let speed = [("device_class", "data_rate"), ("unit_of_measurement", "MB/s"), ("state_class", "measurement")]
        var sensors = [
            Sensor(name: "processor", template: "value_json.processor.usage", options: percent + icon("cpu-64-bit")),
            Sensor(name: "load", template: "value_json.processor.load[0]", options: [("state_class", "measurement")] + icon("gauge")),
            Sensor(name: "memory", template: "value_json.memory.usage", options: percent + icon("memory")),
        ]
        if vitals.graphics != nil { sensors.append(Sensor(name: "graphics", template: "value_json.graphics.usage", options: percent + icon("expansion-card"))) }
        if vitals.power != nil {
            let watts = [("device_class", "power"), ("unit_of_measurement", "W"), ("state_class", "measurement")]
            sensors.append(Sensor(name: "power", template: "value_json.power.watts", options: watts, isAvailable: "value_json.power is defined"))
        }
        for volume in vitals.volumes {
            let found = find(volume.name, in: "volumes")
            sensors.append(Sensor(name: "\(volume.name) used", template: "\(found).usage", options: percent + icon("harddisk"), isAvailable: volume.isStartupDisk ? nil : exists(volume.name, in: "volumes")))
        }
        for ssd in vitals.ssds {
            let found = find(ssd.name, in: "ssds"), isAvailable = ssd.isInternal ? nil : exists(ssd.name, in: "ssds")
            sensors.append(Sensor(name: "\(ssd.name) SSD wear", template: "\(found).wear", options: percent + icon("chart-donut"), isAvailable: isAvailable))
            sensors.append(Sensor(name: "\(ssd.name) SSD written", template: "(\(found).bytesWritten / 1e12) | round(2)", options: written, isAvailable: isAvailable))
        }
        if vitals.battery != nil {
            sensors.append(Sensor(name: "battery", template: "value_json.battery.charge", options: [("device_class", "battery")] + percent))
            sensors.append(Sensor(name: "battery health", template: "value_json.battery.health", options: percent + icon("battery-heart-variant")))
        }
        sensors += [
            Sensor(name: "received", template: "(value_json.network.receivedPerSecond / 1e6) | round(2)", options: speed + icon("download")),
            Sensor(name: "sent", template: "(value_json.network.sentPerSecond / 1e6) | round(2)", options: speed + icon("upload")),
            Sensor(name: "started", template: "value_json.mac.startedAt", options: [("device_class", "timestamp")]),
        ]
        return sensors
    }

    private func problems(for vitals: Vitals) -> [Sensor] {
        vitals.ssds.map { ssd in
            Sensor(name: "\(ssd.name) SSD problem", template: "not \(find(ssd.name, in: "ssds")).isHealthy", options: [("device_class", "problem")], isAvailable: ssd.isInternal ? nil : exists(ssd.name, in: "ssds"))
        }
    }

    private func icon(_ name: String) -> [(String, String)] { [("icon", "mdi:\(name)")] }

    private func find(_ name: String, in list: String) -> String { "(value_json.\(list) | selectattr('name', 'eq', \(jinja(name))) | first)" }
    private func exists(_ name: String, in list: String) -> String { "value_json.\(list) | selectattr('name', 'eq', \(jinja(name))) | list | count > 0" }

    private func yaml(_ sensor: Sensor) -> [String] {
        let id = Address(name: "", host: "\(address.key) \(sensor.name)").key
        var lines = ["      - name: \(quoted("\(address.name) \(sensor.name)"))", "        unique_id: advanced_vitals_\(id)", "        value_template: \(quoted("{{ \(sensor.template) }}"))"]
        // Home Assistant has no value_json while the Mac sleeps, and would log an error at every request
        if let isAvailable = sensor.isAvailable { lines.append("        availability: \(quoted("{{ value_json is defined and \(isAvailable) }}"))") }
        return lines + sensor.options.map { "        \($0): \($1 == "%" ? quoted($1) : $1)" }
    }

    /// A text of JSON is also a text of YAML.
    private func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    private func jinja(_ text: String) -> String { "'\(text.replacing("\\", with: "\\\\").replacing("'", with: "\\'"))'" }
}
