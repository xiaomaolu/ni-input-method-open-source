// swift-tools-version: 6.0

import Foundation
import PackageDescription

let vendorDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Vendor/librime")
    .path

let package = Package(
    name: "AIIME",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "AIIME", targets: ["AIIME"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/sparkle-project/Sparkle",
            exact: "2.9.6"
        ),
    ],
    targets: [
        .target(name: "AIIMEAI"),
        .target(name: "AIIMELocalModels", dependencies: ["AIIMEAI"]),
        .executableTarget(name: "NiLocalModelHost"),
        .executableTarget(name: "NiMenuBar", dependencies: ["AIIMEDiagnostics"], linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("Carbon")]),
        .executableTarget(name: "NiInputSourceDiagnostics", dependencies: ["AIIMEDiagnostics"]),
        .executableTarget(name: "NiLocalModelSmokeTest", dependencies: ["AIIMELocalModels", "AIIMEAI"]),
        .target(name: "AIIMEDiagnostics"),
        .target(
            name: "AIIMECore",
            cxxSettings: [
                .unsafeFlags(["-std=c++17"]),
                .unsafeFlags(["-I", "\(vendorDirectory)/include"]),
            ]
        ),
        .target(
            name: "AIIMEBridge",
            dependencies: ["AIIMECore"],
            cxxSettings: [
                .unsafeFlags(["-std=c++17"]),
            ]
        ),
        .target(
            name: "AIIMEInputControllerShim",
            cSettings: [
                // InputMethodKit owns controller instances. Keeping this
                // narrow compatibility layer under Objective-C MRC avoids
                // Swift ARC participating in that legacy lifecycle.
                .unsafeFlags(["-fno-objc-arc"]),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("InputMethodKit"),
                .linkedFramework("OSLog"),
            ]
        ),
        .executableTarget(
            name: "AIIME",
            dependencies: [
                "AIIMEAI",
                "AIIMELocalModels",
                "AIIMEDiagnostics",
                "AIIMEBridge",
                "AIIMEInputControllerShim",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("InputMethodKit"),
                .linkedFramework("OSLog"),
                .linkedFramework("Security"),
                .linkedFramework("SwiftUI"),
                .unsafeFlags([
                    "-Xlinker", "-weak_framework",
                    "-Xlinker", "Translation",
                ]),
                .unsafeFlags([
                    "-L", "\(vendorDirectory)/lib",
                    "-lrime",
                    "-L", "\(vendorDirectory)/lib/rime-plugins", "-lrime-octagram",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@loader_path/../Frameworks",
                ]),
            ]
        ),
        .executableTarget(
            name: "AIIMERimeSmokeTest",
            dependencies: ["AIIMEBridge"],
            linkerSettings: [
                .unsafeFlags([
                    "-L", "\(vendorDirectory)/lib",
                    "-lrime",
                    "-L", "\(vendorDirectory)/lib/rime-plugins", "-lrime-octagram",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@loader_path/../Frameworks",
                ]),
            ]
        ),
        .testTarget(
            name: "AIIMEDiagnosticsTests",
            dependencies: ["AIIMEDiagnostics"]
        ),
        .testTarget(
            name: "AIIMELocalModelsTests",
            dependencies: ["AIIMELocalModels", "AIIMEAI"]
        ),
        .testTarget(
            name: "AIIMEAITests",
            dependencies: ["AIIMEAI"]
        ),
    ]
)
