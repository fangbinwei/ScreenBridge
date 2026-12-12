import Foundation
import IOKit
import CoreGraphics
import BridgeCore

/// Raw EDIDs from the I/O Registry, matched to displays by vendor, model and serial.
/// Apple silicon publishes them on IOPortTransportStateDisplayPort ("EDID"); Intel
/// Macs on IODisplayConnect ("IODisplayEDID").
enum DisplayEDID {
    static func all() -> [EDIDInfo] {
        var result: [EDIDInfo] = []
        for (service, key) in [("IOPortTransportStateDisplayPort", "EDID"), ("IODisplayConnect", "IODisplayEDID")] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(service), &iterator) == KERN_SUCCESS
            else { continue }
            defer { IOObjectRelease(iterator) }
            while case let entry = IOIteratorNext(iterator), entry != 0 {
                defer { IOObjectRelease(entry) }
                let value = IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                                            IOOptionBits(kIORegistryIterateRecursively))
                if let data = value as? Data, let info = EDIDInfo.parse([UInt8](data)) { result.append(info) }
            }
        }
        return result
    }

    /// The EDID of one display (see EDIDInfo.match).
    static func info(for display: CGDirectDisplayID, in all: [EDIDInfo]) -> EDIDInfo? {
        EDIDInfo.match(vendor: CGDisplayVendorNumber(display), product: CGDisplayModelNumber(display),
                       serial: CGDisplaySerialNumber(display), in: all)
    }
}
