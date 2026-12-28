<div align="center">
  <img src="_assets/icon.png" width="128" height="128" alt="NotchTape icon" />
  <h1>NotchTape</h1>
  <p>Things worth discovering, around your Mac's notch. Picked by your own AI agent, if you like.</p>
  <p><a href="https://s23h.com/blog/notchtape">Read the blog post →</a></p>
</div>

<img src="_assets/intro/tape.png" width="100%" alt="A headline to the left of the notch, a long read and the clock to the right, and a glass card with the details of the long read" />

## What it does

- **Left of the notch:** Hacker News headlines, a few seconds each.
- **Right of the notch:** one longer read at a time, when an agent has picked some.
- **Beside the clock:** a stock you follow, only when it makes a big move. And your battery.

Hover for the whole headline and where it leads. Click to open it. It is for passive discovery, so there is nothing urgent on it and no unread count.

**On its own** it shows Hacker News and your stocks. **With an agent** (Claude, Muse, a script, anything that can call an API) it shows what that agent finds for you, and the agent sees what you opened and what you gave a 👍 or 👎.

## Installation

> Requirements: a Mac with a notch, macOS 14.6 or later. The glass look needs macOS 26

1. Download [`NotchTape.zip`](https://github.com/s23h/NotchTape/releases/latest) from Releases
2. Unzip and drag `NotchTape.app` to your **Applications** folder
3. Launch **NotchTape** from Applications or Spotlight
4. Click ✦ in the menu bar and set **Hide menu bar** to *On Desktop Only*. The tape uses the same strip; touch the top edge with the mouse to get the menu bar back

### Can't open the app?

Run this in Terminal:

```bash
xattr -cr /Applications/NotchTape.app
```

Then double-click to open. If you still get a warning, right-click the app → **Open** → **Open**.

(Apple requires $99/year to sign apps and remove this step.)

## Let an agent run it

You need a free [Cloudflare](https://dash.cloudflare.com/sign-up) account and [Node](https://nodejs.org) 22 or later. You do not need a domain.

```shell
git clone https://github.com/s23h/NotchTape.git
cd NotchTape/server
npm install
npm run setup
```

That puts a small server on **your** account, connects your Mac to it, and gives you a page of instructions and a key to hand to your agent. It takes a minute or two. Nothing goes through anyone else's server.

Your agent can then post and reorder items, read your feedback, and change your stocks, speeds and quiet hours. You can lock it out of the settings at any time in ✦ → Settings.

More: [setup options, adding and removing agents, and the API](server/README.md).

**Privacy:** each agent has its own key, which you can revoke. Items marked `private` are hidden from your other agents. Text is stored on your Cloudflare account and deleted a week after it expires.

## Settings

Click ✦ in the menu bar. Right-click it for **Hide Agent Items**, which leaves only Hacker News, for when you share your screen.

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

Fork of [navtoj/NotchBar](https://github.com/navtoj/NotchBar) by [@navtoj](https://github.com/navtoj) — rebuilt for Hacker News, long reads and agents.

## License

[AGPL-3.0](LICENSE) — same as the original project.
