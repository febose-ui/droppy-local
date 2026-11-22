# Pass 3 — keyboard-brightness HUD: feasibility probe (2026-11-22)

Lane: `feat-kbd`, branch `pass3/feat-kbd-backlight` (off main `656ecc2`).
Owner brief: prove a **genuinely public** read of the keyboard backlight level
exists before building the HUD; if none exists, keep the honest stub and carry
only findings. This document is that feasibility decision.

## Verdict

**NOT FEASIBLE via any public API. No code change. The honest stub stays.**

The hardware and a vendor HID device for the keyboard backlight exist and are
enumerable with public APIs, but **every public read of a level/feature is
refused by the device/driver with `kIOReturnUnsupported`**, and the public
IORegistry exposes only the *display* backlight level — never a keyboard
backlight level. There is no public CoreBrightness surface (it is a private
framework, absent from the SDK). A "switch" in Droppy would therefore drive
nothing, which is exactly what the stub exists to avoid.

Confidence: high. Two independent public API families (IOHID and IOKit) were
probed on the actual machine, plus an SDK/framework survey. All three agree.

## Scope and safety of the probes

All probes were **read-only**: `IOHIDManagerCopyDevices`,
`IOHIDDeviceCopyMatchingElements`, `IOHIDDeviceGetValue`,
`IOHIDDeviceGetValueWithOptions`, `IOHIDDeviceGetReport`,
`IOServiceGetMatchingServices`, `IORegistryEntryCreateCFProperties`, plus the
`ioreg` command-line reader. No writes, no `IOHIDDeviceSetReport` /
`SetValue`, no private frameworks (no `DisplayServices`, no
`KeyboardBrightnessClient`, no CoreBrightness linkage), no entitlements, no
simulated key presses and no app was quit. Probe sources are kept for
reproducibility in [probes/](probes/); full verbatim output is in
[transcripts/](transcripts/).

Machine: Apple Silicon M4, macOS 26 (build observed during probes).
Preconditions before each compile: `df -h /` = 148 GiB available;
`memory_pressure` system-wide free = 63%; shared heavy lock acquired.

## Probe A — IOHID (public HID API)

Source: [probes/probe_kbd_hid.swift](probes/probe_kbd_hid.swift).
Verbatim: [transcripts/01-iohid-probe.txt](transcripts/01-iohid-probe.txt)
(1867 lines; the bulk is a 1771-element keyboard, included unabridged).

Method: `IOHIDManagerCreate` with no matching dictionary, `IOHIDManagerOpen`,
`IOHIDManagerCopyDevices` → 17 devices, 15 candidates by name (backlight/kbd/
keyboard/illum), Apple vendor `0x05AC`, or usage page `0xFF00`/`0x0C`/`0x01`.
For each candidate: `IOHIDDeviceCopyMatchingElements(device, nil, …)` and
`IOHIDDeviceGetValue` on every Input/Output/Feature element whose usage page or
name looked backlight-related. Feature elements were also re-read with
`IOHIDDeviceGetValueWithOptions(..., kIOHIDDeviceGetValueWithUpdate)` to force a
fresh device report instead of a cached value. Feature report IDs 1 and 3 (read
from the device's report descriptor) were requested with
`IOHIDDeviceGetReport(kIOHIDReportTypeFeature, …)`.

Decisive device — an actual **"Keyboard Backlight"** HID device, Apple vendor
`0x05AC`, product `0x0000`, primary usage page `0xFF00`, usage `0x0F`. Its
report descriptor (decoded from the IORegistry `ReportDescriptor` blob) declares
Feature reports on *vendor* usage page `0xFF70`, usages `0x01`–`0x04`, report
IDs 1 and 3. Verbatim result:

```
=== DEVICE 4 ===
product=Keyboard Backlight name=(nil) vendor=0x5ac productID=0x0 primaryUsagePage=0xff00 primaryUsage=0xf
  elements: 11
  [1] type=Feature usagePage=0xff70 usage=0x1 rid=1 name='' get=kIOReturnUnsupported - forced=kIOReturnUnsupported
  [2] type=Feature usagePage=0xff70 usage=0x2 rid=1 name='' get=kIOReturnUnsupported - forced=kIOReturnUnsupported
  [3] type=Feature usagePage=0xff70 usage=0x3 rid=3 name='' get=kIOReturnUnsupported - forced=kIOReturnUnsupported
  [4] type=Feature usagePage=0xff70 usage=0x4 rid=3 name='' get=kIOReturnUnsupported - forced=kIOReturnUnsupported
  getReport[feature id=1]: kIOReturnUnsupported len=64 data=[00 00 00 00 ...]
  getReport[feature id=3]: kIOReturnUnsupported len=64 data=[00 00 00 00 ...]
```

No level comes back. The device is vendor-defined (`0xFF70`), and the
`kIOReturnUnsupported` result is the driver declining the public Feature read —
precisely the "vendor elements may refuse" case the brief anticipated. Other
keyboard/trackpad HID elements that *did* return `kIOReturnSuccess` were
ordinary key/scancode inputs (values 0), not brightness.

API-surface note: `IOHIDDeviceCopyValue` (singular) is **not** a public symbol
(the macOS SDK exposes `IOHIDDeviceGetValue`, `IOHIDDeviceGetValueWithOptions`,
`IOHIDDeviceCopyValueMultiple`, `IOHIDDeviceGetReport`). The first probe draft
failed to link on `IOHIDDeviceCopyValue`; the final probe uses only real public
symbols, confirmed against
`IOKit.framework/.../hid/IOHIDDevice.h` in the Xcode SDK.

## Probe B — IOKit service walk (public IOKit)

Source: [probes/probe_kbd_iokit.swift](probes/probe_kbd_iokit.swift).
Verbatim: [transcripts/02-iokit-service-walk.txt](transcripts/02-iokit-service-walk.txt)
(810 lines; 1431 IOService objects walked).

Method: `IOServiceGetMatchingServices(kIOMainPortDefault,
IOServiceMatching("IOService"), …)`, dump every property with
`IORegistryEntryCreateCFProperties`, and resolve the four lead-supplied registry
IDs `4295469006/9/10/12` via `IORegistryEntryGetRegistryEntryID`.

Resolving the "IOAssociatedServices IDs" from the lead: they are **Bluetooth /
dock serial drivers, not backlight**. Verbatim:

```
=== SERVICE id=4295469006 name=IOUserBluetoothSerialDriver class=IOUserService  <== TARGET ID ===
  CFBundleIdentifier = String "com.apple.IOUserBluetoothSerialDriver"
=== SERVICE id=4295469010 name=IOUserPseudoSerial class=IOUserSerial  <== TARGET ID ===
  IOTTYBaseName = String "Bluetooth-Incoming-Port"
...
WALKED 1431 services; target IDs found: 2
```

(9009 and 9012 were not live in this boot; the two that were live are the above
serial drivers. The `IOAssociatedServices` arrays in the registry likewise point
at `IOUserPseudoSerial` / `IOUserDockChannelSerial`.)

The keyboard-backlight PWM device exposes **no current level**. Verbatim:

```
=== SERVICE id=4294967979 name=kbd-backlight class=? ===
  amplitude = NSNumber 4294967296
  enabled = NSNumber 1
  high-period = NSNumber 148
  low-period = NSNumber 812
  pwm-frequency = NSNumber 24000000
  nits-to-pwm-percentage-part1 = Data(256) 9F3A00003F750000...  <-- calibration table, not a level
  nits-to-pwm-percentage-part2 = Data(256) 99990500EB110600...  <-- calibration table, not a level
```

`enabled`, duty periods and the two `nits-to-pwm-percentage-*` lookup tables are
static configuration/calibration; none is the current brightness.

`AppleSPUHIDDevice` / `AppleSPUHIDDriver` and `IOHIDEventService` entries were
also dumped. They are the accelerometer/gyro/ambient-light/thermal sensors
(Bosch BMI286, TI TMP114, MagAlpha ma981, AMS D6286) and present no keyboard
backlight level key.

The only live "level"/"brightness" numerics found in the whole registry belong
to the **display** backlight, not the keyboard:

```
=== SERVICE id=4294968423 name=AppleARMBacklight class=AppleARMBacklight ===
  CurrentNits = NSNumber 0
  IODisplayParameters = Dict(4) keys=["BrightnessMicroAmps", "BrightnessMilliNits", "brightness", "rawBrightness"]
  backlight-control = NSNumber 1
...
IOMobileFramebufferShim :: IOMFBBrightnessLevel = 65536
IOMobileFramebufferShim :: AmbientBrightness = 65536
```

These describe the screen panel (and were at 0 / idle in this session). Reading
them would report *screen* brightness — conflating it with keyboard backlight
would be exactly the fabrication this lane must not ship.

## Probe C — targeted `ioreg` and framework survey

Verbatim: [transcripts/03-targeted-ioreg-and-frameworks.txt](transcripts/03-targeted-ioreg-and-frameworks.txt).

- `ioreg -r -c AppleH16CamInKeyboardBacklightDriver -l` → **no output**; that
  class is not registered in this boot (the camera interface registers as
  `AppleH16CamIn`). The lead's "capability flag, no level" observation is
  consistent with this: `KeyboardBacklight = Yes` appears only as a capability
  bit in the root `IOResourceMatched` list, not as a readable level.
- `CoreBrightness.framework`, `BrightnessControl.framework` and
  `DFRBrightness.framework` all live in `/System/Library/PrivateFrameworks`
  and have **no public SDK headers**. There is no public CoreBrightness API;
  using any of them would be a private-API dependency and disqualifying.
- No public framework in the Xcode SDK has "Brightness" in its name.

## Decision and shipped change

No public read works, so — per the brief — **the code is unchanged**:
[Services/Live/KeyboardBrightness.swift](../../../../Sources/DroppyApp/Services/Live/KeyboardBrightness.swift)
remains the honest stub (`supported = false`, `level() -> nil`), and the Settings
row in `SettingsLiveActivitiesPane.swift` keeps its "Coming later — macOS does
not expose keyboard backlight brightness publicly" note with no switch. The
existing assertion in `Tests/DroppyAppTests/LiveActivitiesTests.swift`
(`testKeyboardBrightnessReportsUnsupportedInsteadOfDeadSwitch`) remains the
correct, truthful test. This PR adds only this document, the probe sources and
the verbatim transcripts.

## Honesty limits

- A read-only probe cannot observe whether a *privileged* or private API could
  read the level; it can only show that no public one does. The brief forbids
  private APIs, so that path is out of scope regardless.
- `kIOReturnUnsupported` on the vendor Feature reports may be specific to this
  M4/macOS 26 configuration or to WindowServer's exclusive use of the device;
  either way it is not a public read Droppy can rely on.
- The display-backlight properties (`CurrentNits`, `IOMFBBrightnessLevel`, …)
  are real and public-registry-visible but are a different subsystem. They are
  deliberately **not** used as a keyboard-backlight proxy.
- No physical brightness keys were pressed and no live value change was
  induced; the probes only establish that the public read path is refused, not
  how the vendor protocol would decode a level if it were permitted.

## Reproduce

```sh
cd <this worktree>
swiftc -O docs/quality/pass3/probes/probe_kbd_hid.swift   -o /tmp/probe_kbd_hid
swiftc -O docs/quality/pass3/probes/probe_kbd_iokit.swift -o /tmp/probe_kbd_iokit
/tmp/probe_kbd_hid    # public IOHID enumeration + value/feature reads
/tmp/probe_kbd_iokit  # public IOKit service walk + property dump
```

(Respect the shared heavy-command lock when compiling. Both binaries are
read-only and safe to run repeatedly.)
