import Foundation
import IOKit
import IOKit.hid

// READ-ONLY feasibility probe. No writes, no private frameworks, no key simulation.
// Public IOHID / IOKit APIs, declared by C symbol to sidestep Swift-overlay import quirks.

@_silgen_name("IOHIDDeviceGetValue")
func hidGetValue(_ device: IOHIDDevice, _ element: IOHIDElement, _ value: UnsafeMutablePointer<IOHIDValue?>) -> IOReturn
@_silgen_name("IOHIDDeviceGetValueWithOptions")
func hidGetValueOptions(_ device: IOHIDDevice, _ element: IOHIDElement, _ value: UnsafeMutablePointer<IOHIDValue?>, _ options: UInt32) -> IOReturn
@_silgen_name("IOHIDDeviceGetReport")
func hidGetReport(_ device: IOHIDDevice, _ reportType: UInt32, _ reportID: CFIndex, _ report: UnsafeMutablePointer<UInt8>, _ reportLength: UnsafeMutablePointer<CFIndex>) -> IOReturn

let kGetWithUpdate: UInt32 = 0x00020000 // kIOHIDDeviceGetValueWithUpdate

func krName(_ kr: IOReturn) -> String {
    switch kr {
    case kIOReturnSuccess: return "kIOReturnSuccess(0)"
    case kIOReturnNotPrivileged: return "kIOReturnNotPrivileged"
    case kIOReturnUnsupported: return "kIOReturnUnsupported"
    case kIOReturnBadArgument: return "kIOReturnBadArgument"
    case kIOReturnNoDevice: return "kIOReturnNoDevice"
    case kIOReturnExclusiveAccess: return "kIOReturnExclusiveAccess"
    default: return "kr=0x\(String(kr, radix: 16))"
    }
}

func typeName(_ t: IOHIDElementType) -> String {
    switch t {
    case kIOHIDElementTypeInput_Misc: return "Input_Misc"
    case kIOHIDElementTypeInput_Button: return "Input_Button"
    case kIOHIDElementTypeInput_Axis: return "Input_Axis"
    case kIOHIDElementTypeInput_ScanCodes: return "Input_ScanCodes"
    case kIOHIDElementTypeOutput: return "Output"
    case kIOHIDElementTypeFeature: return "Feature"
    case kIOHIDElementTypeCollection: return "Collection"
    default: return "type(\(t.rawValue))"
    }
}

func intProp(_ device: IOHIDDevice, _ key: String) -> Int? {
    guard let v = IOHIDDeviceGetProperty(device, key as CFString) else { return nil }
    if let n = v as? NSNumber { return n.intValue }
    return nil
}
func strProp(_ device: IOHIDDevice, _ key: String) -> String? {
    guard let v = IOHIDDeviceGetProperty(device, key as CFString) else { return nil }
    return v as? String
}

let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatching(manager, nil)
IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
guard let allDevices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
    print("NO DEVICES"); exit(1)
}
print("TOTAL HID DEVICES: \(allDevices.count)")

var candidates: [IOHIDDevice] = []
for d in allDevices {
    let name = strProp(d, "Product") ?? strProp(d, "Name") ?? ""
    let vendor = intProp(d, "VendorID") ?? -1
    let up = intProp(d, "PrimaryUsagePage") ?? -1
    let lower = name.lowercased()
    let nameHit = lower.contains("backlight") || lower.contains("kbd") || lower.contains("keyboard") || lower.contains("illum")
    if nameHit || vendor == 0x05AC || up == 0xFF00 || up == 0x0C || up == 0x01 {
        candidates.append(d)
    }
}
print("CANDIDATE DEVICES: \(candidates.count)")

for (di, device) in candidates.enumerated() {
    let product = strProp(device, "Product") ?? "(nil)"
    let name = strProp(device, "Name") ?? "(nil)"
    let vendor = intProp(device, "VendorID") ?? -1
    let productID = intProp(device, "ProductID") ?? -1
    let up = intProp(device, "PrimaryUsagePage") ?? -1
    let usage = intProp(device, "PrimaryUsage") ?? -1
    print("\n=== DEVICE \(di) ===")
    print("product=\(product) name=\(name) vendor=0x\(String(vendor, radix: 16)) productID=0x\(String(productID, radix: 16)) primaryUsagePage=0x\(String(up, radix: 16)) primaryUsage=0x\(String(usage, radix: 16))")

    guard let elements = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] else {
        print("  (no elements)"); continue
    }
    print("  elements: \(elements.count)")

    for (ei, el) in elements.enumerated() {
        let et = IOHIDElementGetType(el)
        if et == kIOHIDElementTypeCollection { continue }
        let eup = IOHIDElementGetUsagePage(el)
        let eusage = IOHIDElementGetUsage(el)
        let ename = (IOHIDElementGetName(el) as String?) ?? "(nil)"
        let rid = IOHIDElementGetReportID(el)
        let interesting = eup == 0xFF00 || eup == 0xFF70 || eup == 0x0C || eup == 0x01
            || ename.lowercased().contains("backlight") || ename.lowercased().contains("bright")
            || ename.lowercased().contains("illum")
        let isValue = et == kIOHIDElementTypeInput_Misc || et == kIOHIDElementTypeInput_Button
            || et == kIOHIDElementTypeInput_Axis || et == kIOHIDElementTypeInput_ScanCodes
            || et == kIOHIDElementTypeOutput || et == kIOHIDElementTypeFeature
        if !(interesting && isValue) { continue }

        var value: IOHIDValue? = nil
        let kr = hidGetValue(device, el, &value)
        var valStr = "-"
        if kr == kIOReturnSuccess, let v = value {
            valStr = "int=\(IOHIDValueGetIntegerValue(v))"
        }
        // For feature elements also force a fresh device read.
        var forcedStr = ""
        if et == kIOHIDElementTypeFeature {
            var value2: IOHIDValue? = nil
            let kr2 = hidGetValueOptions(device, el, &value2, kGetWithUpdate)
            forcedStr = " forced=\(krName(kr2))"
            if kr2 == kIOReturnSuccess, let v = value2 { forcedStr += " int=\(IOHIDValueGetIntegerValue(v))" }
        }
        print("  [\(ei)] type=\(typeName(et)) usagePage=0x\(String(eup, radix: 16)) usage=0x\(String(eusage, radix: 16)) rid=\(rid) name='\(ename)' get=\(krName(kr)) \(valStr)\(forcedStr)")
    }

    for rid in [1, 3] {
        var report = [UInt8](repeating: 0, count: 64)
        var len: CFIndex = report.count
        let kr = hidGetReport(device, 2, CFIndex(rid), &report, &len) // 2 = kIOHIDReportTypeFeature
        let hex = report.prefix(max(0, len)).map { String(format: "%02X", $0) }.joined(separator: " ")
        print("  getReport[feature id=\(rid)]: \(krName(kr)) len=\(len) data=[\(hex)]")
    }
}
