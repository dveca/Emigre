// Role: The Zoom pane: scroll zoom settings.

import AppKit
import EmigreShared
import SwiftUI

struct ZoomView: View {
	@EnvironmentObject private var config: ConfigDocument
	// View state in an ObservableObject: @State is a macro that the Command Line
	// Tools cannot expand.
	@StateObject private var state = ZoomViewState()
	@Environment(\.theme) private var theme

	private let defaults = ZoomConfig()

	/// The zoom settings: speed, direction and the excluded apps.
	var body: some View {
		PaneScroll {
			DVSection("Sensitivity") {
				DVDoubleStepper("Points per step",
					value: config.doubleBinding(["zoom", "pointsPerStep"], defaults.pointsPerStep,
						in: ZoomConfig.pointsPerStepRange),
					in: ZoomConfig.pointsPerStepRange, step: 1, unit: "pt",
					help: "How far a trackpad or smooth-scrolling mouse must scroll for one zoom step. Lower is more sensitive. 1 to 500; default 12.",
					caption: "Trackpad distance per zoom step")
				DVIntStepper("Steps per notch",
					value: config.intBinding(["zoom", "stepsPerNotch"], defaults.stepsPerNotch,
						in: ZoomConfig.stepsPerNotchRange),
					in: ZoomConfig.stepsPerNotchRange,
					help: "How many zoom steps one click of a notched mouse wheel makes. 1 to 5; default 1.",
					caption: "Zoom steps per wheel click")
				DVIntStepper("Debounce",
					value: config.intBinding(["zoom", "debounceMs"], defaults.debounceMs, in: ZoomConfig.debounceMsRange),
					in: ZoomConfig.debounceMsRange, step: 10, unit: "ms",
					help: "The shortest time between two zoom steps. Extra scrolling inside this time is dropped, not queued. 10 to 1000 ms; default 50.",
					caption: "Minimum time between steps")
				DVIntStepper("Idle reset",
					value: config.intBinding(["zoom", "idleResetMs"], defaults.idleResetMs, in: ZoomConfig.idleResetMsRange),
					in: ZoomConfig.idleResetMsRange, step: 50, unit: "ms",
					help: "After this long without scrolling, partial trackpad movement is forgotten, so a later small scroll does not zoom. 50 to 5000 ms; default 200.",
					caption: "Forget partial scrolling after a pause")
			}
			DVSection("Direction") {
				DVPicker("Direction mode",
					selection: config.stringBinding(["zoom", "directionMode"], defaults.directionMode),
					options: [
						DVPickerOption(value: "physical", title: "Physical"),
						DVPickerOption(value: "system", title: "System")
					],
					segmented: true,
					help: "Physical: wheel forward or two fingers up always zooms in, whatever Natural Scrolling is set to. System: follows the scroll direction macOS reports, including Natural Scrolling.",
					caption: "Physical ignores Natural Scrolling")
				DVToggle("Invert direction", isOn: config.boolBinding(["zoom", "invertDirection"]) { false },
					help: "Swaps zoom in and zoom out, on top of the direction mode.",
					caption: "Swap zoom in and zoom out")
			}
			DVSection("Excluded Apps", footer: "Matched by bundle identifier against the front app.") {
				let ids = config.excludedBundleIDs
				if ids.isEmpty {
					Hint("No app is excluded: Control + scroll zooms everywhere.")
				}
				ForEach(Array(ids.enumerated()), id: \.offset) { index, id in
					ExcludedAppRow(bundleID: id) {
						var list = ids
						list.remove(at: index)
						config.setExcludedBundleIDs(list)
					}
				}
				HStack(spacing: 12) {
					DVButton("Add App...", systemImage: "plus",
						help: "Choose an app (starting in /Applications). Control + scroll then reaches that app unchanged, for apps with their own Control + scroll bindings.",
						caption: "Exclude an app from zooming") {
						addApp(to: ids)
					}
					DVButton("Restore Default", systemImage: "arrow.uturn.backward",
						help: "Replaces the list with the default (REAPER only).",
						caption: "REAPER only") {
						config.setExcludedBundleIDs(ZoomConfig.defaultExcludedBundleIDs)
					}
				}
				if let error = state.pickerError {
					Text(error).font(.caption).foregroundStyle(theme.danger)
				}
			}
		}
	}

	/// Asks for an app and adds its bundle ID to the exclusion list.
	/// - Parameter ids: The current list.
	private func addApp(to ids: [String]) {
		state.pickerError = nil
		guard let url = AppLookup.choose(message: "Choose an app that should receive Control + scroll unchanged.") else {
			return
		}
		guard let id = AppLookup.bundleID(url) else {
			state.pickerError = "\(url.lastPathComponent) has no bundle identifier."
			return
		}
		guard !ids.contains(id) else {
			state.pickerError = "\(AppLookup.name(url)) is already excluded."
			return
		}
		config.setExcludedBundleIDs(ids + [id])
	}
}

@MainActor
private final class ZoomViewState: ObservableObject {
	@Published var pickerError: String?
}

private struct ExcludedAppRow: View {
	let bundleID: String
	let remove: () -> Void
	@Environment(\.theme) private var theme

	/// One excluded app with its icon and a remove button.
	var body: some View {
		let url = AppLookup.url(bundleID: bundleID)
		HStack(spacing: 10) {
			Image(nsImage: AppLookup.icon(url))
				.resizable()
				.frame(width: 28, height: 28)
			VStack(alignment: .leading, spacing: 1) {
				Text(url.map(AppLookup.name) ?? bundleID).foregroundStyle(theme.primaryText)
				Hint(url == nil ? "\(bundleID) - not installed" : bundleID)
			}
			Spacer(minLength: 8)
			DVButton("Remove", systemImage: "minus.circle", iconOnly: true, placement: .trailing,
				help: "Removes this app from the list, so Control + scroll zooms in it again.",
				caption: "Remove", action: remove)
		}
	}
}
