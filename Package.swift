// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DroppyApp",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DroppyApp",
            path: "Sources/DroppyApp",
            exclude: ["Resources/Info.plist"],
            resources: [.copy("Resources/DropletIcons"), .copy("Resources/Fonts"), .process("Resources/Localizable.xcstrings")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
                .linkedFramework("PDFKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("Speech"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("Security"),
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Sources/DroppyApp/Resources/Info.plist"
                ])
            ]
        ),
        .testTarget(name: "DroppyAppTests", dependencies: ["DroppyApp"], path: "Tests/DroppyAppTests",
                    exclude: ["localization-allowlist.txt", "SettingsLiteralAllowlist.txt"])
    ]
)
