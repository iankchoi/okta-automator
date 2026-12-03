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
  pollIntervalSec = 0.5,
  sleep = function(seconds) hs.timer.usleep(seconds * 1000000) end,
  oktaHostPattern = OKTA_HOST_PATTERN,
}

local function runAppleScript(script)
  return hs.osascript.applescript(script)
end

local FIND_CANVAS_TAB = [[
  set targetTab to missing value
  repeat with w in windows
    repeat with t in tabs of w
      if (URL of t contains "instructure.com") then
        set targetTab to t
        exit repeat
      end if
    end repeat
    if targetTab is not missing value then exit repeat
  end repeat
]]

local function ensureTabs()
  local script = [[
    tell application "Safari"
      activate
      if (count of windows) = 0 then
        make new document
      end if
  ]] .. FIND_CANVAS_TAB .. [[
      if targetTab is missing value then
        tell window 1 to set targetTab to make new tab with properties {URL:"https://umich.instructure.com"}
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
      set current tab of (first window whose tabs contains targetTab) to targetTab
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
  local safari = hs.application.find("Safari")
  if safari then safari:activate() end
  hs.eventtap.keyStroke({}, "return")
end

actions.isApproveVisible = function()
  local script = [[
    if application process "Okta Verify" exists then
      tell application "System Events"
        tell process "Okta Verify"
          if (count of windows) > 0 then
            if exists button "Yes, it's me" of window 1 then
              return "true"
            end if
          end if
        end tell
      end tell
    end if
    return "false"
  ]]
  local ok, result = runAppleScript(script)
  return ok and result == "true"
end

actions.clickApprove = function()
  local script = [[
    tell application "System Events"
      tell process "Okta Verify"
        click button "Yes, it's me" of window 1
      end tell
    end tell
  ]]
  runAppleScript(script)
end

actions.isPasswordFieldVisible = function()
  local ok, result = canvasJS([[document.querySelector('input[type=password]') !== null]])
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

actions.alert = function(message)
  hs.alert.show(message, 5)
end

_G.oktaAutomatorRunOnce = function()
  local ok, url = ensureTabs()
  lastCanvasURL = (ok and url) or ""
  return flow.run(actions, opts)
end

local oktaWatcher = hs.caffeinate.watcher.new(function(event)
  if event == hs.caffeinate.watcher.screensDidUnlock then
    oktaAutomatorRunOnce()
  end
end)
oktaWatcher:start()
