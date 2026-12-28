import SwiftUI

struct AppView: View {

	@State var size: CGSize = .zero
	var appState = AppState.shared
	var systemState = SystemState.shared

	var body: some View {

		// App Container

		VStack(spacing: 0) {

			// Notch Bar

			// Temporarily always show the notch bar for testing
			if let notch = NSScreen.builtIn.notch {
				Group {
				HStack(spacing: notch.width) {
					// TODO: keep widgets within bounds w/ ViewThatFits?

					// Widgets - Left

					HStack {
						WidgetView<AdaptiveTickerPrimary, Never>(primary: AdaptiveTickerPrimary.init)
					}
					.frame(maxWidth: notch.minX, alignment: .leading)

					// Widgets - Right

					HStack(spacing: 8) {
						// Longer reads
						WidgetView<ReadsPrimary, Never>(primary: ReadsPrimary.init)

						// Stocks, only on a big move
						WidgetView<MoversPrimary, Never>(primary: MoversPrimary.init)
							.fixedSize(horizontal: true, vertical: false)

						// Date/Time Widget
						WidgetView<DateTimePrimary, Never>(primary: DateTimePrimary.init)
							.fixedSize(horizontal: true, vertical: false)
					}
					.frame(maxWidth: notch.minX, alignment: .trailing)
				}
				.frame(maxWidth: .infinity, maxHeight: NSScreen.builtIn.notch?.height ?? 31.5)
				.padding(.horizontal)
				.background {
					// Clear, so the desktop shows through. The one time it needs a backing is when the mouse
					// overshoots and the menu bar comes up behind the tape.
					Rectangle()
						.fill(.black)
						.opacity(systemState.isMenuBarBehind ? 1 : 0)
						.allowsHitTesting(systemState.isMenuBarBehind)
						.animation(.easeOut(duration: 0.12), value: systemState.isMenuBarBehind)
				}
				.environment(\.colorScheme, .dark)
				.zIndex(1) // above window card
				}
				.opacity(systemState.isTapeCovered ? 0 : 1)
				.allowsHitTesting(!systemState.isTapeCovered)
				.animation(.easeOut(duration: 0.12), value: systemState.isTapeCovered)
			}

			// Window Card

			Group {
				if let card = appState.card {
					card.view
				}
			}
			.background(.background)
			.roundedCorners(color: .gray.opacity(0.4))
			.modifier(DynamicCardShadow())
			.transition(
				.blurReplace
					.animation(.default)
			)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.padding()
			// TODO: only if inverted top corners
			.padding(.horizontal, 10)
			.padding(.bottom, 10)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
	}
}

struct MenuBarAutoHidePicker: View {
	private let option = Binding(get: { SystemState.shared.menuBarAutoHide }, set: { value in
		guard value != SystemState.shared.menuBarAutoHide else { return }

		let shellCommand = "defaults write NSGlobalDomain AppleMenuBarVisibleInFullscreen -int"
		shellScript(run: "\(shellCommand) \(value.visibleInFullscreen ? 1 : 0)")

		let scriptCommand = "tell application \"System Events\" to set autohide menu bar of dock preferences to"
		appleScript(run: "\(scriptCommand) \(value.autohideOnDesktop)")
	})

	var body: some View {
		Picker("Hide menu bar", selection: option) {
			ForEach(MenuBarAutoHide.allCases) { Text($0.rawValue).tag($0) }
		}
	}
}

#Preview {
	AppView()
}

private struct DynamicCardShadow: ViewModifier {
	@Environment(\.colorScheme) var colorScheme
	func body(content: Content) -> some View {
		if colorScheme == .dark {
			content.shadow(color: .black.opacity(1 - 0.33), radius: 20)
		} else {
			content.shadow(radius: 20)
		}
	}
}
