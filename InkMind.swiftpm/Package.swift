// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "InkMind",
    platforms: [.iOS("17.0")],
    products: [
        .iOSApplication(
            name: "InkMind",
            targets: ["AppModule"],
            bundleIdentifier: "app.inkmind.reader",
            displayVersion: "0.5.17", bundleVersion: "24",
            appIcon: .placeholder(icon: .pencil),
            accentColor: .presetColor(.green),
            supportedDeviceFamilies: [.pad],
            supportedInterfaceOrientations: [
                .portrait, .landscapeLeft, .landscapeRight,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ]
        )
    ],
    targets: [.executableTarget(name: "AppModule", path: "Sources", resources: [.process("Resources")])]
)
