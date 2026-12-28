import SwiftUI

final class AppWindow: NSWindow {

	// create singleton instance

	static let shared = AppWindow()

	// Allow borderless window to become key (receive keyboard input)
	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { true }

	// hold observers for deinit

	private var notifications: [NSObjectProtocol] = []

	// disallow direct instantiation

	private init() {

		// create window

		super.init(
			contentRect: NSScreen.builtIn.frame,
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)

		// add swiftui view

		contentView = FirstClickHostingView(rootView: AppView())

		// configure window

		// Above the menu bar: since macOS 27 an invisible menu bar window stays over the strip even while the
		// menu bar is hidden, and takes every click. The tape turns transparent when the menu bar is wanted,
		// and clicks pass through the transparent parts of this window.

		level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
		collectionBehavior = [
			.canJoinAllSpaces,
			.stationary,
			.fullScreenNone,
			.ignoresCycle
		]
		backgroundColor = .clear
		isOpaque = false
		hasShadow = false
//		ignoresMouseEvents = true
		isMovable = false
//		isMovableByWindowBackground = true

		// track window frame changes

		addNotificationObserver(to: &notifications, for: NSWindow.didMoveNotification) { _ in self.resetWindowFrame() }
		addNotificationObserver(to: &notifications, for: NSWindow.didResizeNotification) { _ in self.resetWindowFrame() }
	}

	deinit {

		// disable observers

		for observer in notifications {
			NotificationCenter.default.removeObserver(observer)
		}

		// clear observers

		notifications.removeAll()
	}

	// reset window frame

	private func resetWindowFrame() {

		// get window values

		let width = self.frame.width
		let height = self.frame.height
		let x = self.frame.origin.x
		let y = self.frame.origin.y

		// get screen values

		let size = NSScreen.builtIn.frame.size
		let origin = NSScreen.builtIn.frame.origin

		// check window size

		if width != size.width || height != size.height {

			// reset window size

			self.setContentSize(size)
		}

		// check window position

		if x != origin.x || y != origin.y {

			// reset window position

			self.setFrameOrigin(origin)
		}
	}
}

/// Lets a click on the tape count straight away, though another app is in front.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
	override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
