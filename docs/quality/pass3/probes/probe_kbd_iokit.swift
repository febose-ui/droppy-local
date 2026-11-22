import Foundation
import IOKit

// READ-ONLY feasibility probe 1b/1c. Pure public IOKit: IOServiceGetMatchingServices,
// IORegistryEntryCreateCFProperties, IORegistryEntryGetName / GetRegistryEntryID.
// No writes, no private frameworks, no key simulation.

func entryName(_ o: io_object_t) -> String {
    var buf = [CChar](repeating: 0, count: 256)
    let kr = IORegistryEntryGetName(o, &buf)
    if kr != kIOReturnSuccess { return "(name kr=0x\(String(kr, radix: 16)))" }
    return String(cString: buf)
}
func entryClass(_ o: io_object_t) -> String {
    if let v = IORegistryEntryCreateCFProperty(o, "IOClass" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
        return v as? String ?? "?"
    }
    return "?"
}
func registryID(_ o: io_object_t) -> UInt64 {
    var id: UInt64 = 0
    _ = IORegistryEntryGetRegistryEntryID(o, &id)
    return id
}
func allProps(_ o: io_object_t) -> [String: Any] {
    var out: Unmanaged<CFMutableDictionary>? = nil
    let kr = IORegistryEntryCreateCFProperties(o, &out, kCFAllocatorDefault, 0)
    guard kr == kIOReturnSuccess, let cfdict = out?.takeRetainedValue() else { return [:] }
    return cfdict as? [String: Any] ?? [:]
}

let targets: Set<UInt64> = [4295469006, 4295469009, 4295469010, 4295469012]

var iterator: io_iterator_t = 0
let kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOService")!, &iterator)
print("IOServiceGetMatchingServices kr=0x\(String(kr, radix: 16))")
guard kr == kIOReturnSuccess else { exit(1) }
defer { IOObjectRelease(iterator) }

var count = 0
var foundTargets = 0
var o = IOIteratorNext(iterator)
while o != 0 {
    count += 1
    let id = registryID(o)
    let name = entryName(o)
    let cls = entryClass(o)
    let lower = (name + cls).lowercased()
    let nameHit = lower.contains("backlight") || lower.contains("kbd") || lower.contains("illum")
        || lower.contains("spuhid") || lower.contains("h16cam")
    let isTarget = targets.contains(id)
    if isTarget { foundTargets += 1 }
    if isTarget || nameHit {
        print("\n=== SERVICE id=\(id) name=\(name) class=\(cls)\(isTarget ? "  <== TARGET ID" : "") ===")
        let props = allProps(o)
        for key in props.keys.sorted() {
            let v = props[key]!
            let desc: String
            if let n = v as? NSNumber { desc = "NSNumber \(n.stringValue)" }
            else if let s = v as? String { desc = "String \"\(s)\"" }
            else if let d = v as? Data { desc = "Data(\(d.count)) \(d.prefix(24).map { String(format: "%02X",$0) }.joined())" }
            else if let arr = v as? [Any] { desc = "Array(\(arr.count))" }
            else if let d = v as? [String: Any] { desc = "Dict(\(d.count)) keys=\(d.keys.sorted().prefix(12))" }
            else { desc = "\(type(of: v))" }
            let kl = key.lowercased()
            let flag = kl.contains("level") || kl.contains("brightness") || kl.contains("nits") || kl.contains("value") ? " <== LEVEL?" : ""
            print("  \(key) = \(desc)\(flag)")
        }
    }
    IOObjectRelease(o)
    o = IOIteratorNext(iterator)
}
print("\nWALKED \(count) services; target IDs found: \(foundTargets)")

print("\n=== GLOBAL SCAN: numeric level keys across all services ===")
var iterator2: io_iterator_t = 0
if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOService")!, &iterator2) == kIOReturnSuccess {
    defer { IOObjectRelease(iterator2) }
    o = IOIteratorNext(iterator2)
    while o != 0 {
        let name = entryName(o)
        let props = allProps(o)
        for (key, v) in props {
            let kl = key.lowercased()
            if (kl.contains("level") || kl.contains("brightness")) && (v is NSNumber) {
                print("  \(name) :: \(key) = \((v as! NSNumber).stringValue)")
            }
        }
        IOObjectRelease(o)
        o = IOIteratorNext(iterator2)
    }
}
