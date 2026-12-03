# Okta Auto-Verify — Design

## Intent
Every morning, opening Mail (mail.google.com, UMich account) and Canvas
(umich.instructure.com) in Safari requires manually clicking through a
fresh Okta login: confirm the autofilled username, approve a "Yes, it's
me" prompt in the Okta Verify Mac app, then enter the password. This
costs real time and attention each morning. The goal is to have this happen automatically
the moment the Mac is unlocked, so Mail and Canvas are already
authenticated by the time the user looks at the screen.

## Goals
- Trigger automatically on screen unlock (not a fixed clock time — see
  Constraints for why).
- Open Safari to `mail.google.com` and `umich.instructure.com` at once.
- Drive Canvas's Okta login to completion: submit the autofilled
  username, click "Yes, it's me" in the Okta Verify Mac app (a plain
  approve button, no code or number involved), then type the UMich
  password.
- Leave Mail alone after that — completing Canvas's challenge authorizes
  the shared Okta SSO session, so Mail loads on its own.

## Non-goals
- No phone interaction — everything happens via the Okta Verify Mac app
  and Safari, on this machine only.
- No fixed-time scheduled wake (e.g. "8am"). Real sleep runs no code, and
  waking a lid-closed laptop on a schedule is unreliable without external
  power/display; the unlock trigger is the reliable version of the same
  idea and was confirmed sufficient.
- Not multi-account or multi-user — one person, one machine, one set of
  credentials.

## Anti-goals (would count as failure even if it "mostly works")
- Failing silently and leaving a tab stuck on a login page with no
  visible sign anything went wrong.
- Storing the UMich password in plain text anywhere on disk (script,
  config file, log).
- Trying to click through Safari's "Fill with Password" Touch ID /
  Mac-password prompt. That is a secure system dialog Apple deliberately
  shields from scripting — not something to route around.

## Constraints
- Must run as the logged-in user during an active, unlocked session —
  no code runs during real sleep, and no UI automation can act on a
  locked screen. Both are intentional OS security boundaries, not bugs
  to work around.
- Depends on the current layout of Okta's and Canvas's login pages and
  the Okta Verify app. If UMich's Okta tenant changes its page, the
  element-matching will need updating. Inherent to any UI-automation
  approach, not specific to this one.
- The UMich password will live in a dedicated macOS Keychain entry,
  readable by the script without a biometric prompt (a plain
  generic-password entry doesn't carry the Touch ID gate that Safari's
  own saved-website-passwords do). This is a deliberate, scoped
  trade-off — equivalent to what any auto-type password manager already
  does — and only matters to someone who already has access to the
  user's unlocked Mac session.

## Approaches considered
1. **Hammerspoon (chosen)** — free, open-source macOS automation tool.
   `hs.caffeinate.watcher` fires a real event the instant the screen
   unlocks (event-driven, no polling), and `hs.axuielement` (Accessibility
   API) can read Safari's page content and click elements in the Okta
   Verify app directly. Chosen for being free, built for exactly this
   trigger, and not requiring a polling loop (which matters for battery
   while awake).
2. **Plain AppleScript + launchd** — no extra software to install, but
   launchd has no native "screen unlocked" event, so a reliable version
   of this trigger would likely mean a polling script checking every few
   seconds — worse for battery than Hammerspoon's native event, for no
   real benefit.
3. **Keyboard Maestro** — paid (~$36), easiest GUI-based trigger setup,
   but a cost for something the free options already handle. Rejected on
   cost.

## Decided flow
1. Hammerspoon runs in the background (installs itself to start at
   login) and registers for the screen-unlock event via
   `hs.caffeinate.watcher`.
2. On unlock, it finds or creates (reusing an existing tab rather than
   always opening a new one, so tabs don't pile up across repeated
   unlocks in a day) two Safari tabs — `mail.google.com` and
   `umich.instructure.com` — and focuses the Canvas tab.
3. **Before doing anything else, it checks whether Canvas is already
   past login** (i.e. not sitting on an Okta page). The screen unlocks
   many times a day — lunch, stepping away, etc. — not just once each
   morning, and on every unlock after the first one Canvas is typically
   already authenticated. If so, the script does nothing further and
   raises no alert; the Okta flow below only runs when Canvas is
   actually sitting on a login page.
4. On Canvas's Okta page, the username is already autofilled, so the
   script sends Enter to submit it.
5. The Okta Verify Mac app pops up a window with a single "Yes, it's
   me" approve button — no code or number to match. The script switches
   to that app and clicks it.
6. Back in Safari, the password field appears. The script does **not**
   touch Safari's "Fill with Password" affordance. It clicks into the
   password field, confirms that field is actually focused (since the
   next step types blindly, as if from the keyboard, with no window
   scoping — worth checking focus immediately beforehand rather than
   assuming it), and uses simulated keystrokes (`hs.eventtap.keyStrokes`,
   not direct DOM value-setting — Okta's login widget is JS-driven and
   won't register a value set without real input events) to type the
   password read from the dedicated Keychain entry, then sends Enter.
7. Canvas finishes loading, authenticated. The already-open Mail tab
   picks up the same Okta SSO session and loads without a separate
   challenge — matching what the user already observes doing this
   manually (solving Canvas's challenge once is what unlocks Mail too).
8. Each wait (page load, approve button appearing, etc.) waits for the actual
   page/element to show up rather than a fixed delay, up to a generous
   timeout. If anything doesn't resolve — including the network not
   being back yet right after waking from real sleep — the script stops
   and raises a visible Hammerspoon alert rather than guessing or
   clicking blindly. Since the trigger fires on every unlock, a failed
   run isn't costly: the next unlock (or the user doing it manually once)
   recovers.

## Credential setup (one-time)
A generic Keychain entry (service `okta-automator`, account = UMich
NetID) holds the UMich password, read at runtime via the `security` CLI.
It is never written to a script file or log.

## What's left to the builder
- The exact Accessibility-tree element names/paths for the Okta password
  field and the Okta Verify app's "Yes, it's me" approve button — to be
  discovered by inspecting the live pages/app during implementation and
  testing on this machine.
- The one-time manual setup steps: installing Hammerspoon, granting it
  Accessibility permission in System Settings, and creating the Keychain
  entry.
- Reasonable timeout/retry values for each wait step (page load, number
  appearing, etc.).
