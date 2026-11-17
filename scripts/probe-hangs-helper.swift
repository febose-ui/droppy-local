#!/usr/bin/env swift
// Shared engine for the hang probes. SAFETY: clipboard/drop probes touch only a
// caller-supplied NAMED pasteboard (never .general, so the owner's clipboard is
// untouched). Media probes post distributed notifications only (they never
// launch, quit or control Music/Spotify). Display changes are a DRY RUN unless
// --confirm is passed. Nothing here builds, launches or relaunches the app.
//
// Run through the probe-hangs-*.sh wrappers, e.g.:
//   swift probe-hangs-helper.swift clipboard DroppyReview-...-clipboard 200 4096
//   swift probe-hangs-helper.swift drop DroppyReview-...-drag 12 2097152
//   swift probe-hangs-helper.swift media 40 50
//   swift probe-hangs-helper.swift display 8 100 [--confirm]

import AppKit
import CoreGraphics
import Foundation

func usage() -> Never {
    fputs("""
    usage: probe-hangs-helper.swift <command> [args]
      clipboard <boardName> [count] [bytes]   burst of strings to a NAMED board
      drop      <boardName> [count] [bytes]   burst of file URLs to a NAMED board
      media     [count] [intervalMs]          post player-change notifications
      display   [count] [intervalMs] [--confirm]  cycle main display mode
    """, stderr)
    exit(2)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { usage() }
func intArg(_ index: Int, _ fallback: Int) -> Int {
    guard args.count > index, let value = Int(args[index]) else { return fallback }
    return value
}

// MARK: - Clipboard bursts (named pasteboard only)

func clipboardBurst(_ boardName: String, _ count: Int, _ bytes: Int) {
    let board = NSPasteboard(name: NSPasteboard.Name(boardName))
    let payload = String(repeating: "x", count: max(1, bytes))
    for index in 0..<max(1, count) {
        board.clearContents()
        board.setString(payload, forType: .string)
        if index % 10 == 0 { usleep(20_000) }
    }
    print("clipboard: \(count) payloads of \(bytes) B -> named board '\(boardName)'")
}

// MARK: - Large / many-file drops (named pasteboard only)

func dropBurst(_ boardName: String, _ count: Int, _ bytesEach: Int) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("DroppyHangDrop-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var urls: [NSURL] = []
    for index in 0..<max(1, count) {
        let file = directory.appendingPathComponent("drop-\(index).bin")
        let data = Data(repeating: UInt8((index * 37) % 251), count: max(1, bytesEach))
        try? data.write(to: file)
        urls.append(file as NSURL)
    }
    let board = NSPasteboard(name: NSPasteboard.Name(boardName))
    board.clearContents()
    board.writeObjects(urls)
    print("drop: \(count) files of \(bytesEach) B -> named board '\(boardName)'")
    print("drop-dir: \(directory.path)")
}

// MARK: - Media changes (distributed notifications only, no app control)

func mediaBurst(_ count: Int, _ intervalMs: Int) {
    let names = ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"]
    for _ in 0..<max(1, count) {
        for name in names {
            DistributedNotificationCenter.default().post(name: Notification.Name(name), object: nil)
        }
        if intervalMs > 0 { usleep(UInt32(intervalMs) * 1000) }
    }
    print("media: posted \(max(1, count) * names.count) player-change notifications")
}

// MARK: - Display changes (dry-run default; --confirm performs a real, restored toggle)

func applyMode(_ mode: CGDisplayMode, display: CGDirectDisplayID) {
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == CGError.success, let config else { return }
    CGConfigureDisplayWithDisplayMode(config, display, mode, nil)
    CGCompleteDisplayConfiguration(config, .forSession)
}

func displayBurst(_ count: Int, _ intervalMs: Int, _ confirm: Bool) {
    let display = CGMainDisplayID()
    guard let original = CGDisplayCopyDisplayMode(display) else {
        print("display: could not read the current display mode")
        return
    }
    let modes = (CGDisplayCopyAllDisplayModes(display, nil) as? [CGDisplayMode]) ?? []
    let alternate = modes.first {
        $0.width == original.width && $0.height == original.height &&
        $0.refreshRate != original.refreshRate
    } ?? modes.first { $0.width != original.width || $0.height != original.height }

    guard confirm else {
        print("display: DRY RUN — would cycle \(max(1, count)) times between \(original.width)x\(original.height)@\(original.refreshRate) and \(alternate.map { "\($0.width)x\($0.height)@\($0.refreshRate)" } ?? "n/a")")
        print("display: pass --confirm to perform the (auto-restored) toggle")
        return
    }
    guard let alternate else {
        print("display: no alternate mode available; nothing to toggle")
        return
    }
    defer { applyMode(original, display: display) } // always restore, even on early return
    for index in 0..<max(1, count) {
        applyMode(index % 2 == 0 ? alternate : original, display: display)
        if intervalMs > 0 { usleep(UInt32(intervalMs) * 1000) }
    }
    print("display: cycled \(count) times; original mode restored")
}

switch command {
case "clipboard":
    guard args.count > 1 else { usage() }
    clipboardBurst(args[1], intArg(2, 200), intArg(3, 4096))
case "drop":
    guard args.count > 1 else { usage() }
    dropBurst(args[1], intArg(2, 12), intArg(3, 2 * 1024 * 1024))
case "media":
    mediaBurst(intArg(1, 40), intArg(2, 50))
case "display":
    displayBurst(intArg(1, 8), intArg(2, 100), args.contains("--confirm"))
default:
    usage()
}
