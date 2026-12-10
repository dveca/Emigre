// Role: The FolderSnap pane: switches for snapping Open and Save dialogs to
//	Finder folders, saved under "folderSnap" in config.json.

import EmigreShared
import SwiftUI

/// The FolderSnap settings. The master switch is in the pane header
/// (folderSnap.enabled); this pane holds the two ways to snap.
struct FolderSnapView: View {
	@EnvironmentObject private var config: ConfigDocument

	private let defaults = FolderSnapConfig()

	/// The two options and a note on the permissions FolderSnap needs.
	var body: some View {
		PaneScroll {
			DVSection("Ways to Snap", footer: "Changes apply about a second after you save, without restarting EmigreDaemon.") {
				DVToggle("Click open Finder windows to snap dialogs",
					isOn: config.boolBinding(["folderSnap", "clickFinderWindowToJump"]) { self.defaults.clickFinderWindowToJump },
					help: "While an Open or Save dialog is in front, clicking a Finder window sends the dialog to that window's folder. The click does not bring Finder forward. Written as folderSnap.clickFinderWindowToJump.",
					caption: "The click is used for the dialog, not Finder")
				DVDivider()
				DVToggle("Show floating folder HUD next to Open/Save dialogs",
					isOn: config.boolBinding(["folderSnap", "showFloatingHud"]) { self.defaults.showFloatingHud },
					help: "Shows a small list beside Open and Save dialogs with every open Finder window and Desktop, Downloads, Documents and Home. Click a row to go there. Written as folderSnap.showFloatingHud.",
					caption: "One-click folders beside the dialog")
			}
			DVSection("Permissions") {
				Hint("FolderSnap uses the Device Control and Data Access permission (Accessibility on older macOS) to find the dialog, and asks once for Automation of Finder to read its window folders. Apps listed in folderSnap.excludedBundleIds in config.json are left alone.")
			}
		}
	}
}
