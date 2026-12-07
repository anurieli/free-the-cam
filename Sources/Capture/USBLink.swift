import Foundation
import IOKit

/// How fast a USB camera's cable connection is.
enum USBLink {
    /// Megabits a second, or nil when it is not a USB camera. A USB camera's id ends in its vendor and product,
    /// 4 digits each, after its place on the bus.
    static func speed(cameraID: String) -> Int? {
        guard let parts = parse(cameraID) else { return nil }
        var found: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &found) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(found) }
        while case let device = IOIteratorNext(found), device != 0 {
            defer { IOObjectRelease(device) }
            func number(_ key: String) -> Int? {
                (IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
            }
            guard number("locationID") == parts.place, number("idVendor") == parts.vendor, number("idProduct") == parts.product else { continue }
            return number("Device Speed").flatMap { [0: 2, 1: 12, 2: 480, 3: 5000, 4: 10000, 5: 20000][$0] }
        }
        return nil
    }

    static func parse(_ id: String) -> (place: Int, vendor: Int, product: Int)? {
        guard id.hasPrefix("0x"), let all = UInt64(id.dropFirst(2), radix: 16) else { return nil }
        let place = Int(all >> 32)
        guard place > 0 else { return nil }
        return (place, Int((all >> 16) & 0xffff), Int(all & 0xffff))
    }
}
