import Darwin
import Foundation
import Hardware

/// How long the processor has worked and idled since the Mac started, in hundredths of a second over all its cores.
struct Ticks: Equatable {
    var user: UInt64 = 0
    var system: UInt64 = 0
    var idle: UInt64 = 0
    var nice: UInt64 = 0

    static var now: Ticks {
        var cores: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS, let info else { return Ticks() }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        var sum = Ticks()
        for core in 0..<Int(cores) {
            // One core fills its 32 bits only after more than a year.
            func ticks(_ state: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)])) }
            sum.user += ticks(CPU_STATE_USER)
            sum.system += ticks(CPU_STATE_SYSTEM)
            sum.idle += ticks(CPU_STATE_IDLE)
            sum.nice += ticks(CPU_STATE_NICE)
        }
        return sum
    }

    /// The part of the time between two moments when the processor was busy, in percent.
    static func usage(from start: Ticks, to end: Ticks) -> Double {
        let busy = Double(end.busy) - Double(start.busy), idle = Double(end.idle) - Double(start.idle)
        guard busy >= 0, idle >= 0, busy + idle > 0 else { return 0 }
        return (busy / (busy + idle) * 100).rounded(toPlaces: 1)
    }

    private var busy: UInt64 { user + system + nice }
}

/// What went through the network interfaces since the Mac started, in bytes. Only Wi-Fi and cables count: a VPN or a
/// virtual machine sends its data through them too.
struct Traffic: Equatable {
    var received: UInt64 = 0
    var sent: UInt64 = 0

    static var now: Traffic {
        guard let interfaces = if_nameindex() else { return Traffic() }
        defer { if_freenameindex(interfaces) }
        var sum = Traffic()
        var next = interfaces
        while next.pointee.if_index != 0, let name = next.pointee.if_name {
            var traffic = InterfaceTraffic()
            if strncmp(name, "en", 2) == 0, ReadInterfaceTraffic(next.pointee.if_index, &traffic) {
                sum.received += traffic.received
                sum.sent += traffic.sent
            }
            next += 1
        }
        return sum
    }
}

/// Everything that only grows. Two of them give the averages of the time between.
struct Counters: Equatable {
    let time: ContinuousClock.Instant
    let ticks: Ticks
    let traffic: Traffic

    static var now: Counters { Counters(time: .now, ticks: .now, traffic: .now) }
}

/// Remembers what each reader got last, so that everyone gets the averages since their own previous reading.
/// Nothing has to run between the requests.
struct Meter {
    /// A shorter time says little, and after a longer one the reader was away or the Mac slept.
    static let period = Duration.seconds(1)...Duration.seconds(900)
    private static let maximumReaders = 32

    private struct Reading {
        let counters: Counters
        let vitals: Vitals
        let isGoodUntil: ContinuousClock.Instant
    }

    private var last: [String: Reading] = [:]

    func start(for reader: String, at now: ContinuousClock.Instant = .now) -> Counters? {
        last[reader].flatMap { Self.period.contains(now - $0.counters.time) ? $0.counters : nil }
    }

    /// The last numbers, as long as a busy Mac has better things to do than to measure again.
    func vitals(for reader: String, at now: ContinuousClock.Instant = .now) -> Vitals? {
        last[reader].flatMap { now < $0.isGoodUntil ? $0.vitals : nil }
    }

    mutating func remember(_ vitals: Vitals, _ counters: Counters, for reader: String, pause: Duration) {
        last[reader] = Reading(counters: counters, vitals: vitals, isGoodUntil: counters.time + pause)
        if last.count > Self.maximumReaders, let oldest = last.min(by: { $0.value.counters.time < $1.value.counters.time }) { last[oldest.key] = nil }
    }
}
