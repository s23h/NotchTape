import Defaults
import Foundation

struct QuietHours: Codable, Equatable, Defaults.Serializable {
	var from: String // "20:30", in this Mac's time
	var to: String

	func contains(_ date: Date) -> Bool {
		let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
		let now = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
		return from < to ? (from..<to).contains(now) : now >= from || now < to
	}
}

extension Defaults.Keys {
	static let stockMove = Key<Double>("stockMove", default: 4)
	static let indexMove = Key<Double>("indexMove", default: 2)
	static let headlineSeconds = Key<Int>("headlineSeconds", default: 6)
	static let longSeconds = Key<Int>("longSeconds", default: 60)
	static let hackerNews = Key<Bool>("hackerNews", default: true)
	static let quietHours = Key<QuietHours?>("quietHours")
	static let agentsLocked = Key<Bool>("agentsLocked", default: false)
}

/// The settings an agent can change too. Everything else in Settings belongs to this Mac alone.
struct TapeSettings: Codable, Equatable {
	var stocks: [String]
	var indices: [String]
	var stockMove: Double
	var indexMove: Double
	var headlineSeconds: Int
	var longSeconds: Int
	var hackerNews: Bool
	var quiet: QuietHours?
	var locked: Bool

	static var local: TapeSettings {
		TapeSettings(
			stocks: Defaults[.stockSymbols], indices: Defaults[.indexSymbols],
			stockMove: Defaults[.stockMove], indexMove: Defaults[.indexMove],
			headlineSeconds: Defaults[.headlineSeconds], longSeconds: Defaults[.longSeconds],
			hackerNews: Defaults[.hackerNews], quiet: Defaults[.quietHours], locked: Defaults[.agentsLocked]
		)
	}

	func save() {
		let old = Self.local
		if stocks != old.stocks { Defaults[.stockSymbols] = stocks }
		if indices != old.indices { Defaults[.indexSymbols] = indices }
		if stockMove != old.stockMove { Defaults[.stockMove] = stockMove }
		if indexMove != old.indexMove { Defaults[.indexMove] = indexMove }
		if headlineSeconds != old.headlineSeconds { Defaults[.headlineSeconds] = headlineSeconds }
		if longSeconds != old.longSeconds { Defaults[.longSeconds] = longSeconds }
		if hackerNews != old.hackerNews { Defaults[.hackerNews] = hackerNews }
		if quiet != old.quiet { Defaults[.quietHours] = quiet }
		if locked != old.locked { Defaults[.agentsLocked] = locked }
	}

	/// Only what differs, so that a change here does not undo one made elsewhere to something else.
	func changes(since old: TapeSettings) -> [String: Any] {
		var out: [String: Any] = [:]
		if stocks != old.stocks { out["stocks"] = stocks }
		if indices != old.indices { out["indices"] = indices }
		if stockMove != old.stockMove { out["stockMove"] = stockMove }
		if indexMove != old.indexMove { out["indexMove"] = indexMove }
		if headlineSeconds != old.headlineSeconds { out["headlineSeconds"] = headlineSeconds }
		if longSeconds != old.longSeconds { out["longSeconds"] = longSeconds }
		if hackerNews != old.hackerNews { out["hackerNews"] = hackerNews }
		if quiet != old.quiet { out["quiet"] = quiet.map { ["from": $0.from, "to": $0.to] } ?? NSNull() }
		if locked != old.locked { out["locked"] = locked }
		return out
	}
}
