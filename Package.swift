// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Keep the standard app dependency-free. Optional local builds use
// FluidAudio (Core ML) and/or MeetingMeAEC3 (WebRTC AEC3 static library).
let src = "Vendor/FluidAudio/Sources"
let local = FileManager.default.fileExists(atPath: src + "/FluidAudio/ModelNames.swift")
let aec3Path = "Vendor/AEC3/MeetingMeAEC3.xcframework"
let hasAEC3 = FileManager.default.fileExists(atPath: aec3Path + "/Info.plist")
var appDeps: [Target.Dependency] = ["MeetingMeRAG"]
if local { appDeps.append("FluidAudio") }
if hasAEC3 { appDeps.append("MeetingMeAEC3") }
var targets: [Target] = [
    .target(
        name: "MeetingMeRAG", dependencies: [],
        swiftSettings: [.swiftLanguageMode(.v5)]),
    .executableTarget(
        name: "MeetingMe", dependencies: appDeps,
        // No code reads this flag. When it changes, an incremental build compiles `canImport(MeetingMeAEC3)` again.
        swiftSettings: [.swiftLanguageMode(.v5)] + (hasAEC3 ? [.define("MEETINGME_AEC3")] : [])),
    .testTarget(name: "MeetingMeTests", dependencies: ["MeetingMe"], swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "MeetingMeRAGTests", dependencies: ["MeetingMeRAG"], swiftSettings: [.swiftLanguageMode(.v5)]),
]
if hasAEC3 {
    targets.append(.binaryTarget(name: "MeetingMeAEC3", path: aec3Path))
}
if local {
    targets += [
        .target(name: "FastClusterWrapper", path: src + "/FastClusterWrapper", publicHeadersPath: "include"),
        .target(name: "MachTaskSelfWrapper", path: src + "/MachTaskSelfWrapper", publicHeadersPath: "include"),
        .target(
            name: "FluidAudio", dependencies: ["FastClusterWrapper", "MachTaskSelfWrapper"],
            path: src + "/FluidAudio", exclude: ["ASR/Parakeet/Unified/benchmark.md"],
            swiftSettings: [.unsafeFlags(["-suppress-warnings"])]
        ),
    ]
}
let package = Package(name: "MeetingMe", platforms: [.macOS(.v15)], targets: targets, cxxLanguageStandard: .cxx17)
