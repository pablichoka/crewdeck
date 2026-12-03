// swift-tools-version: 6.0
import PackageDescription

// Sin recursos de SwiftPM (`Bundle.module`): fuentes, SVG e icono se copian a Contents/Resources
// (build-app.sh) y se cargan desde `Bundle.main` o `CREWDECK_RESOURCES` (I-13).
let package = Package(
    name: "Crewdeck",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CrewdeckKit", targets: ["CrewdeckKit"]),
        .library(name: "CrewdeckUI", targets: ["CrewdeckUI"]),
        .executable(name: "Crewdeck", targets: ["Crewdeck"]),
        .executable(name: "CrewdeckSnapshots", targets: ["CrewdeckSnapshots"]),
        .executable(name: "CrewdeckSmoke", targets: ["CrewdeckSmoke"]),
    ],
    targets: [
        .target(name: "CrewdeckKit"),
        .target(name: "CrewdeckUI", dependencies: ["CrewdeckKit"]),
        .executableTarget(name: "Crewdeck", dependencies: ["CrewdeckUI", "CrewdeckKit"]),
        .executableTarget(name: "CrewdeckSnapshots", dependencies: ["CrewdeckUI", "CrewdeckKit"]),
        .executableTarget(name: "CrewdeckSmoke", dependencies: ["CrewdeckKit"]),
        .testTarget(name: "CrewdeckKitTests", dependencies: ["CrewdeckKit"]),
        .testTarget(name: "CrewdeckUITests", dependencies: ["CrewdeckUI", "CrewdeckKit"]),
    ]
)
