import SwiftUI

/// Watched stocks and indices, only while one has made a big move. Otherwise nothing.
struct MoversPrimary: View {
	@StateObject private var stockData = StockDataSource.shared
	@Binding var expand: Bool

	var body: some View {
		if !stockData.movers.isEmpty {
			HStack(spacing: 8) {
				ForEach(stockData.movers.prefix(2)) { quote in
					HStack(spacing: 3) {
						Text(quote.symbol.hasPrefix("^") ? String(quote.symbol.dropFirst()) : quote.symbol)
							.foregroundStyle(.secondary)
						Text(quote.formattedChange)
							.foregroundStyle(quote.changeColor)
							.monospacedDigit()
					}
					.font(.system(size: 11, weight: .medium))
					.fixedSize()
				}
			}
			.padding(.vertical, 6)
			.padding(.horizontal, 12)
			.modifier(Glass(shape: Capsule()))
		}
	}
}
