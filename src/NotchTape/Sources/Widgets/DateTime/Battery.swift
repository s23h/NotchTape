import IOKit.ps
import SwiftUI

struct Battery: Equatable {
	let percent: Int
	let isPluggedIn: Bool

	/// Nil on a Mac without a battery.
	static func read() -> Battery? {
		guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
			  let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
		else { return nil }
		for source in sources {
			guard let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
				  about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
				  let now = about[kIOPSCurrentCapacityKey] as? Int,
				  let full = about[kIOPSMaxCapacityKey] as? Int, full > 0
			else { continue }
			return Battery(percent: Int((Double(now) / Double(full) * 100).rounded()), isPluggedIn: about[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
		}
		return nil
	}

	var symbol: String {
		if isPluggedIn { return "battery.100percent.bolt" }
		switch percent {
			case ..<13: return "battery.0percent"
			case ..<38: return "battery.25percent"
			case ..<63: return "battery.50percent"
			case ..<88: return "battery.75percent"
			default: return "battery.100percent"
		}
	}

	var color: Color {
		if isPluggedIn { return .green }
		return percent <= 20 ? .red : .white.opacity(0.85)
	}
}

struct BatteryView: View {
	@State private var battery = Battery.read()

	var body: some View {
		HStack(spacing: 4) {
			if let battery {
				Image(systemName: battery.symbol)
					.font(.system(size: 13))
					.foregroundStyle(battery.color)
				Text("\(battery.percent)%")
					.font(.system(size: 11, weight: .medium))
					.monospacedDigit()
					.foregroundStyle(.white.opacity(0.85))
			}
		}
		.fixedSize()
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(battery.map { "Battery \($0.percent) percent\($0.isPluggedIn ? ", plugged in" : "")" } ?? "")
		.task {
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(5))
				let now = Battery.read()
				if now != battery { battery = now }
			}
		}
	}
}
