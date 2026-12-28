import SwiftUI
import LaunchAtLogin
import Defaults

struct Settings: View {
	@Default(.stockSymbols) var stockSymbols
	@Default(.indexSymbols) var indexSymbols
	@Default(.stockMove) var stockMove
	@Default(.indexMove) var indexMove
	@Default(.headlineSeconds) var headlineSeconds
	@Default(.longSeconds) var longSeconds
	@Default(.hackerNews) var hackerNews
	@Default(.quietHours) var quietHours
	@Default(.agentsLocked) var agentsLocked
	@State private var newSymbol = ""
	@State private var newIndex = ""
	@FocusState private var isTextFieldFocused: Bool

	var body: some View {
		VStack(spacing: 0) {
			// Header
			HStack {
				Text("Settings")
					.font(.headline)
				Spacer()
				Button(action: {
					AppState.shared.hideCard()
				}) {
					Image(systemSymbol: .xmarkCircleFill)
						.foregroundStyle(.secondary)
						.font(.title2)
				}
				.buttonStyle(.plain)
			}
			.padding()

			Divider()

			// Content
			Form {
				Section {
					LaunchAtLogin.Toggle("Launch at Login")
				}

				Section("Tape") {
					LabeledContent("Source", value: tapeStatus)
					MenuBarAutoHidePicker()
					if !SystemState.shared.menuBarAutoHide.autohideOnDesktop {
						Text("The tape sits where the menu bar is, so it only appears while the menu bar is hidden.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}

				Section("What it shows") {
					Toggle("Hacker News", isOn: $hackerNews)
					Stepper("Headlines change every \(headlineSeconds)s", value: $headlineSeconds, in: 4...120, step: 2)
					Stepper("Long reads change every \(longSeconds)s", value: $longSeconds, in: 15...3600, step: 15)
					Toggle("Quiet hours", isOn: Binding(
						get: { quietHours != nil },
						set: { quietHours = $0 ? QuietHours(from: "20:00", to: "08:00") : nil }
					))
					if let quiet = quietHours {
						timePicker("From", quiet.from) { quietHours?.from = $0 }
						timePicker("To", quiet.to) { quietHours?.to = $0 }
					}
				}

				if TapeStore.shared.canRate {
					Section {
						Toggle("Let your agent change these settings", isOn: Binding(get: { !agentsLocked }, set: { agentsLocked = !$0 }))
						if let who = TapeStore.shared.settingsChangedBy {
							LabeledContent("Last changed by", value: who)
						}
					}
				}

				Section {
					Stepper("Stocks after a \(stockMove.formatted())% move", value: $stockMove, in: 0...100, step: 0.5)
					Stepper("Indices after a \(indexMove.formatted())% move", value: $indexMove, in: 0...100, step: 0.5)
					Text("They appear beside the clock only after a move this big in a day. The VIX needs 15%.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}

				Section("Market Indices") {
					ForEach(indexSymbols, id: \.self) { symbol in
						HStack {
							Text(symbol)
								.font(.system(.body, design: .monospaced))
							Spacer()
							Button(action: {
								withAnimation {
									indexSymbols.removeAll { $0 == symbol }
								}
							}) {
								Image(systemSymbol: .minusCircleFill)
									.foregroundStyle(.red)
							}
							.buttonStyle(.plain)
						}
					}

					HStack {
						TextField("Add index (e.g., ^GSPC)...", text: $newIndex)
							.font(.system(.body, design: .monospaced))
							.textFieldStyle(.plain)
							.onSubmit { addIndex() }
						Button(action: { addIndex() }) {
							Image(systemSymbol: .plusCircleFill)
								.foregroundStyle(.green)
						}
						.buttonStyle(.plain)
						.disabled(newIndex.isEmpty)
					}
				}

				Section("Stock Tickers") {
					ForEach(stockSymbols, id: \.self) { symbol in
						HStack {
							Text(symbol)
								.font(.system(.body, design: .monospaced))
							Spacer()
							Button(action: {
								withAnimation {
									stockSymbols.removeAll { $0 == symbol }
								}
							}) {
								Image(systemSymbol: .minusCircleFill)
									.foregroundStyle(.red)
							}
							.buttonStyle(.plain)
						}
					}

					HStack {
						TextField("Add ticker...", text: $newSymbol)
							.font(.system(.body, design: .monospaced))
							.textFieldStyle(.plain)
							.focused($isTextFieldFocused)
							.onSubmit { addSymbol() }
						Button(action: { addSymbol() }) {
							Image(systemSymbol: .plusCircleFill)
								.foregroundStyle(.green)
						}
						.buttonStyle(.plain)
						.disabled(newSymbol.isEmpty)
					}
				}

				Section {
					Button("Reset All to Defaults") {
						indexSymbols = ["^GSPC", "^DJI", "^IXIC", "^VIX"]
						stockSymbols = ["AAPL", "GOOGL", "MSFT", "AMZN", "TSLA", "META", "NVDA", "SPY"]
					}
					.foregroundStyle(.blue)
				}
			}
			.formStyle(.grouped)
		}
		.frame(width: 340, height: 500)
		.onAppear {
			// Activate app and make window key to allow text field focus
			NSApp.activate(ignoringOtherApps: true)
			AppWindow.shared.makeKeyAndOrderFront(nil)
		}
	}

	private func timePicker(_ label: String, _ value: String, set: @escaping (String) -> Void) -> some View {
		let half = (0..<48).map { String(format: "%02d:%02d", $0 / 2, $0 % 2 * 30) }
		let other = label == "From" ? quietHours?.to : quietHours?.from
		return Picker(label, selection: Binding(get: { value }, set: set)) {
			ForEach(Set(half + [value]).filter { $0 != other }.sorted(), id: \.self) { Text($0) } // an agent may have set 20:15
		}
	}

	private var tapeStatus: String {
		switch TapeStore.shared.status {
			case .direct: "Hacker News"
			case .connecting: "Connecting…"
			case .connected(let host): host
			case .failed(let reason): reason
		}
	}

	private func addSymbol() {
		let symbol = newSymbol.uppercased().trimmingCharacters(in: .whitespaces)
		guard !symbol.isEmpty, !stockSymbols.contains(symbol) else {
			newSymbol = ""
			return
		}
		withAnimation {
			stockSymbols.append(symbol)
		}
		newSymbol = ""
	}

	private func addIndex() {
		var symbol = newIndex.uppercased().trimmingCharacters(in: .whitespaces)
		// Auto-add ^ prefix if not present
		if !symbol.hasPrefix("^") {
			symbol = "^" + symbol
		}
		guard !symbol.isEmpty, !indexSymbols.contains(symbol) else {
			newIndex = ""
			return
		}
		withAnimation {
			indexSymbols.append(symbol)
		}
		newIndex = ""
	}
}

#Preview {
	Settings()
}
