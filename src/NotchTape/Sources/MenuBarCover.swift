import Foundation

/// Decides when the tape makes way for the menu bar, which shares its strip of the screen.
///
/// With the menu bar set to hide, touching the top edge calls it up. That happens by accident when reaching
/// for the tape, so the tape stays put unless the mouse rests on the edge.
struct MenuBarCover {
	static let rest = 0.6 // seconds on the edge that mean "I want the menu bar"
	static let linger = 1.0 // seconds the menu bar may stay after the mouse leaves before it counts as wanted

	private(set) var isCovered: Bool
	private var onEdge = 0.0
	private var outside = 0.0

	init(isCovered: Bool) { self.isCovered = isCovered }

	/// - Parameters:
	///   - showing: the menu bar is on screen
	///   - autoHides: the menu bar is set to hide on the desktop
	///   - mouseY: distance from the top of the screen
	///   - elapsed: seconds since the last call
	mutating func update(showing: Bool, autoHides: Bool, mouseY: Double, elapsed: Double) {
		guard showing, autoHides else {
			isCovered = showing
			onEdge = 0
			outside = 0
			return
		}
		onEdge = mouseY <= 1 ? onEdge + elapsed : 0
		outside = mouseY > 40 ? outside + elapsed : 0
		if onEdge >= Self.rest || outside >= Self.linger { isCovered = true } // until the menu bar goes away
	}
}
