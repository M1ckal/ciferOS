// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ciferOS",
    platforms: [.macOS("26.0")],
    targets: [
        // The engine: machines, the wire between them, sealing, the vault. No interface code.
        .target(name: "CiferKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        // The app people see.
        .executableTarget(name: "ciferOS", dependencies: ["CiferKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        // Headless tool used by the build and by the tests.
        .executableTarget(name: "ciferctl", dependencies: ["CiferKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "CiferKitTests", dependencies: ["CiferKit"], resources: [.copy("Vectors")], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
