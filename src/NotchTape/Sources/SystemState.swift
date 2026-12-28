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
			var covered = showing
			var lastLook = ContinuousClock.now
			while !Task.isCancelled {
				let mouse = CGEvent(source: nil)?.location ?? .zero // measured from the top of the main screen
				let isNear = mouse.y < 80
				if isNear || showing || lastLook.duration(to: .now) > .seconds(1) {
					lastLook = .now
					showing = Self.menuBarIsOnScreen()
				}
				// The top edge is what calls the menu bar up, so leave then, not once it has already slid in
				let isCalled = mouse.y <= 1 && UserDefaults.standard.menuBarAutoHide.autohideOnDesktop
				if covered != (showing || isCalled) {
					covered.toggle()
					let now = covered
					await MainActor.run { [weak self] in self?.isTapeCovered = now }
				}
				try? await Task.sleep(for: .milliseconds(isNear ? 40 : 200))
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
