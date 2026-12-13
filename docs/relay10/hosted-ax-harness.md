# R3 hosted AX harness findings

Probe evidence: `/tmp/relay10-r3-precondition-test2.log` and `/tmp/relay10-r3-focused-audits2.log`.

The minimal probe prints one `HOSTED_AX_PROBE` line and uses the same self-pid
`AXUIElementCreateApplication(getpid())` path as VoiceOver/XCUITest. On this
host it reported:

```text
policy=NSApplicationActivationPolicy(rawValue: 2) locked=false trusted=true axWindows=1 probeFound=true children=2 control=true result=ready
```

Root causes now represented by `HostedAXPrecondition`:

1. **Locked console session**: `CGSSessionScreenIsLocked=1` means WindowServer
   withholds the test process' AX windows. This is an environmental skip.
2. **Missing AX trust**: if `AXIsProcessTrusted()` is false the self-pid query
   cannot be trusted to represent the tree. This is an environmental skip.
3. **Application activation/registration timing**: the probe finishes launch,
   records the activation policy and requires the probe window to appear. The
   current test host has policy rawValue 2 (`prohibited`) yet AX materialises;
   therefore the policy is diagnostic evidence, not by itself a skip reason.
4. **Window never ordered into WindowServer**: the probe orders a borderless
   far-offscreen window and requires it in the AX window list. Its absence is
   unavailable, not an accessibility failure of Droppy.
5. **Tree materialisation lag**: HIServices can expose the window before its
   SwiftUI descendants. The bounded probe requires both descendants and a real
   control, then all surfaces use one shared `HostedAXPolling` loop rather than
   three copied timing loops.
6. **Vacuous success**: an AX window with zero descendants or zero controls is
   never accepted as ready.

The probe budget is exactly 800 x 25 ms = 20 s, is cached once per test process,
and returns `.ready` or `.unavailable(reason)`. The decision table has simulated
locked/good/bad-host unit tests in `HostedAXPreconditionTests`.
