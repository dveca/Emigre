// swift-tools-version:5.9
import Foundation
import PackageDescription

// The linker needs absolute paths, wherever the build is started from.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

// Apple frameworks only; no package dependencies.
let package = Package(
	name: "DVDaemon",
	platforms: [.macOS(.v14)],
	targets: [
		.target(name: "DVDaemonShared"),
		// The headless LaunchAgent, installed as /usr/local/bin/dvdaemon.
		.executableTarget(
			name: "dvdaemon",
			dependencies: ["DVDaemonShared"],
			linkerSettings: [
				.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
					"-Xlinker", root + "/Bundles/dvdaemon/Info.plist"])
			]),
		// The Finder Sync extension. install.sh assembles and signs the bundle.
		.executableTarget(
			name: "DVDaemonFinderSync",
			dependencies: ["DVDaemonShared"],
			swiftSettings: [.unsafeFlags(["-application-extension"])],
			linkerSettings: [
				.linkedFramework("FinderSync"),
				.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
					"-Xlinker", "-application_extension"])
			]),
		// DVDaemon.app. Not named "DVDaemon": on a case-insensitive volume that
		// binary would collide with "dvdaemon" in the build folder. install.sh
		// copies it to Contents/MacOS/DVDaemon.
		.executableTarget(
			name: "DVDaemonApp",
			dependencies: ["DVDaemonShared"],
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
			name: "DVDaemonSharedTests",
			dependencies: ["DVDaemonShared"])
	])
