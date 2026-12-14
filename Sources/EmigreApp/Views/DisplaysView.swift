// Role: The Displays pane. Its only switch is in the pane header
//	(displays.redetectAfterWake); this explains what it does.

import SwiftUI

struct DisplaysView: View {
	/// How recovery works and what it cannot do.
	var body: some View {
		PaneScroll {
			DVSection("After Wake", footer: "Changes apply about a second after you save, without restarting EmigreDaemon.") {
				Hint("If a display that was connected before sleep is missing after wake, EmigreDaemon asks macOS to detect displays every 5 seconds for up to 30 seconds. When it returns, the arrangement, resolution and refresh rate are restored.")
				DVDivider()
				Hint("This cannot reset a USB port or dock. A monitor that only returns after unplugging its cable may still need that.")
			}
		}
	}
}
