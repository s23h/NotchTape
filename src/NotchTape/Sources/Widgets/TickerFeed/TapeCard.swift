import SwiftUI

/// What an item opens into on hover: the whole headline, why it is here, and where it leads.
struct TapeCard: View {
	let item: TapeItem
	let canRate: Bool
	let isLiked: Bool
	let open: () -> Void
	let more: () -> Void
	let less: () -> Void

	static let width: CGFloat = 340

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Button(action: open) {
				VStack(alignment: .leading, spacing: 6) {
					HStack(spacing: 5) {
						Image(systemName: item.icon)
							.foregroundStyle(item.color)
						Text(overline)
							.foregroundStyle(.white.opacity(0.7))
							.lineLimit(1)
					}
					.font(.system(size: 11, weight: .medium))

					Text(item.text)
						.font(.system(size: 16, weight: .semibold))
						.tracking(-0.2)
						.lineSpacing(1)
						.foregroundStyle(.primary)
						.fixedSize(horizontal: false, vertical: true)

					if let why = item.why {
						Text(why)
							.font(.system(size: 12.5))
							.lineSpacing(2)
							.foregroundStyle(.white.opacity(0.85))
							.fixedSize(horizontal: false, vertical: true)
							.padding(.top, 1)
					}
				}
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
			}
			.buttonStyle(PressStyle(scale: 0.985))

			HStack(spacing: 4) {
				if let host = item.link?.host() { // where a click really goes, whatever the headline says
					Button(action: open) {
						HStack(spacing: 4) {
							Text(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
								.lineLimit(1)
								.truncationMode(.head)
							Image(systemName: "arrow.up.right")
								.font(.system(size: 9, weight: .bold))
						}
						.font(.system(size: 12, weight: .medium))
						.contentShape(Rectangle())
					}
					.buttonStyle(PressStyle(scale: 0.97))
				}
				Spacer(minLength: 12)
				if canRate {
					RateButton(symbol: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", label: "More like this", action: more)
						.disabled(isLiked)
					RateButton(symbol: "hand.thumbsdown", label: "Less like this", action: less)
				}
			}
			.frame(height: 28)
			.padding(.top, 10)
		}
		.padding(.horizontal, 16)
		.padding(.top, 14)
		.padding(.bottom, 10)
		.frame(width: Self.width)
		.modifier(Glass(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: 0.5))
	}

	/// "Hacker News · 3h", "Quarterly · 18 min · textiles"
	private var overline: String {
		let from = item.source == "hn" ? "Hacker News" : item.site ?? (item.explore ? "Something different" : "Picked for you")
		let age = item.source == "hn" ? item.age : nil
		return [from, item.minutes.map { "\($0) min" }, age, item.topic].compactMap { $0 }.joined(separator: " · ")
	}
}

private struct RateButton: View {
	let symbol: String
	let label: String
	let action: () -> Void
	@State private var isHovering = false

	var body: some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: 13, weight: .medium))
				.contentTransition(.symbolEffect(.replace))
				.frame(width: 30, height: 28)
				.background(.primary.opacity(isHovering ? 0.12 : 0), in: Capsule())
				.contentShape(Capsule())
		}
		.buttonStyle(PressStyle(scale: 0.9))
		.onHover { isHovering = $0 }
		.help(label)
		.accessibilityLabel(label)
	}
}

/// Answers on mouse down, not on release.
private struct PressStyle: ButtonStyle {
	let scale: CGFloat
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.scaleEffect(configuration.isPressed ? scale : 1)
			.opacity(configuration.isPressed ? 0.8 : 1)
			.animation(.spring(response: 0.2, dampingFraction: 1), value: configuration.isPressed)
	}
}

/// Liquid Glass where there is any, a material before that. Both turn solid with Reduce Transparency.
/// The tint keeps white text readable over white windows and bright wallpapers.
struct Glass<S: InsettableShape>: ViewModifier {
	let shape: S
	var isLit = false
	var tint = 0.35
	func body(content: Content) -> some View {
		if #available(macOS 26, *) {
			content.glassEffect(.regular.tint(.black.opacity(isLit ? tint - 0.15 : tint)), in: shape)
		} else {
			content
				.background(.regularMaterial, in: shape)
				.overlay(shape.strokeBorder(.white.opacity(isLit ? 0.3 : 0.15), lineWidth: 0.5))
				.shadow(color: .black.opacity(0.25), radius: 10, y: 4)
		}
	}
}

/// Arrives out of the tape like a material coming into focus, and leaves the same way.
struct Materialize: ViewModifier {
	let hidden: Bool
	let anchor: UnitPoint
	func body(content: Content) -> some View {
		content
			.scaleEffect(hidden ? 0.94 : 1, anchor: anchor)
			.offset(y: hidden ? -8 : 0)
			.blur(radius: hidden ? 6 : 0)
			.opacity(hidden ? 0 : 1)
	}
}

extension TapeItem {
	var icon: String {
		if explore { return "safari.fill" }
		if slot == .long { return "book.fill" }
		return source == "hn" ? "newspaper.fill" : "sparkle"
	}

	var color: Color {
		if explore { return .orange }
		return source == "hn" ? .white : .purple
	}

	/// "12m", "3h", "2d"
	var age: String? {
		guard let created, let date = try? Date(created, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) else { return nil }
		let minutes = Int(Date().timeIntervalSince(date) / 60)
		return minutes < 60 ? "\(max(1, minutes))m" : minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
	}
}
