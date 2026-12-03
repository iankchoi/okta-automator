package.path = "./hammerspoon/?.lua;./hammerspoon/?/init.lua;" .. package.path

require("hs.ipc")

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

-- Canvas resolves umich.instructure.com -> canvas.it.umich.edu; match both
-- so an already-settled tab is still recognized as "the Canvas tab" on reuse.
local FIND_CANVAS_TAB = [[
  set targetTab to missing value
  repeat with w in windows
    repeat with t in tabs of w
      if (URL of t contains "instructure.com") or (URL of t contains "canvas.it.umich.edu") then
        set targetTab to t
        exit repeat
      end if
    end repeat
    if targetTab is not missing value then exit repeat
  end repeat
]]

-- Deliberately does not activate Safari or select any tab as current — the
-- common case (already logged in) must be a true no-op, not a focus-yank or
-- a reselect that can wake/reload a suspended tab and lose in-page state.
-- Only a freshly created tab needs the settle-wait, since reading a URL
-- off an existing, already-loaded tab needs no delay.
local function ensureTabs()
  local script = [[
    tell application "Safari"
      if (count of windows) = 0 then
        make new document
      end if
  ]] .. FIND_CANVAS_TAB .. [[
      set isNewCanvasTab to false
      if targetTab is missing value then
        tell window 1 to set targetTab to make new tab with properties {URL:"https://umich.instructure.com"}
        set isNewCanvasTab to true
      end if
      set mailTab to missing value
      repeat with w in windows
        repeat with t in tabs of w
          if (URL of t contains "mail.google.com") then
            set mailTab to t
            exit repeat
          end if
        end repeat
        if mailTab is not missing value then exit repeat
      end repeat
      if mailTab is missing value then
        tell window 1 to set mailTab to make new tab with properties {URL:"https://mail.google.com"}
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
end

_G.oktaAutomatorRunOnce = function()
  factorClicked = false
  local ok, url = ensureTabs()
  if not ok or not url or url == "" then
    actions.alert("Okta auto-verify: could not read the Canvas tab's URL")
    return "cannot_determine_url"
  end
  lastCanvasURL = url
  return flow.run(actions, opts)
end

-- Must be a global (or otherwise rooted) reference — a `local` here is
-- unreachable once this chunk finishes running, and Hammerspoon watchers
-- stop firing once garbage collected. A `local` would make the single
-- trigger this whole feature depends on stop silently and unpredictably.
_G.oktaWatcher = hs.caffeinate.watcher.new(function(event)
  if event == hs.caffeinate.watcher.screensDidUnlock then
    oktaAutomatorRunOnce()
  end
end)
oktaWatcher:start()
