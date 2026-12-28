import AppKit
import SwiftUI

@Observable
final class SystemState {

	// create singleton instance

	static let shared = SystemState()

	// state properties

	private(set) var isMenuBarHidden = NSScreen.builtIn.isMenuBarHidden
	private(set) var menuBarAutoHide = UserDefaults.standard.menuBarAutoHide

	/// Whether the tape has made way for the menu bar.
	private(set) var isTapeCovered = SystemState.menuBarIsOnScreen()
	/// Whether the menu bar is up but the tape is staying in front of it.
	private(set) var isMenuBarBehind = false
	private var menuBarWatch: Task<Void, Never>?

	private static func menuBarIsOnScreen() -> Bool {
		let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
		let screen = CGDisplayBounds(CGMainDisplayID())
		return windows.contains { window in
			guard window[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.mainMenuWindow)),
				  window[kCGWindowOwnerName as String] as? String == "Window Server",
				  window[kCGWindowAlpha as String] as? Double ?? 1 > 0,
				  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
				  let frame = CGRect(dictionaryRepresentation: bounds)
			else { return false }
			return frame.intersection(screen).height > 1
		}
	}

	// hold observers for deinit

	private var notifications: [NSObjectProtocol] = []
	private var userDefaults: [NSKeyValueObservation] = []

	// disallow direct instantiation

	private init() {

		// track menu bar visibility

		addNotificationObserver(to: &notifications, for: NSWindow.didMoveNotification) { _ in
			self.isMenuBarHidden = NSScreen.builtIn.isMenuBarHidden
		}

		// macOS does not announce when the menu bar slides in or out, so look for it: straight away
		// while the mouse is at the top of the screen, which is what calls it up, and otherwise now and then

		menuBarWatch = Task.detached(priority: .utility) { [weak self] in
			var showing = Self.menuBarIsOnScreen()
			var cover = MenuBarCover(isCovered: showing)
			var sinceLook = 0
			while !Task.isCancelled {
				try? await Task.sleep(for: .milliseconds(200))
				sinceLook += 1
				let mouse = CGEvent(source: nil)?.location ?? .zero // measured from the top of the main screen
				if mouse.y < 40 || showing || sinceLook >= 5 {
					sinceLook = 0
					showing = Self.menuBarIsOnScreen()
				}
				let autoHides = UserDefaults.standard.menuBarAutoHide.autohideOnDesktop
				cover.update(showing: showing, autoHides: autoHides, mouseY: mouse.y, elapsed: 0.2)
				let covered = cover.isCovered
				let behind = showing && !covered
				await MainActor.run { [weak self] in
					guard let self else { return }
					if self.isTapeCovered != covered { self.isTapeCovered = covered }
					if self.isMenuBarBehind != behind { self.isMenuBarBehind = behind }
				}
			}
		}

		// track menu bar settings

		addUserDefaultsObserver(to: &userDefaults, for: \.AppleMenuBarVisibleInFullscreen) { _,_ in
			self.menuBarAutoHide = UserDefaults.standard.menuBarAutoHide
		}
		addUserDefaultsObserver(to: &userDefaults, for: \._HIHideMenuBar) { _,_ in
			self.menuBarAutoHide = UserDefaults.standard.menuBarAutoHide
		}
	}

	deinit {
		menuBarWatch?.cancel()

		// disable observers

		for observer in notifications {
			NotificationCenter.default.removeObserver(observer)
		}
		for observer in userDefaults {
			observer.invalidate()
		}

		// clear observers

		notifications.removeAll()
		userDefaults.removeAll()
	}
}
