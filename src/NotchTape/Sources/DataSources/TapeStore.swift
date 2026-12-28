import AppKit
import Combine
import Defaults

extension Defaults.Keys {
	/// Shows only Hacker News, for screen sharing.
	static let hideAgentItems = Key<Bool>("hideAgentItems", default: false)
}

struct TapeItem: Identifiable, Equatable, Decodable {
	enum Lane: String, Decodable { case lead, filler }
	enum Slot: String, Decodable, CaseIterable { case headline, long }

	let id: String
	let source: String
	let text: String
	let why: String?
	let url: String?
	let kind: String
	let topic: String?
	let explore: Bool
	let lane: Lane
	var slot: Slot = .headline
	var site: String?
	var minutes: Int?
	var created: String?

	/// "18 min". The card has the rest, so the headline gets the room.
	var detail: String? { slot == .long ? minutes.map { "\($0) min" } : nil }

	var link: URL? {
		guard let url, let link = URL(string: url), ["http", "https"].contains(link.scheme?.lowercased()) else { return nil }
		return link
	}
}

/// Both sides of the notch. Reads the shared tape and reports what happened to each item.
/// Without ~/.config/notchtape/device.json it shows Hacker News directly, as before.
@MainActor
@Observable
final class TapeStore {
	static let shared = TapeStore()

	enum Status: Equatable {
		case direct
		case connecting
		case connected(host: String)
		case failed(String)
	}

	private(set) var status: Status = .direct
	private(set) var isQuiet = false
	/// Who last changed the shared settings. Nil if nobody has.
	private(set) var settingsChangedBy: String?
	private(set) var liked: Set<String> = []
	private(set) var current: [TapeItem.Slot: TapeItem] = [:]

	private struct Config: Decodable {
		let url: URL
		let key: String
	}

	private struct Tape: Decodable {
		struct Changed: Decodable { let changedBy: String? }
		let items: [TapeItem]
		let settings: TapeSettings?
		let changed: Changed?

		private enum Keys: String, CodingKey { case items, settings }
		init(from decoder: Decoder) throws {
			let box = try decoder.container(keyedBy: Keys.self)
			items = try box.decode([TapeItem].self, forKey: .items)
			settings = try box.decodeIfPresent(TapeSettings.self, forKey: .settings)
			changed = try box.decodeIfPresent(Changed.self, forKey: .settings)
		}
	}

	private struct Event: Codable {
		let id: String
		let item: String
		let type: String
		var n: Int
		var ms: Int?
		let at: Int
	}

	private struct Batch: Encodable { let events: [Event] }

	@ObservationIgnored private var config: Config?
	/// Writes nothing to disk: no cache, no cookies.
	@ObservationIgnored private let session = URLSession(configuration: .ephemeral)
	@ObservationIgnored private var items: [TapeItem] = []
	@ObservationIgnored private var closed: Set<String> = [] // opened or muted here, possibly before the server knows
	@ObservationIgnored private var timesShown: [String: Int] = [:]
	@ObservationIgnored private var shownSince: [TapeItem.Slot: Date] = [:]
	@ObservationIgnored private var lastLane: [TapeItem.Slot: TapeItem.Lane] = [:]
	@ObservationIgnored private var showings: [String: Event] = [:]
	@ObservationIgnored private var outbox: [Event] = []
	@ObservationIgnored private var sending = false
	@ObservationIgnored private var synced: TapeSettings? // what the server and this Mac last agreed on
	@ObservationIgnored private var savingSettings = false
	@ObservationIgnored private var news: NewsDataSource?
	@ObservationIgnored private var subscriptions = Set<AnyCancellable>()

	private init() {
#if DEBUG
		if UserDefaults.standard.string(forKey: "debugCard") != nil { // made-up items, and no server
			canRate = true
			setItems([
				TapeItem(id: "a", source: "hn", text: "Breaking AES for the Price of a Kebab: DIY Side-Channel Power Analysis With Parts From a Drawer, a Cheap Scope and Far Too Much Patience", why: nil, url: "https://www.example.com/aes", kind: "read", topic: nil, explore: false, lane: .filler, created: Date(timeIntervalSinceNow: -11_000).ISO8601Format(.iso8601.year().month().day().time(includingFractionalSeconds: true))),
				TapeItem(id: "b", source: "muse", text: "The Mill That Still Weaves on 1920s Looms", why: "Slow shuttle looms leave the yarn uneven, which is why the cloth ages the way it does.", url: "https://quarterly.example.com/mill", kind: "read", topic: "textiles", explore: true, lane: .lead, slot: .long, site: "Example Quarterly", minutes: 18),
			])
			return
		}
#endif
		let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/notchtape/device.json")
		if let data = try? Data(contentsOf: file) {
			do {
				let found = try JSONDecoder().decode(Config.self, from: data)
				guard found.url.scheme == "https" else { // the key must never travel unencrypted
					status = .failed("The server address must be https")
					return
				}
				config = found
				canRate = true
				status = .connecting
				startPolling()
				return
			} catch {
				status = .failed("device.json could not be read")
			}
		}
		startDirect()
	}

	// MARK: Choosing what to show

	private var showable: [TapeItem] {
		isQuiet ? [] : items.filter { (Defaults[.hackerNews] || $0.lane == .lead) && !closed.contains($0.id) && !(Defaults[.hideAgentItems] && $0.source != "hn") }
	}

	/// Alternates agent picks with Hacker News, and within each takes what has been shown least.
	/// New things therefore come up first, and nothing is repeated while something is still unseen.
	func advance(_ slot: TapeItem.Slot) {
		let shown = current[slot]
		if SystemState.shared.isTapeCovered, let shown, showable.contains(shown) {
			shownSince[slot] = Date() // covered by the menu bar: hold this one until it can be seen
			return
		}
		endShowing(slot)
		let pool = showable.filter { $0.slot == slot && $0.id != shown?.id }
		let wanted: TapeItem.Lane = lastLane[slot] == .lead ? .filler : .lead
		let lane = pool.filter { $0.lane == wanted }
		let choices = lane.isEmpty ? pool : lane

		shownSince[slot] = Date()
		guard let next = choices.enumerated().min(by: {
			(timesShown[$0.element.id, default: 0], $0.offset) < (timesShown[$1.element.id, default: 0], $1.offset)
		})?.element else {
			if let shown, !showable.contains(shown) { current[slot] = nil }
			return
		}
		timesShown[next.id, default: 0] += 1
		lastLane[slot] = next.lane
		current[slot] = next
	}

	private func setItems(_ new: [TapeItem]) {
		items = new
		isQuiet = Defaults[.quietHours]?.contains(Date()) ?? false
		let ids = Set(new.map(\.id))
		timesShown = timesShown.filter { ids.contains($0.key) }
		closed.formIntersection(ids)
		liked.formIntersection(ids)
		for slot in TapeItem.Slot.allCases {
			if let shown = current[slot], let fresh = showable.first(where: { $0.id == shown.id && $0.slot == slot }) {
				if fresh != shown { current[slot] = fresh }
			} else {
				advance(slot)
			}
		}
	}

	func choicesChanged() {
		isQuiet = Defaults[.quietHours]?.contains(Date()) ?? false
		for (slot, shown) in current where !showable.contains(shown) { advance(slot) }
		for slot in TapeItem.Slot.allCases where current[slot] == nil { advance(slot) }
	}

	// MARK: What the reader did

	func open(_ item: TapeItem) {
		guard let link = item.link else { return }
		NSWorkspace.shared.open(link)
		if config == nil, let url = item.url { ReadHistoryManager.shared.markAsRead(url) }
		report("clicked", item, ms: Int(Date().timeIntervalSince(shownSince[item.slot] ?? Date()) * 1000))
		if item.kind == "read" { close(item) }
	}

	func hovered(_ item: TapeItem) { report("hovered", item) }
	/// Only a server has anyone to tell.
	private(set) var canRate = false

	func more(_ item: TapeItem) {
		guard liked.insert(item.id).inserted else { return }
		report("more", item)
	}

	func less(_ item: TapeItem) {
		report("less", item)
		close(item)
	}

	private func close(_ item: TapeItem) {
		closed.insert(item.id)
		if current[item.slot]?.id == item.id { advance(item.slot) }
	}

	/// Counts a showing only if someone was at the Mac.
	private func endShowing(_ slot: TapeItem.Slot) {
		guard config != nil, !SystemState.shared.isTapeCovered, let current = current[slot], let since = shownSince[slot], let anyInput = CGEventType(rawValue: ~0),
			  CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) < 60
		else { return }
		let ms = min(Int(Date().timeIntervalSince(since) * 1000), 600_000)
		var event = showings[current.id] ?? Event(id: UUID().uuidString, item: current.id, type: "shown", n: 0, ms: 0, at: now)
		event.n += 1
		event.ms = (event.ms ?? 0) + ms
		showings[current.id] = event
	}

	private func report(_ type: String, _ item: TapeItem, ms: Int? = nil) {
		guard config != nil else { return }
		outbox.append(Event(id: UUID().uuidString, item: item.id, type: type, n: 1, ms: ms, at: now))
		Task { await flush() }
	}

	private var now: Int { Int(Date().timeIntervalSince1970 * 1000) }

	// MARK: Server

	private func startPolling() {
		watchSettings()
		Task {
			var round = 0
			while true {
				await refresh()
				round += 1
				if round % 10 == 0 { // showings go up every five minutes, clicks straight away
					outbox += showings.values
					showings = [:]
				}
				await flush()
				try? await Task.sleep(for: .seconds(30))
			}
		}
	}

	private func request(_ path: String, _ config: Config) -> URLRequest {
		var request = URLRequest(url: config.url.appending(path: path), timeoutInterval: 15)
		request.setValue("Bearer \(config.key)", forHTTPHeaderField: "Authorization")
		return request
	}

	private func refresh() async {
		guard let config else { return }
		do {
			let (data, response) = try await session.data(for: request("v1/tape", config))
			let code = (response as? HTTPURLResponse)?.statusCode ?? 0
			guard code == 200 else {
				status = .failed(code == 401 ? "The key was not accepted" : "Server answered \(code)")
				return
			}
			let tape = try JSONDecoder().decode(Tape.self, from: data)
			if let settings = tape.settings { await receive(settings, changedBy: tape.changed?.changedBy) }
			setItems(tape.items)
			status = .connected(host: config.url.host() ?? "")
		} catch {
			status = .failed("Could not reach \(config.url.host() ?? "the server")") // keep showing what we have
		}
	}

	// MARK: Settings, shared with the server

	private func watchSettings() {
		Defaults.publisher(
			keys: .stockSymbols, .indexSymbols, .stockMove, .indexMove, .headlineSeconds, .longSeconds, .hackerNews, .quietHours, .agentsLocked,
			options: []
		)
		.debounce(for: .seconds(1), scheduler: DispatchQueue.main) // a stepper held down is one change
		.sink { [weak self] _ in
			Task { @MainActor in
				self?.choicesChanged()
				await self?.sendSettings()
			}
		}
		.store(in: &subscriptions)
	}

	private func receive(_ server: TapeSettings, changedBy: String?) async {
		if savingSettings { return } // this answer is from before the change being saved
		settingsChangedBy = changedBy
		if changedBy == nil { // a new server: it starts from what this Mac has
			synced = server
			await sendSettings()
		} else if let synced, TapeSettings.local != synced {
			await sendSettings() // changed here and not saved yet, for instance while offline
		} else {
			synced = server
			server.save()
		}
	}

	private func sendSettings() async {
		guard let config, let synced, !savingSettings else { return }
		let local = TapeSettings.local
		let changes = local.changes(since: synced)
		guard !changes.isEmpty else { return }
		savingSettings = true
		defer { savingSettings = false }
		var request = request("v1/settings", config)
		request.httpMethod = "PATCH"
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.httpBody = try? JSONSerialization.data(withJSONObject: changes)
		guard let (data, response) = try? await session.data(for: request) else { return } // the next refresh tries again
		switch (response as? HTTPURLResponse)?.statusCode {
			case 200:
				guard let saved = try? JSONDecoder().decode(TapeSettings.self, from: data) else { return }
				self.synced = saved
				if TapeSettings.local == local { saved.save() } // unless it was changed again meanwhile
				settingsChangedBy = (try? JSONDecoder().decode(Tape.Changed.self, from: data))?.changedBy
			case 400: // the server will never take it, so go back to what it has
				synced.save()
			default: break
		}
	}

	private func flush() async {
		guard let config, !sending, !outbox.isEmpty else { return }
		sending = true
		defer { sending = false }
		while !outbox.isEmpty {
			let batch = Array(outbox.prefix(200))
			var request = request("v1/events", config)
			request.httpMethod = "POST"
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.httpBody = try? JSONEncoder().encode(Batch(events: batch))
			guard let (_, response) = try? await session.data(for: request),
				  let code = (response as? HTTPURLResponse)?.statusCode, code == 200 || code == 400
			else { // try again next round, without growing forever while offline
				outbox = Array(outbox.suffix(1000))
				return
			}
			outbox.removeFirst(batch.count)
		}
	}

	// MARK: Without a server

	private func startDirect() {
		let news = NewsDataSource()
		self.news = news
		news.$newsItems
			.receive(on: DispatchQueue.main)
			.sink { [weak self] stories in
				MainActor.assumeIsolated {
					self?.setItems(stories.compactMap { story in
						guard let url = story.url, !ReadHistoryManager.shared.isRead(url) else { return nil }
						return TapeItem(id: url, source: "hn", text: story.title, why: nil, url: url, kind: "read", topic: nil, explore: false, lane: .filler)
					})
				}
			}
			.store(in: &subscriptions)
	}
}
