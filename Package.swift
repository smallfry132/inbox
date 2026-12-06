// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Inbox",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "Inbox", targets: ["Inbox"]),
        // The shared core, for the iPhone app (iOS/project.yml) to link.
        .library(name: "InboxCore", targets: ["InboxCore"]),
    ],
    dependencies: [
        // Updates for the Mac app outside the App Store: signed (EdDSA), from the appcast on the website.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        // Everything that isn't UI: IMAP, MIME, providers, codes, keychain.
        // The iPhone app will share it.
        .target(name: "InboxCore", path: "Sources/InboxCore"),
        .executableTarget(name: "Inbox", dependencies: ["InboxCore", .product(name: "Sparkle", package: "Sparkle")], path: "Sources/Inbox"),
        .testTarget(name: "InboxCoreTests", dependencies: ["InboxCore"], path: "Tests/InboxCoreTests"),
    ]
)
