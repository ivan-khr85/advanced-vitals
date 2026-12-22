import Foundation
import IOKit

/// An object of the I/O Registry.
final class RegistryEntry {
    let object: io_registry_entry_t

    private init(owning object: io_registry_entry_t) { self.object = object }
    deinit { IOObjectRelease(object) }

    var id: UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(object, &id)
        return id
    }

    /// This object and everything above it, up to the root.
    var ancestors: [RegistryEntry] {
        var iterator: io_iterator_t = 0
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        guard IORegistryEntryCreateIterator(object, kIOServicePlane, options, &iterator) == KERN_SUCCESS else { return [self] }
        return [self] + Self.all(of: iterator)
    }

    subscript(key: String) -> Any? {
        IORegistryEntryCreateCFProperty(object, key as CFString, nil, 0)?.takeRetainedValue()
    }

    static func services(matching dictionary: CFDictionary?) -> [RegistryEntry] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, dictionary, &iterator) == KERN_SUCCESS else { return [] }
        return all(of: iterator)
    }

    static func services(ofClass name: String) -> [RegistryEntry] { services(matching: IOServiceMatching(name)) }

    /// The class keeps the search short: without it the kernel looks through everything it knows.
    static func services(ofClass name: String, having property: String) -> [RegistryEntry] {
        services(matching: [kIOProviderClassKey: name, kIOPropertyMatchKey: [property: true]] as CFDictionary)
    }

    /// The disk with a name like `disk3s1`.
    static func disk(named name: String) -> RegistryEntry? {
        services(matching: IOBSDNameMatching(kIOMainPortDefault, 0, name)).first
    }

    private static func all(of iterator: io_iterator_t) -> [RegistryEntry] {
        defer { IOObjectRelease(iterator) }
        var entries: [RegistryEntry] = []
        while case let next = IOIteratorNext(iterator), next != 0 { entries.append(RegistryEntry(owning: next)) }
        return entries
    }
}

/// A number or a text that the kernel keeps.
enum Kernel {
    static func number(_ name: String) -> Int? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        // Some of them are 32 bits wide and fill only the lower half.
        return size == MemoryLayout<Int32>.size ? Int(Int32(truncatingIfNeeded: value)) : Int(value)
    }

    static func text(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    static func value<Value: BitwiseCopyable>(_ name: String, _ initial: Value) -> Value? {
        var value = initial
        var size = MemoryLayout<Value>.size
        let status = withUnsafeMutableBytes(of: &value) { sysctlbyname(name, $0.baseAddress, &size, nil, 0) }
        return status == 0 && size == MemoryLayout<Value>.size ? value : nil
    }
}
