<div align="center">
  <img src="_assets/icon.png" width="128" height="128" alt="NotchTape icon" />
  <h1>NotchTape</h1>
  <p>A macOS menu bar app that turns the space around your notch into a passive information feed.</p>
  <p><a href="https://s23h.com/blog/notchtape">Read the blog post →</a></p>
</div>

## What it does

NotchTape displays scrolling information in your menu bar — HackerNews headlines on the left, stock movements on the right. Passive information absorption without context switching.

<img src="_assets/intro/after.png" width="100%" />

## Installation

> Requirements: macOS 14.5 or later

1. Download [`NotchTape.zip`](https://github.com/s23h/NotchTape/releases/latest) from Releases
2. Unzip and drag `NotchTape.app` to your **Applications** folder
3. Launch **NotchTape** from Applications or Spotlight

### Can't open the app?

Run this in Terminal:

```bash
xattr -cr /Applications/NotchTape.app
```

Then double-click to open. If you still get a warning, right-click the app → **Open** → **Open**.

(Apple requires $99/year to sign apps and remove this step.)

## Configuration

Right-click the menu bar icon (✦) → **Settings** to customize:

- **Market Indices** — Add/remove indices like `^GSPC` (S&P 500), `^DJI` (Dow Jones), `^IXIC` (NASDAQ), `^VIX`
- **Stock Tickers** — Add/remove individual stocks like `AAPL`, `TSLA`, `NVDA`

The display rotates through your indices and stocks in pages of 4. Click any ticker to see related news.

## Let an agent run your tape

Any agent can put things on the left side, reorder them, and see what you clicked. It takes a small server you host yourself: see [`server/`](server/README.md). Without one, NotchTape shows HackerNews as usual.

Hover an item to see all of it, why it was picked and where it leads, and to ask for more or less like it. **Hide Agent Items** in the menu bar icon's menu leaves only HackerNews, for screen sharing.

## Development

Built with Swift and [Tuist](https://tuist.io/).

```shell
# Clone
git clone https://github.com/s23h/NotchTape.git
cd NotchTape/src/

# Install tuist (if needed)
brew tap tuist/tuist && brew install --formula tuist

# Install dependencies & build
tuist install && tuist build

# Open in Xcode
tuist generate
```

## Credits

Fork of [navtoj/NotchBar](https://github.com/navtoj/NotchBar) by [@navtoj](https://github.com/navtoj) — customized for HackerNews + stock tracking.

## License

[AGPL-3.0](LICENSE) — same as the original project.
