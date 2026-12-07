// swift-tools-version:5.9
import Foundation
import PackageDescription

// The linker needs absolute paths, wherever the build is started from.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

// Apple frameworks only; no package dependencies.
let package = Package(
	name: "Emigre",
	platforms: [.macOS(.v14)],
	targets: [
		.target(name: "EmigreShared"),
		// The headless LaunchAgent, installed as /usr/local/bin/EmigreDaemon.
		.executableTarget(
			name: "EmigreDaemon",
			dependencies: ["EmigreShared"],
			linkerSettings: [
				.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
					"-Xlinker", root + "/Bundles/EmigreDaemon/Info.plist"])
			]),
		// The Finder Sync extension. install.sh assembles and signs the bundle.
		.executableTarget(
			name: "EmigreFinderExtension",
			dependencies: ["EmigreShared"],
			swiftSettings: [.unsafeFlags(["-application-extension"])],
			linkerSettings: [
				.linkedFramework("FinderSync"),
				.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
					"-Xlinker", "-application_extension"])
			]),
		// Emigre.app. Not named "Emigre": on a case-insensitive volume that
		// product name would be confusing next to the daemon. install.sh
		// copies it to Contents/MacOS/Emigre.
		.executableTarget(
			name: "EmigreApp",
			dependencies: ["EmigreShared"],
			linkerSettings: [
				.linkedFramework("SwiftUI"),
				.linkedFramework("AppKit"),
				.linkedFramework("FinderSync"),
				.linkedFramework("Carbon")
			]),
		// Draws the app icon at build time (PNGs for iconutil).
		.executableTarget(
			name: "MakeIcon",
			linkerSettings: [.linkedFramework("AppKit")]),
		// Swift Testing needs Xcode; the Command Line Tools lack its macro plugin:
		//	DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
		.testTarget(
			name: "EmigreSharedTests",
			dependencies: ["EmigreShared"])
	])
