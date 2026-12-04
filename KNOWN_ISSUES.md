# Known Issues & Open Decisions

Record of decisions made during the build that weren't fully closed out,
plus the things a fresh code review flagged but weren't fixed. Kept here
so they survive past the chat session that produced them.

## Still unverified

The fully-automated path (`oktaAutomatorRunOnce` → `flow.run`) has never
run start-to-finish against a genuinely fresh, naturally-expired morning
session. Every proof so far — username recognition, the Okta Verify
factor-selection click, the `confirmButton` approve click, password
typing, landing on an authenticated Canvas dashboard — was driven by hand
in a private Safari window during testing, piece by piece, not through
one live unlock-triggered run. **The first real morning run after the
Okta session naturally expires is still the real end-to-end test.** If
anything stalls, Hammerspoon will show a visible alert naming the step
that failed — that's the signal to come back and fix something, not a
silent failure.

## Rulings made during the build (not re-litigated, but revisitable)

- Treated two plan-vs-actual test-count mismatches (8/8→9/9, 14/14→15/15)
  as arithmetic errors in the plan itself, not code bugs. No cost either way.
- `submitUsername` is a simple Enter-press after autofill — not
  generalized to also handle the private-window-only "U-M Login vs
  Guest" chooser click, since that chooser is normally skipped via a
  "remember my choice" cookie in the real browser. **Cost if wrong:** a
  real run stops with a visible `timeout_approve` alert, not a silent
  misbehavior.
- Declined to fix a flagged robustness issue where the Canvas tab is
  re-found by matching its URL against a pattern at each step, rather
  than holding one stable tab reference for the whole run. Fixing it
  properly means persisting a window/tab identity across separate
  AppleScript calls — a bigger restructure than was in scope. **Cost if
  wrong:** a timeout/alert, not a silent failure.
- Added `require("hs.ipc")` to `init.lua` so the `hs` CLI could drive/debug
  Hammerspoon from a terminal during testing. No cost — it's a local-only
  debugging channel, unrelated to the automation logic. Safe to remove.

## Deferred minors (flagged by review, not fixed)

- **Docs drift**: this README and the design doc describe approving a
  "Yes, it's me" prompt and visiting `umich.instructure.com` — both
  turned out to be inaccurate once tested live. The real approve button
  has no visible title at all (only an accessibility identifier,
  `confirmButton`), and Canvas actually resolves to `canvas.it.umich.edu`.
  `hammerspoon/init.lua`'s comments have the correct, current info; the
  prose docs don't yet.
- `setup/install.sh` passes the Keychain password as a `security` CLI
  argument, which is briefly visible to other local processes via `ps`,
  rather than via `security`'s own interactive prompt.
- `install.sh` accepts an empty password silently and never reads the
  entry back to confirm it was stored correctly — a typo there is only
  caught the next morning, not at setup time.
- The symlink-exists check in `install.sh` compares against an absolute
  path, so a relative-path symlink would be (harmlessly) treated as a
  foreign config and refused.
- No pre-check for Homebrew being missing entirely before `install.sh`
  tries to use it.
- `init.lua` has a leftover, inert `package.path` line left over from
  how the test suite loads modules — real Hammerspoon resolves requires
  through the `~/.hammerspoon` symlink instead, so the line does nothing
  there.
- The JS snippets built into AppleScript strings in `init.lua` aren't
  escaped — a future selector containing a `"` or `\` would silently
  break the script.
- No `.gitignore` for `.claude/`, `.superpowers/`, or the `Spoons/`
  directory Hammerspoon creates at runtime inside this repo.
- The automation blocks Hammerspoon's main thread for up to ~50 seconds
  in the worst case (multiple timeouts stacked). Accepted trade-off for
  keeping the core logic simple and testable, not considered a bug.
- The Keychain password lookup happens after the Okta Verify approval
  step, not before — if the Keychain entry is ever missing, a real
  approval gets used for nothing before the alert fires, instead of
  failing fast up front.
