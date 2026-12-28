import SwiftUI
import AppKit
import Combine
import Defaults

/// Left of the notch: quick headlines.
struct AdaptiveTickerPrimary: View {
	@Binding var expand: Bool
	@Default(.headlineSeconds) private var seconds
	var body: some View { TapeLine(slot: .headline, seconds: seconds) }
}

/// Right of the notch: one longer read at a time.
struct ReadsPrimary: View {
	@Binding var expand: Bool
	@Default(.longSeconds) private var seconds
	var body: some View { TapeLine(slot: .long, seconds: seconds) }
}

private struct TapeLine: View {
	let slot: TapeItem.Slot
	let seconds: Int

	@State private var store = TapeStore.shared
	@State private var isAnimating = false
	@State private var isOverTape = false
	@State private var isOverCard = false
	@State private var isOpen = false
	@State private var isMenuOpen = false
	@State private var pending: Task<Void, Never>?
	@State private var hoverReport: Task<Void, Never>?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var item: TapeItem? { store.current[slot] }
	private var anchor: UnitPoint { slot == .long ? .topTrailing : .topLeading }
	private var isHeld: Bool { isOverTape || isOpen || isMenuOpen }

	var body: some View {
		HStack(spacing: 0) {
			if let item {
				row(item)
					.rotation3DEffect(.degrees(isAnimating ? -90 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
					.opacity(isAnimating ? 0 : 1)
			} else {
				Text(emptyText)
					.font(.system(size: 12))
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 6)
		.modifier(Glass(shape: Capsule(), isLit: isOpen))
		.opacity(item == nil && (slot == .long || store.isQuiet) ? 0 : 1)
		.animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 1), value: item?.id) // the capsule fits its headline
		.contentShape(Capsule())
		.onHover { inside in
			isOverTape = inside
			if inside, item?.link != nil { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
			hoverChanged()
		}
		.overlay(alignment: slot == .long ? .bottomTrailing : .bottomLeading) {
			ZStack(alignment: .top) {
				if isOpen, let item {
					TapeCard(
						item: item, canRate: store.canRate, isLiked: store.liked.contains(item.id),
						open: { store.open(item); close() },
						more: { withAnimation(.spring(response: 0.3, dampingFraction: 1)) { store.more(item) } },
						less: { close(); store.less(item) }
					)
					.padding(.top, 10) // part of the card's hover area, so the mouse can cross the gap
					.contentShape(Rectangle())
					.onHover { inside in
						isOverCard = inside
						hoverChanged()
					}
					.transition(reduceMotion ? .opacity : .modifier(active: Materialize(hidden: true, anchor: anchor), identity: Materialize(hidden: false, anchor: anchor)))
				}
			}
			.alignmentGuide(.bottom) { $0[.top] }
		}
		.frame(maxWidth: .infinity, alignment: slot == .long ? .trailing : .leading)
#if DEBUG
		.task {
			try? await Task.sleep(for: .seconds(1))
			if opensItself { open() }
		}
#endif
		.task(id: seconds) {
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(max(4, seconds)))
				if !Task.isCancelled, !isHeld { rotate() }
			}
		}
		.onChange(of: SystemState.shared.isTapeCovered) { _, covered in
			guard covered else { return }
			pending?.cancel()
			isOverTape = false
			close()
		}
		.onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in isMenuOpen = true }
		.onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in isMenuOpen = false }
	}

#if DEBUG
	/// For checking the card without a mouse: launch with -debugCard headline, or long.
	private var opensItself: Bool { UserDefaults.standard.string(forKey: "debugCard") == slot.rawValue }
#endif

	private var emptyText: String {
		guard slot == .headline else { return "" }
		if case .failed(let reason) = store.status { return reason }
		return store.status == .connecting ? "Loading…" : "Nothing new"
	}

	private func row(_ item: TapeItem) -> some View {
		Button { store.open(item) } label: {
			HStack(spacing: 6) {
				Image(systemName: item.icon)
					.foregroundStyle(item.color.gradient)
					.font(.system(size: 12))
				Text(item.text)
					.font(.system(size: 12, weight: .medium))
					.foregroundStyle(.primary)
					.lineLimit(1)
					.truncationMode(.tail)
				if let detail = item.detail {
					Text(detail)
						.font(.system(size: 11))
						.foregroundStyle(.white.opacity(0.8))
						.lineLimit(1)
						.fixedSize()
				}
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityHint(item.why ?? "")
		.contextMenu {
			if store.canRate {
				Button("More Like This") { store.more(item) }
				Button("Less Like This") { store.less(item) }
				Divider()
				Text("From \(item.source == "hn" ? "Hacker News" : item.source)\(item.topic.map { " · \($0)" } ?? "")")
			}
		}
	}

	/// Opens after a beat, so passing over does nothing, and closes after one, so a wobble does not lose it.
	private func hoverChanged() {
		let inside = isOverTape || isOverCard
		pending?.cancel()
		if inside == isOpen { return }
		pending = Task {
			try? await Task.sleep(for: .milliseconds(inside ? 120 : 220))
			guard !Task.isCancelled else { return }
			if inside { open() } else { close() }
		}
	}

	private func open() {
		guard let item else { return }
		withAnimation(.spring(response: 0.32, dampingFraction: 1)) { isOpen = true }
		hoverReport?.cancel()
		hoverReport = Task { // stopping to read it, not passing by
			try? await Task.sleep(for: .seconds(1))
			if !Task.isCancelled { store.hovered(item) }
		}
	}

	private func close() {
		hoverReport?.cancel()
		isOverCard = false
		withAnimation(.spring(response: 0.25, dampingFraction: 1)) { isOpen = false }
	}

	private func rotate() {
		withAnimation(.easeIn(duration: 0.3)) { isAnimating = true }
		Task {
			try? await Task.sleep(for: .seconds(0.3))
			if !isHeld { store.advance(slot) }
			withAnimation(.easeOut(duration: 0.3)) { isAnimating = false }
		}
	}
}
