import Foundation
import Hardware
import IOKit
import Synchronization

/// A disk that Finder shows, as much of it as matters when it fills up.
struct Volume: Encodable, Equatable {
    let name: String
    let isStartupDisk: Bool
    let size: UInt64
    let free: UInt64
    /// In percent.
    let usage: Double

    init(name: String, isStartupDisk: Bool, size: UInt64, free: UInt64) {
        self.name = name
        self.isStartupDisk = isStartupDisk
        self.size = size
        self.free = free
        usage = size > 0 ? (Double(size - min(free, size)) / Double(size) * 100).rounded(toPlaces: 1) : 0
    }
}

/// An SSD and what its own health log says. The log has the temperature too, but the app reads it twice a day, and an old
/// temperature says nothing.
struct SolidState: Encodable, Equatable {
    /// The names of its disks in Finder, or the model when none of them is mounted.
    let name: String
    let model: String
    let isInternal: Bool
    /// The part of the endurance the manufacturer promises that is used up, in percent. A drive can live on past 100.
    let wear: Int
    /// Spare blocks left, in percent, and the level at which the drive warns.
    let spare: Int
    let spareThreshold: Int
    let bytesWritten: UInt64
    let bytesRead: UInt64
    let powerOnHours: UInt64
    let powerCycles: UInt64
    let unsafeShutdowns: UInt64
    let mediaErrors: UInt64
    /// The drive itself reports no problem.
    let isHealthy: Bool
}

extension SolidState {
    init(name: String, model: String, isInternal: Bool, health: NVMeHealth) {
        self.init(
            name: name, model: model, isInternal: isInternal, wear: Int(health.used), spare: Int(health.spare),
            spareThreshold: Int(health.spareThreshold), bytesWritten: health.bytesWritten, bytesRead: health.bytesRead,
            powerOnHours: health.powerOnHours, powerCycles: health.powerCycles, unsafeShutdowns: health.unsafeShutdowns,
            mediaErrors: health.mediaErrors, isHealthy: health.warning == 0)
    }
}

/// The disks of this Mac and the SSDs they are on.
struct Drives {
    var volumes: [Volume] = []
    var ssds: [SolidState] = []

    static var now: Drives {
        let drives = RegistryEntry.services(ofClass: "IOBlockStorageDevice", having: NVMeSMARTCapable)
        let ids = Set(drives.map(\.id))
        let mounted = MountedVolume.all.filter { !$0.isDiskImage }
        var names: [UInt64: [String]] = [:]
        for disk in mounted {
            if let drive = disk.path.first(where: { ids.contains($0.id) }) { names[drive.id, default: []].append(disk.volume.name) }
        }
        let logs = HealthLogs.logs(of: drives)
        return Drives(
            volumes: mounted.map(\.volume).sorted { ($0.isStartupDisk ? 0 : 1, $0.name) < ($1.isStartupDisk ? 0 : 1, $1.name) },
            ssds: drives.compactMap { drive in logs[drive.id].map { SolidState(drive, names: names[drive.id] ?? [], log: $0) } }
                .sorted { ($0.isInternal ? 0 : 1, $0.name) < ($1.isInternal ? 0 : 1, $1.name) })
    }
}

/// What the SSDs said last, for the menu and the API together.
enum HealthLogs {
    /// The health of an SSD changes over months, and asking for it wakes the drive.
    static let interval = Duration.seconds(12 * 3600)

    private static let last = Mutex<[UInt64: (read: ContinuousClock.Instant, log: NVMeHealth)]>([:])

    static func logs(of drives: [RegistryEntry]) -> [UInt64: NVMeHealth] {
        last.withLock { last in
            let known = last.filter { ContinuousClock.now - $0.value.read < interval }
            last = [:]
            for drive in drives {
                var log = NVMeHealth()
                last[drive.id] = known[drive.id] ?? (NVMeReadHealth(drive.object, &log) ? (.now, log) : nil)
            }
            return last.mapValues(\.log)
        }
    }
}

private extension SolidState {
    init(_ drive: RegistryEntry, names: [String], log: NVMeHealth) {
        let device = drive["Device Characteristics"] as? [String: Any]
        let connection = drive["Protocol Characteristics"] as? [String: Any]
        let model = (device?["Product Name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? "SSD"
        self.init(
            name: names.isEmpty ? model : names.sorted().joined(separator: ", "), model: model,
            isInternal: connection?["Physical Interconnect Location"] as? String == "Internal", health: log)
    }
}

private struct MountedVolume {
    let volume: Volume
    /// From the volume up to the drive in the I/O Registry.
    let path: [RegistryEntry]

    var isDiskImage: Bool {
        path.contains { ($0["Protocol Characteristics"] as? [String: Any])?["Physical Interconnect"] as? String == "Virtual Interface" }
    }

    static var all: [MountedVolume] {
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
        return urls.compactMap { url in
            var info = statfs()
            guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsLocal == true, statfs(url.path, &info) == 0 else { return nil }
            let device = withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let block = UInt64(info.f_bsize)
            let volume = Volume(
                name: values.volumeLocalizedName ?? url.lastPathComponent, isStartupDisk: values.volumeIsRootFileSystem == true,
                size: info.f_blocks * block, free: info.f_bavail * block)
            return MountedVolume(volume: volume, path: RegistryEntry.disk(named: URL(filePath: device).lastPathComponent)?.ancestors ?? [])
        }
    }
}

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}
