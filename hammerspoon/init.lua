package.path = "./hammerspoon/?.lua;./hammerspoon/?/init.lua;" .. package.path

require("hs.ipc")

-- install.sh's AppleScript-based login item registration silently failed
-- on this machine (legacy System Events "make login item" vs. modern
-- Login Items management) — this is the real, supported API and it
-- self-heals every config load/reload, so a reinstall or an
-- accidentally-unchecked login item fixes itself on the next reload.
if not hs.autoLaunch() then
  hs.autoLaunch(true)
end

local flow = require("okta_automator.flow")
local keychain = require("okta_automator.keychain")

-- Generic placeholders, never the real NetID (this repo is public).
local KEYCHAIN_SERVICE = "okta-automator"
local KEYCHAIN_ACCOUNT = "okta-automator"
local OKTA_HOST_PATTERN = "okta"

-- Starting values; tuned live against the real pages in Task 6.
local opts = {
  approveTimeoutSec = 20,
  passwordTimeoutSec = 20,
  loginTimeoutSec = 15,
  pollIntervalSec = 0.5,
  sleep = function(seconds) hs.timer.usleep(seconds * 1000000) end,
  oktaHostPattern = OKTA_HOST_PATTERN,
}

local function runAppleScript(script)
  return hs.osascript.applescript(script)
end

-- hs.alert.show is a 5-second on-screen toast with no record once it fades —
-- every failure/success also gets appended here so a missed toast still
-- leaves durable evidence of what actually happened on a given morning.
local LOG_PATH = os.getenv("HOME") .. "/Library/Logs/okta-automator.log"

local function appendLog(line)
  local f = io.open(LOG_PATH, "a")
  if f then
    f:write(os.date("%Y-%m-%d %H:%M:%S") .. " " .. line .. "\n")
    f:close()
  end
end

-- Safari profile windows expose their profile in the AppleScript `name`
-- property as "<Profile> — <page title>" (confirmed live) — there is no
-- dedicated scripting property for it. Every lookup below is scoped to
-- this window specifically so a Personal-profile window that happens to
-- be frontmost (or holds its own stray Canvas/Mail tab) is never touched.
local SAFARI_PROFILE_NAME = "Michigan"

local FIND_PROFILE_WINDOW = [[
  set profileWindow to missing value
  repeat with w in windows
    if (name of w) starts with "]] .. SAFARI_PROFILE_NAME .. [[ — " then
      set profileWindow to w
      exit repeat
    end if
  end repeat
]]

-- Canvas resolves umich.instructure.com -> canvas.it.umich.edu; match both
-- so an already-settled tab is still recognized as "the Canvas tab" on reuse.
local FIND_CANVAS_TAB = FIND_PROFILE_WINDOW .. [[
  set targetTab to missing value
  if profileWindow is not missing value then
    repeat with t in tabs of profileWindow
      if (URL of t contains "instructure.com") or (URL of t contains "canvas.it.umich.edu") then
        set targetTab to t
        exit repeat
      end if
    end repeat
  end if
]]

-- Safari has no scripting property to create a window in a specific
-- profile, so a missing profile window is created via its File-menu
-- command ("New Michigan Window") through the Accessibility API instead —
-- confirmed live to be named exactly this given SAFARI_PROFILE_NAME.
local function profileWindowExists()
  local ok, count = runAppleScript([[
    tell application "Safari"
      set n to 0
      repeat with w in windows
        if (name of w) starts with "]] .. SAFARI_PROFILE_NAME .. [[ — " then set n to n + 1
      end repeat
      return n
    end tell
  ]])
  return ok and count ~= nil and count > 0
end

local function clickNewProfileWindowMenuItem()
  local app = hs.application.find("Safari")
  if not app then return false end
  local axApp = hs.axuielement.applicationElement(app)
  local menuBar = axApp and axApp.AXMenuBar
  if not menuBar then return false end
  for _, menu in ipairs(menuBar.AXChildren or {}) do
    if menu.AXTitle == "File" then
      for _, item in ipairs((menu.AXChildren[1] or {}).AXChildren or {}) do
        if item.AXTitle == "New " .. SAFARI_PROFILE_NAME .. " Window" then
          item:performAction("AXPress")
          return true
        end
      end
    end
  end
  return false
end

local function ensureProfileWindow()
  if profileWindowExists() then return true end
  hs.application.launchOrFocus("Safari")
  hs.timer.usleep(500000)
  if not clickNewProfileWindowMenuItem() then return false end
  for _ = 1, 20 do
    if profileWindowExists() then return true end
    hs.timer.usleep(200000)
  end
  return false
end

-- Deliberately does not activate Safari or select any tab as current — the
-- common case (already logged in) must be a true no-op, not a focus-yank or
-- a reselect that can wake/reload a suspended tab and lose in-page state.
-- Only a freshly created tab needs the settle-wait, since reading a URL
-- off an existing, already-loaded tab needs no delay.
local function ensureTabs()
  if not ensureProfileWindow() then
    return false, nil
  end
  local script = [[
    tell application "Safari"
  ]] .. FIND_CANVAS_TAB .. [[
      set isNewCanvasTab to false
      if targetTab is missing value then
        -- `count of tabs of w` and indexed `tab 1 of w` are unreliable in
        -- Safari's AppleScript dictionary (confirmed live: both can return
        -- 0/missing even on a window with a real tab) — only direct
        -- `repeat ... in tabs of w` iteration is reliable, so counting is
        -- done the same way every other tab lookup in this file already
        -- does it, never via `count of` or positional indexing.
        set blankTabCount to 0
        set onlyTab to missing value
        repeat with t in tabs of profileWindow
          set blankTabCount to blankTabCount + 1
          set onlyTab to t
        end repeat
        -- Reuse the window's own tab as the Canvas tab whenever that tab is
        -- still just Safari's default blank page, rather than always adding
        -- a new one — covers both "we just created this window" and "Safari
        -- had already auto-restored a blank window for this profile before
        -- we checked" (confirmed live: which one happens is a timing race,
        -- not something this script controls), so a fresh/blank window
        -- reliably ends up with 2 tabs, not 3.
        if blankTabCount = 1 and (URL of onlyTab) is "favorites://" then
          set targetTab to onlyTab
          set URL of targetTab to "https://umich.instructure.com"
        else
          tell profileWindow to set targetTab to make new tab with properties {URL:"https://umich.instructure.com"}
        end if
        set isNewCanvasTab to true
      end if
      set mailTab to missing value
      repeat with t in tabs of profileWindow
        if (URL of t contains "mail.google.com") then
          set mailTab to t
          exit repeat
        end if
      end repeat
      if mailTab is missing value then
        tell profileWindow to set mailTab to make new tab with properties {URL:"https://mail.google.com"}
      end if
      if isNewCanvasTab then
        set prevURL to ""
        repeat 30 times
          delay 0.3
          set curURL to URL of targetTab
          set settled to false
          try
            if (do JavaScript "document.readyState" in targetTab) is "complete" then
              if curURL is prevURL then
                set settled to true
              end if
            end if
          end try
          set prevURL to curURL
          if settled then exit repeat
        end repeat
      end if
      -- Safari sometimes opens/restores a second, unrelated window for the
      -- same profile around the same time as the one just set up above —
      -- confirmed live: a separate "<Profile> — Start Page" window holding
      -- only the default blank tab. Close any such stray window so only the
      -- Canvas/Mail window remains. Narrowly scoped to single-tab windows
      -- still on the default blank page, so a window with real content is
      -- never touched even if its name happens to match the profile.
      delay 0.5
      repeat with w in windows
        if w is not profileWindow and (name of w) starts with "]] .. SAFARI_PROFILE_NAME .. [[ — " then
          set strayTabCount to 0
          set strayOnlyTab to missing value
          repeat with t in tabs of w
            set strayTabCount to strayTabCount + 1
            set strayOnlyTab to t
          end repeat
          if strayTabCount = 1 and (URL of strayOnlyTab) is "favorites://" then
            close w
          end if
        end if
      end repeat
      return URL of targetTab
    end tell
  ]]
  return runAppleScript(script)
end

local function canvasJS(js)
  local script = [[
    tell application "Safari"
  ]] .. FIND_CANVAS_TAB .. [[
      if targetTab is missing value then return "NO_TAB"
      return do JavaScript "]] .. js .. [[" in targetTab
    end tell
  ]]
  return runAppleScript(script)
end

local lastCanvasURL = nil

local actions = {}

actions.getCanvasURL = function()
  return lastCanvasURL or ""
end

actions.submitUsername = function()
  local script = [[
    tell application "Safari"
  ]] .. FIND_CANVAS_TAB .. [[
      if targetTab is missing value then return
      set current tab of (first window whose tabs contains targetTab) to targetTab
      activate
    end tell
  ]]
  runAppleScript(script)
  hs.timer.usleep(300000)
  hs.eventtap.keyStroke({}, "return")
end

-- The approve button has no visible title ("Yes, it's me" is not real UI
-- text) — it's only identifiable via its accessibility identifier,
-- confirmed live by inspecting the real window's AX tree.
local function oktaVerifyConfirmButton()
  local app = hs.application.find("Okta Verify")
  if not app then return nil end
  local win = app:allWindows()[1]
  if not win then return nil end
  local axWin = hs.axuielement.windowElement(win)
  if not axWin then return nil end
  local children = axWin.AXChildren
  if not children then return nil end
  for _, c in ipairs(children) do
    if c.AXIdentifier == "confirmButton" then
      return c
    end
  end
  return nil
end

-- Okta sometimes shows a factor-selection screen ("Okta Verify" vs
-- "Password" tiles) before sending the approve push at all — confirmed
-- live. Click it at most once per run; it's a no-op if the screen isn't
-- showing (button not found) or the push has already arrived.
local factorClicked = false

local function clickOktaVerifyFactorIfPresent()
  local script = [[
    tell application "Safari"
  ]] .. FIND_CANVAS_TAB .. [[
      if targetTab is missing value then return false
      return do JavaScript "(function(){var b=Array.from(document.querySelectorAll('button')).find(function(e){return e.innerText.indexOf('Okta FastPass')>=0});if(b){b.click();return true;}return false;})()" in targetTab
    end tell
  ]]
  local ok, result = runAppleScript(script)
  return ok and result == true
end

actions.isApproveVisible = function()
  if oktaVerifyConfirmButton() ~= nil then
    return true
  end
  if not factorClicked then
    factorClicked = true
    clickOktaVerifyFactorIfPresent()
  end
  return false
end

actions.clickApprove = function()
  local btn = oktaVerifyConfirmButton()
  if btn then
    btn:performAction("AXPress")
  end
end

actions.isPasswordFieldVisible = function()
  -- offsetParent check excludes hidden password-manager decoy fields
  -- that querySelector alone would match.
  local ok, result = canvasJS([[(function(){var p=document.querySelector('input[type=password]');return !!p && p.offsetParent !== null;})()]])
  return ok and result == true
end

actions.focusPasswordField = function()
  local script = [[
    tell application "Safari"
  ]] .. FIND_CANVAS_TAB .. [[
      if targetTab is missing value then return
      set current tab of (first window whose tabs contains targetTab) to targetTab
      activate
      do JavaScript "var p = document.querySelector('input[type=password]'); if (p) { p.focus(); }" in targetTab
    end tell
  ]]
  runAppleScript(script)
end

actions.isPasswordFieldFocused = function()
  -- DOM focus alone isn't enough — confirm Safari also has real OS-level
  -- keyboard focus before the caller sends system-wide keystrokes.
  local frontmost = hs.application.frontmostApplication()
  if not frontmost or frontmost:name() ~= "Safari" then
    return false
  end
  local ok, result = canvasJS([[document.activeElement && document.activeElement.type === 'password']])
  return ok and result == true
end

actions.getPassword = function()
  return keychain.getPassword(function(cmd) return hs.execute(cmd, true) end, KEYCHAIN_SERVICE, KEYCHAIN_ACCOUNT)
end

actions.typePassword = function(password)
  hs.eventtap.keyStrokes(password)
  hs.eventtap.keyStroke({}, "return")
end

actions.isLoginComplete = function()
  local script = [[
    tell application "Safari"
  ]] .. FIND_CANVAS_TAB .. [[
      if targetTab is missing value then return "NO_TAB"
      return URL of targetTab
    end tell
  ]]
  local ok, url = runAppleScript(script)
  if not ok or not url or url == "NO_TAB" then
    return false
  end
  return url:lower():find(OKTA_HOST_PATTERN, 1, true) == nil
end

actions.alert = function(message)
  hs.alert.show(message, 5)
  appendLog(message)
end

-- Best-effort, depth-limited AX tree dump for forensic logging only — never
-- used to drive automation decisions, so loose pcall-everything is fine
-- here even though it wouldn't be for the real click-finding logic above.
local function dumpAXTree(element, depth, maxDepth)
  if not element or depth > maxDepth then return "" end
  local okRole, role = pcall(function() return element.AXRole end)
  local okId, identifier = pcall(function() return element.AXIdentifier end)
  local okTitle, title = pcall(function() return element.AXTitle end)
  local line = string.rep("  ", depth)
    .. "role=" .. tostring(okRole and role or "?")
    .. " id=" .. tostring(okId and identifier or "?")
    .. " title=" .. tostring(okTitle and title or "?")
  local lines = { line }
  local okChildren, children = pcall(function() return element.AXChildren end)
  if okChildren and children then
    for _, c in ipairs(children) do
      table.insert(lines, dumpAXTree(c, depth + 1, maxDepth))
    end
  end
  return table.concat(lines, "\n")
end

-- Captured on an approve-button timeout so a stale `confirmButton`
-- AXIdentifier assumption (see KNOWN_ISSUES.md) shows up directly in the
-- log next time, instead of needing another live reproduction to diagnose.
local function dumpOktaVerifyState()
  local app = hs.application.find("Okta Verify")
  if not app then return "Okta Verify AX dump: app not running" end
  local win = app:allWindows()[1]
  if not win then return "Okta Verify AX dump: app running, no window" end
  local axWin = hs.axuielement.windowElement(win)
  if not axWin then return "Okta Verify AX dump: window found, no AX element" end
  return "Okta Verify AX dump:\n" .. dumpAXTree(axWin, 0, 4)
end

_G.oktaAutomatorRunOnce = function()
  factorClicked = false
  local ok, url = ensureTabs()
  if not ok or not url or url == "" then
    actions.alert("Okta auto-verify: could not set up the " .. SAFARI_PROFILE_NAME .. " Safari window/Canvas tab")
    hs.settings.set("oktaAutomator.lastResult", "cannot_determine_url")
    return "cannot_determine_url"
  end
  lastCanvasURL = url
  local result = flow.run(actions, opts)
  appendLog("run result: " .. tostring(result))
  if result == "timeout_approve" then
    appendLog(dumpOktaVerifyState())
  end
  hs.settings.set("oktaAutomator.lastResult", result)
  return result
end

-- Only the first unlock each morning should trigger this — not every
-- unlock all day. hs.settings persists across reloads/sleep so the
-- once-per-day mark survives a Hammerspoon config reload.
local MORNING_START_HOUR = 6
local MORNING_END_HOUR = 10 -- exclusive
local LAST_RUN_DATE_SETTING = "oktaAutomator.lastRunDate"

local function isWithinMorningWindow()
  local hour = os.date("*t").hour
  return hour >= MORNING_START_HOUR and hour < MORNING_END_HOUR
end

local function alreadyRanToday()
  return hs.settings.get(LAST_RUN_DATE_SETTING) == os.date("%Y-%m-%d")
end

local function markRanToday()
  hs.settings.set(LAST_RUN_DATE_SETTING, os.date("%Y-%m-%d"))
end

-- Must be a global (or otherwise rooted) reference — a `local` here is
-- unreachable once this chunk finishes running, and Hammerspoon watchers
-- stop firing once garbage collected. A `local` would make the single
-- trigger this whole feature depends on stop silently and unpredictably.
_G.oktaWatcher = hs.caffeinate.watcher.new(function(event)
  if event == hs.caffeinate.watcher.screensDidUnlock then
    if isWithinMorningWindow() and not alreadyRanToday() then
      markRanToday()
      oktaAutomatorRunOnce()
    end
  end
end)
oktaWatcher:start()
