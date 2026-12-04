# Okta Auto-Verify

Every morning, opening Mail (`mail.google.com`, UMich account) and Canvas
(`canvas.it.umich.edu`) in Safari means clicking through a fresh Okta
login: confirm the username, approve a push in the Okta Verify Mac app,
then type the password. This automates that: the moment the Mac is
unlocked, it drives Canvas's Okta login to completion on its own, so Mail
and Canvas are already open and authenticated.

See [`okta-automator-design.md`](okta-automator-design.md) for the full
design and reasoning, and [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) for what's
still unverified and open decisions from the build.

## Setup (one-time)

Run this **yourself, directly in Terminal** — not by pasting your
password into a chat with any assistant:

```bash
./setup/install.sh
```

It installs Hammerspoon if needed, links `~/.hammerspoon` to this repo's
`hammerspoon/` directory, and prompts for your UMich password to store in
the macOS Keychain (never written to disk in this repo).

Then, two manual steps the script will prompt for:

1. Enable Hammerspoon under System Settings → Privacy & Security →
   Accessibility.
2. In Safari's Develop menu, enable "Allow JavaScript from Apple Events."

Finally, reload Hammerspoon's config from its menu bar icon.
