# Okta Auto-Verify Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On every Mac screen unlock, automatically drive Canvas's Okta login (approve + password) to completion in Safari, so Canvas and Mail are already authenticated by the time the user looks at the screen — skipping cleanly when already logged in.

**Architecture:** A Hammerspoon (Lua) background script listens for the OS's screen-unlock event and runs a small state machine: check whether Canvas is already past login; if not, submit the autofilled username, click "Yes, it's me" in the Okta Verify Mac app, then type the UMich password (from a Keychain entry) into Safari's password field. The decision logic lives in pure, unit-tested Lua modules that take their real-world actions (AppleScript, Accessibility API, keystrokes) as injected functions; only the thin top-level wiring in `init.lua` touches real Hammerspoon/Safari/Okta Verify APIs, and that wiring is verified live on this machine rather than by unit test, since the spec explicitly defers exact UI selectors to live discovery.

**Tech Stack:** Hammerspoon (`hs.caffeinate.watcher`, `hs.osascript.applescript`, `hs.eventtap`, `hs.execute`, `hs.alert`), plain Lua 5.4 for logic + a hand-rolled test runner (no external test framework), macOS Keychain via the `security` CLI, Homebrew for installing Hammerspoon and Lua.

**Spec:** `/Users/ianchoi/okta automator/okta-automator-design.md`

## Global Constraints

- Trigger is the screen-unlock event (`hs.caffeinate.watcher`), never a fixed-clock schedule.
- No code runs during real sleep and no UI automation acts on a locked screen — both are accepted OS boundaries, not things to route around.
- The UMich password is never written to any script, config file, or log — only read at runtime from a macOS Keychain generic-password entry.
- Never touch Safari's "Fill with Password" Touch ID / Mac-password dialog.
- On any unexpected state (timeout, missing credential, lost focus), stop and show a visible Hammerspoon alert — never fail silently, never guess or click blindly.
- Reuse existing Safari tabs for `mail.google.com` / `umich.instructure.com` rather than always opening new ones.
- Skip the whole Okta flow with no alert when Canvas is already past login.
- This repo (`github.com/iankchoi/okta-automator`) is **public** — never commit the user's real UMich NetID, password, or other personal identifiers. The Keychain entry's service and account are both the generic string `okta-automator`, not the real NetID.

## Review Focus

- Screen unlocks many times a day (lunch, stepping away), not just once each morning — on every unlock after the first, Canvas is typically already authenticated, and the flow must no-op silently rather than re-attempt login or alert. (Task 3)
- The Keychain entry is missing or empty (setup never run, or entry deleted) — the flow must alert and abort rather than typing an empty or garbage password. (Task 3)
- The approve button or password field never appears within a timeout (e.g. network not reconnected yet right after waking from sleep) — the flow must alert with a message identifying which step timed out, not hang indefinitely. (Task 3)
- The password field exists but isn't actually focused when keystrokes are about to be sent (focus landed elsewhere) — the flow must verify focus and abort rather than typing the password into the wrong place. (Task 3)
- `~/.hammerspoon` already exists from unrelated prior config — the install script must detect this and refuse to overwrite rather than silently clobbering it. (Task 5)

---

## Task 1: Pure state/decision helpers (`state.lua`)

**Files:**
- Create: `hammerspoon/okta_automator/state.lua`
- Create: `tests/run.lua`
- Create: `tests/state_spec.lua`

**Interfaces:**
- Produces:
  - `state.isLoginPage(url: string, pattern: string) -> boolean` — true if `url` (lowercased) contains `pattern`.
  - `state.waitFor(predicate: function() -> boolean, opts: { intervalSec: number, timeoutSec: number, sleep: function(seconds: number) }) -> boolean` — polls `predicate()`, calling `opts.sleep(opts.intervalSec)` between checks, tracking elapsed time as `iterations * intervalSec` (not wall-clock) so it's testable with a no-op `sleep`. Returns `true` as soon as `predicate()` returns true, `false` once elapsed time would exceed `timeoutSec`.

- [ ] **Step 1: Confirm a Lua interpreter is available**

Run: `which lua || brew install lua`
Expected: a `lua` binary is on PATH afterward (`lua -v` prints a version).

- [ ] **Step 2: Write the failing tests**

```lua
-- tests/state_spec.lua
package.path = "./hammerspoon/?.lua;./hammerspoon/?/init.lua;" .. package.path
local state = require("okta_automator.state")

local tests = {}

function tests.test_isLoginPage_true_for_okta_url()
  assert(state.isLoginPage("https://login.okta.umich.edu/signin?x=1", "okta") == true)
end

function tests.test_isLoginPage_false_for_canvas_dashboard_url()
  assert(state.isLoginPage("https://umich.instructure.com/courses/12345", "okta") == false)
end

function tests.test_waitFor_returns_true_when_predicate_becomes_true()
  local calls = 0
  local ok = state.waitFor(
    function() calls = calls + 1; return calls >= 3 end,
    { intervalSec = 1, timeoutSec = 10, sleep = function(_) end }
  )
  assert(ok == true)
  assert(calls == 3)
end

function tests.test_waitFor_returns_false_after_timeout()
  local ok = state.waitFor(
    function() return false end,
    { intervalSec = 1, timeoutSec = 3, sleep = function(_) end }
  )
  assert(ok == false)
end

return tests
```

- [ ] **Step 3: Write the test runner**

```lua
-- tests/run.lua
local specFiles = { "tests/state_spec.lua" }

local total, failed = 0, 0
for _, path in ipairs(specFiles) do
  local tests = dofile(path)
  for name, fn in pairs(tests) do
    total = total + 1
    local ok, err = pcall(fn)
    if ok then
      print("PASS " .. path .. ":" .. name)
    else
      failed = failed + 1
      print("FAIL " .. path .. ":" .. name .. " -- " .. tostring(err))
    end
  end
end
print(string.format("%d/%d passed", total - failed, total))
if failed > 0 then os.exit(1) end
```

- [ ] **Step 4: Run tests to verify they fail**

Run: `lua tests/run.lua`
Expected: FAIL — `module 'okta_automator.state' not found`

- [ ] **Step 5: Implement `state.lua`**

File: `hammerspoon/okta_automator/state.lua`. Implement `isLoginPage` and `waitFor` exactly as specified in Interfaces above (lowercase substring match for `isLoginPage`; loop-with-injected-sleep for `waitFor`, elapsed tracked by `iterations * intervalSec`).

- [ ] **Step 6: Run tests to verify they pass**

Run: `lua tests/run.lua`
Expected: `4/4 passed`

- [ ] **Step 7: Commit**

```bash
git add hammerspoon/okta_automator/state.lua tests/run.lua tests/state_spec.lua
git commit -m "feat: add state.isLoginPage and state.waitFor with tests"
```

---

## Task 2: Keychain helper (`keychain.lua`)

**Files:**
- Create: `hammerspoon/okta_automator/keychain.lua`
- Create: `tests/keychain_spec.lua`
- Modify: `tests/run.lua` — add `"tests/keychain_spec.lua"` to `specFiles`

**Interfaces:**
- Produces:
  - `keychain.buildFindCommand(service: string, account: string) -> string` — returns `security find-generic-password -w -s '<service>' -a '<account>'`, single-quoting both values and escaping any embedded single quote as `'\''`.
  - `keychain.getPassword(exec: function(cmd: string) -> (output: string, ok: boolean), service: string, account: string) -> (password: string|nil, err: string|nil)` — calls `exec(buildFindCommand(service, account))`; trims trailing whitespace/newline from `output`; if `ok` is false or the trimmed output is empty, returns `nil, "<error message mentioning the Keychain lookup failed>"`; otherwise returns `trimmed_output, nil`.

- [ ] **Step 1: Write the failing tests**

```lua
-- tests/keychain_spec.lua
package.path = "./hammerspoon/?.lua;./hammerspoon/?/init.lua;" .. package.path
local keychain = require("okta_automator.keychain")

local tests = {}

function tests.test_buildFindCommand_simple()
  local cmd = keychain.buildFindCommand("okta-automator", "okta-automator")
  assert(cmd == "security find-generic-password -w -s 'okta-automator' -a 'okta-automator'", cmd)
end

function tests.test_buildFindCommand_escapes_quotes()
  local cmd = keychain.buildFindCommand("o'kta", "a'cct")
  assert(cmd:find("'o'\\''kta'", 1, true) ~= nil, cmd)
end

function tests.test_getPassword_returns_trimmed_password_on_success()
  local pw, err = keychain.getPassword(function(_) return "secret123\n", true end, "s", "a")
  assert(pw == "secret123")
  assert(err == nil)
end

function tests.test_getPassword_returns_nil_on_empty_output()
  local pw, err = keychain.getPassword(function(_) return "", true end, "s", "a")
  assert(pw == nil)
  assert(err ~= nil)
end

function tests.test_getPassword_returns_nil_on_exec_failure()
  local pw, err = keychain.getPassword(function(_) return "", false end, "s", "a")
  assert(pw == nil)
  assert(err ~= nil)
end

return tests
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `lua tests/run.lua`
Expected: FAIL — `module 'okta_automator.keychain' not found`

- [ ] **Step 3: Implement `keychain.lua`**

File: `hammerspoon/okta_automator/keychain.lua`, per the Interfaces block above.

- [ ] **Step 4: Run tests to verify they pass**

Run: `lua tests/run.lua`
Expected: `8/8 passed`

- [ ] **Step 5: Commit**

```bash
git add hammerspoon/okta_automator/keychain.lua tests/keychain_spec.lua tests/run.lua
git commit -m "feat: add keychain.buildFindCommand and keychain.getPassword with tests"
```

---

## Task 3: Orchestration flow (`flow.lua`)

**Files:**
- Create: `hammerspoon/okta_automator/flow.lua`
- Create: `tests/flow_spec.lua`
- Modify: `tests/run.lua` — add `"tests/flow_spec.lua"` to `specFiles`

**Interfaces:**
- Consumes: `state.waitFor` and `state.isLoginPage` from Task 1 (`require("okta_automator.state")`).
- Produces: `flow.run(actions: ActionsTable, opts: { approveTimeoutSec: number, passwordTimeoutSec: number, pollIntervalSec: number, sleep: function(seconds: number), oktaHostPattern: string }) -> status: string`, where `status` is one of: `"already_logged_in"`, `"ok"`, `"timeout_approve"`, `"timeout_password"`, `"missing_password"`, `"password_not_focused"`.

  `ActionsTable` fields (all required; later tasks build the real versions of these):
  ```
  actions.getCanvasURL()            -> string
  actions.submitUsername()
  actions.isApproveVisible()        -> boolean
  actions.clickApprove()
  actions.isPasswordFieldVisible()  -> boolean
  actions.focusPasswordField()
  actions.isPasswordFieldFocused()  -> boolean
  actions.getPassword()             -> (password: string|nil, err: string|nil)
  actions.typePassword(password: string)
  actions.alert(message: string)
  ```

  Call order on the happy path: `getCanvasURL` → `state.isLoginPage(url, opts.oktaHostPattern)` (false → return `"already_logged_in"`) → `submitUsername` → wait (`state.waitFor`, `opts.approveTimeoutSec`) on `isApproveVisible` (timeout → alert, return `"timeout_approve"`) → `clickApprove` → wait (`opts.passwordTimeoutSec`) on `isPasswordFieldVisible` (timeout → alert, return `"timeout_password"`) → `focusPasswordField` → check `isPasswordFieldFocused` (false → alert, return `"password_not_focused"`) → `getPassword` (nil → alert, return `"missing_password"`) → `typePassword(password)` → return `"ok"`. `alert` is called exactly once, with a message naming the step that failed, on every non-`"ok"`/non-`"already_logged_in"` exit, and never otherwise.

- [ ] **Step 1: Write the failing tests**

```lua
-- tests/flow_spec.lua
package.path = "./hammerspoon/?.lua;./hammerspoon/?/init.lua;" .. package.path
local flow = require("okta_automator.flow")

local function fakeActions(overrides)
  local calls = {}
  local a = {
    getCanvasURL = function() return "https://umich.instructure.com/courses/1" end,
    submitUsername = function() table.insert(calls, "submitUsername") end,
    isApproveVisible = function() return true end,
    clickApprove = function() table.insert(calls, "clickApprove") end,
    isPasswordFieldVisible = function() return true end,
    focusPasswordField = function() table.insert(calls, "focusPasswordField") end,
    isPasswordFieldFocused = function() return true end,
    getPassword = function() return "secret123", nil end,
    typePassword = function(pw) table.insert(calls, "typePassword:" .. pw) end,
    alert = function(msg) table.insert(calls, "alert:" .. msg) end,
  }
  for k, v in pairs(overrides or {}) do a[k] = v end
  return a, calls
end

local opts = { approveTimeoutSec = 1, passwordTimeoutSec = 1, pollIntervalSec = 0.1, sleep = function(_) end, oktaHostPattern = "okta" }

local tests = {}

function tests.test_already_logged_in_skips_everything()
  local actions, calls = fakeActions({
    getCanvasURL = function() return "https://umich.instructure.com/courses/1" end,
  })
  local status = flow.run(actions, opts)
  assert(status == "already_logged_in", status)
  assert(#calls == 0, "expected no actions called")
end

function tests.test_happy_path_calls_in_order()
  local actions, calls = fakeActions({
    getCanvasURL = function() return "https://login.okta.umich.edu/signin" end,
  })
  local status = flow.run(actions, opts)
  assert(status == "ok", status)
  assert(calls[1] == "submitUsername", calls[1])
  assert(calls[2] == "clickApprove", calls[2])
  assert(calls[3] == "focusPasswordField", calls[3])
  assert(calls[4] == "typePassword:secret123", calls[4])
end

function tests.test_approve_timeout_alerts_and_stops()
  local actions, calls = fakeActions({
    getCanvasURL = function() return "https://login.okta.umich.edu/signin" end,
    isApproveVisible = function() return false end,
  })
  local status = flow.run(actions, opts)
  assert(status == "timeout_approve", status)
  assert(#calls == 2, "expected submitUsername then alert, got " .. #calls)
  assert(calls[1] == "submitUsername", calls[1])
  assert(calls[2]:find("alert:", 1, true) == 1, calls[2])
  assert(calls[2]:lower():find("approve", 1, true) ~= nil, calls[2])
end

function tests.test_password_field_timeout_alerts_and_stops()
  local actions, calls = fakeActions({
    getCanvasURL = function() return "https://login.okta.umich.edu/signin" end,
    isPasswordFieldVisible = function() return false end,
  })
  local status = flow.run(actions, opts)
  assert(status == "timeout_password", status)
  assert(#calls == 3, "expected submitUsername, clickApprove, alert, got " .. #calls)
  assert(calls[1] == "submitUsername", calls[1])
  assert(calls[2] == "clickApprove", calls[2])
  assert(calls[3]:find("alert:", 1, true) == 1, calls[3])
  assert(calls[3]:lower():find("password", 1, true) ~= nil, calls[3])
end

function tests.test_missing_password_alerts_and_stops()
  local actions, calls = fakeActions({
    getCanvasURL = function() return "https://login.okta.umich.edu/signin" end,
    getPassword = function() return nil, "not found in keychain" end,
  })
  local status = flow.run(actions, opts)
  assert(status == "missing_password", status)
  assert(#calls == 4, "expected submitUsername, clickApprove, focusPasswordField, alert, got " .. #calls)
  assert(calls[1] == "submitUsername", calls[1])
  assert(calls[2] == "clickApprove", calls[2])
  assert(calls[3] == "focusPasswordField", calls[3])
  assert(calls[4]:find("alert:", 1, true) == 1, calls[4])
end

function tests.test_password_not_focused_aborts()
  local actions, calls = fakeActions({
    getCanvasURL = function() return "https://login.okta.umich.edu/signin" end,
    isPasswordFieldFocused = function() return false end,
  })
  local status = flow.run(actions, opts)
  assert(status == "password_not_focused", status)
  assert(#calls == 4, "expected submitUsername, clickApprove, focusPasswordField, alert, got " .. #calls)
  assert(calls[1] == "submitUsername", calls[1])
  assert(calls[2] == "clickApprove", calls[2])
  assert(calls[3] == "focusPasswordField", calls[3])
  assert(calls[4]:find("alert:", 1, true) == 1, calls[4])
end

return tests
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `lua tests/run.lua`
Expected: FAIL — `module 'okta_automator.flow' not found`

- [ ] **Step 3: Implement `flow.lua`**

File: `hammerspoon/okta_automator/flow.lua`. Implement `M.run(actions, opts)` per the call order and status strings specified in Interfaces above: use `state.isLoginPage(actions.getCanvasURL(), opts.oktaHostPattern)` for the initial already-logged-in check, and `state.waitFor` (with `opts.pollIntervalSec`/`opts.sleep`) for the two wait points — `opts.approveTimeoutSec` for the approve wait, `opts.passwordTimeoutSec` for the password-field wait.

- [ ] **Step 4: Run tests to verify they pass**

Run: `lua tests/run.lua`
Expected: `14/14 passed`

- [ ] **Step 5: Commit**

```bash
git add hammerspoon/okta_automator/flow.lua tests/flow_spec.lua tests/run.lua
git commit -m "feat: add flow.run orchestration with tests for login/timeout/focus branches"
```

---

## Task 4: Real Hammerspoon wiring (`init.lua`)

**Files:**
- Create: `hammerspoon/init.lua`

**Interfaces:**
- Consumes: `flow.run(actions, opts)` from Task 3; `keychain.buildFindCommand`/`keychain.getPassword` from Task 2.
- Produces: a running `hs.caffeinate.watcher` and a global `_G.oktaAutomatorRunOnce()` function for manual invocation from the Hammerspoon console during verification. Nothing else depends on this file.

This task has no automated tests — it is live glue against Safari, the Okta Verify app, and macOS Keychain, and the spec explicitly defers exact UI selectors to live discovery on this machine. It is verified manually in Step 3 below and again, end-to-end, in Task 6.

- [ ] **Step 1: Implement `hammerspoon/init.lua`**

Build the real `actions` table and wire it up:

- Constants at top: `local OKTA_HOST_PATTERN = "okta"`, `local KEYCHAIN_SERVICE = "okta-automator"`, `local KEYCHAIN_ACCOUNT = "okta-automator"` (generic placeholder — never the real NetID, per Global Constraints), and timeout/poll constants (`approveTimeoutSec`, `passwordTimeoutSec`, `pollIntervalSec` — reasonable starting values such as 20, 20, 0.5; these are tuned live in Task 6, not fixed here).
- `require("okta_automator.flow")` and `require("okta_automator.keychain")` (set `package.path` to include this directory first, same pattern as the test specs).
- `ensureTabs()`: via `hs.osascript.applescript`, find-or-create a Safari tab whose URL contains `"instructure.com"` (open `https://umich.instructure.com` if none found) and one containing `"mail.google.com"` (open `https://mail.google.com` if none found); bring the Canvas tab to front. Return the Canvas tab's current URL.
- Real `actions` table:
  - `getCanvasURL`: returns the URL captured by the most recent `ensureTabs()` call.
  - `submitUsername`: activate Safari, `hs.eventtap.keyStroke({}, "return")`.
  - `isApproveVisible` / `clickApprove`: use `hs.application.find("Okta Verify")` plus AppleScript/`hs.axuielement` to detect and click the "Yes, it's me" button. Exact element path to be confirmed live in Step 3/Task 6 — start with `tell application "System Events" to tell process "Okta Verify" to click button "Yes, it's me" of window 1` guarded by a check that the process and window exist.
  - `isPasswordFieldVisible` / `isPasswordFieldFocused` / `focusPasswordField`: use `do JavaScript` in the Canvas tab (`document.querySelector('input[type="password"]')` for visibility, `document.activeElement.type === 'password'` for focus, `.focus()` to focus it) — then additionally activate Safari and select the Canvas tab so OS-level keyboard focus actually reaches that field before any keystrokes are sent.
  - `getPassword`: `keychain.getPassword(function(cmd) return hs.execute(cmd, true) end, KEYCHAIN_SERVICE, KEYCHAIN_ACCOUNT)`.
  - `typePassword(password)`: `hs.eventtap.keyStrokes(password); hs.eventtap.keyStroke({}, "return")`.
  - `alert(message)`: `hs.alert.show(message, 5)`.
- `_G.oktaAutomatorRunOnce = function() ensureTabs(); return flow.run(actions, opts) end`
- `local oktaWatcher = hs.caffeinate.watcher.new(function(event) if event == hs.caffeinate.watcher.screensDidUnlock then oktaAutomatorRunOnce() end end); oktaWatcher:start()`

- [ ] **Step 2: Syntax-check the file**

Run: `lua -e "package.path='./hammerspoon/?.lua;./hammerspoon/?/init.lua;'..package.path; loadfile('hammerspoon/init.lua')" ` (this only parses the file; it will error on undefined `hs` global if actually executed outside Hammerspoon — that's expected and fine, we're just checking for Lua syntax errors, not running it).
Expected: no syntax error reported.

- [ ] **Step 3: Manual smoke test (requires Task 5's setup to be done first for the symlink to exist)**

Once `~/.hammerspoon` is symlinked to this repo's `hammerspoon/` directory (Task 5) and Hammerspoon has Accessibility permission, open the Hammerspoon console and run `oktaAutomatorRunOnce()` while already logged into Canvas. Expected: it returns `"already_logged_in"` and does nothing else (no tabs opened beyond what's already there, no alert).

- [ ] **Step 4: Commit**

```bash
git add hammerspoon/init.lua
git commit -m "feat: wire real Safari/Okta Verify/Keychain actions to flow.run on screen unlock"
```

---

## Task 5: One-time setup script + README

**Files:**
- Create: `setup/install.sh`
- Create: `README.md`

**Interfaces:**
- Consumes: nothing from earlier tasks (operates on the filesystem/Keychain, not the Lua modules).
- Produces: `~/.hammerspoon` symlinked to this repo's `hammerspoon/` directory, Hammerspoon installed, and a Keychain entry for `okta-automator`/`okta-automator` — all of which Task 4's `init.lua` depends on to actually run.

- [ ] **Step 1: Write `setup/install.sh`**

The script must, in order:
1. Determine the repo's absolute directory (`cd "$(dirname "$0")/.." && pwd`).
2. Check for Hammerspoon (`brew list --cask hammerspoon`); if missing, `brew install --cask hammerspoon`.
3. Check whether `~/.hammerspoon` already exists. If it exists and is **not** already a symlink pointing at this repo's `hammerspoon/` directory, print an error explaining that an existing Hammerspoon config was found and won't be overwritten, and exit 1 without touching it. If it doesn't exist, `ln -s "<repo>/hammerspoon" "$HOME/.hammerspoon"`.
4. Prompt for the UMich password with `read -s -p "UMich Okta password: " pw; echo` (never echoed), then run `security add-generic-password -U -s "okta-automator" -a "okta-automator" -w "$pw"`, then `unset pw`.
5. Print next steps: open `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility` (via `open "..."`) and tell the user to enable Hammerspoon there, then reload Hammerspoon's config.

- [ ] **Step 2: Make it executable**

Run: `chmod +x setup/install.sh`

- [ ] **Step 3: Write `README.md`**

Short description of what this does (mirrors the design doc's Intent section), a link to `okta-automator-design.md`, and the setup instructions: run `./setup/install.sh` **yourself, directly in Terminal** (not by pasting your password into a chat with any assistant), then enable Hammerspoon's Accessibility permission when it opens.

- [ ] **Step 4: Verification — hand off to the user**

This step must be run by the user themselves in their own Terminal, not by an agent's tool execution, so the real UMich password is typed directly into `security`/Keychain without ever appearing in a chat transcript. Ask the user to run `./setup/install.sh` and confirm it completes without the "existing config found" error, and that `security find-generic-password -w -s okta-automator -a okta-automator` (run by them) prints their password back.

- [ ] **Step 5: Commit**

```bash
git add setup/install.sh README.md
git commit -m "feat: add one-time setup script and README"
```

---

## Task 6: End-to-end live verification

**Files:** none (no code changes expected unless live testing surfaces a selector fix, in which case the fix lands in `hammerspoon/init.lua`).

**Interfaces:** none — this task exercises the whole system built in Tasks 1–5.

- [ ] **Step 1: Confirm one-time setup is complete**

Task 5 has been run by the user, Hammerspoon has Accessibility permission, and `~/.hammerspoon` is symlinked to this repo.

- [ ] **Step 2: Reload Hammerspoon's config**

Via the Hammerspoon menu-bar icon → "Reload Config", or `hs -c "hs.reload()"` if the `hs` CLI is installed.
Expected: no load errors in the Hammerspoon console.

- [ ] **Step 3: Re-run the already-logged-in smoke test**

Same as Task 4 Step 3: `oktaAutomatorRunOnce()` from the console while already authenticated returns `"already_logged_in"`.

- [ ] **Step 4: Force a fresh login and do a real lock/unlock cycle**

Signing out of Canvas alone usually isn't enough — the underlying Okta
session cookie can outlive that and silently re-authenticate with no
prompt at all. To force a genuine fresh login (including the Verify
approve step), either clear Safari's cookies for the Okta/UM login
domain, or use Okta's actual sign-out link on the Okta dashboard (not
just Canvas's logout), or wait for the session to expire naturally.
Once a real login page is showing, lock the Mac and unlock it. Observe
whether Safari opens/focuses the right tabs, the Okta Verify approve
click fires, and the password gets typed and submitted, landing on an
authenticated Canvas with Mail also loaded. This genuinely-fresh-login
case only needs to be exercised enough times to get the selectors
right — once correct, it keeps working on its own each morning, since
that's exactly when the real session naturally expires anyway. The
non-Verify parts (tab handling, username submit, password-field JS) can
be inspected and fixed anytime, including in a private Safari window
where there's never a session to begin with.

- [ ] **Step 5: Fix any selector mismatches found live**

If `isApproveVisible`/`clickApprove` or the password-field JS selectors in `init.lua` don't match the real live UI, adjust them directly (this is the live discovery the design doc deferred to the builder) and repeat Step 4 until a full unlock cycle completes without manual intervention.

- [ ] **Step 6: Commit any fixes**

```bash
git add hammerspoon/init.lua
git commit -m "fix: adjust Okta Verify / password-field selectors based on live testing"
```
