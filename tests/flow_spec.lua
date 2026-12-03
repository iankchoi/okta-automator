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
    isLoginComplete = function() return true end,
    alert = function(msg) table.insert(calls, "alert:" .. msg) end,
  }
  for k, v in pairs(overrides or {}) do a[k] = v end
  return a, calls
end

local opts = { approveTimeoutSec = 1, passwordTimeoutSec = 1, loginTimeoutSec = 1, pollIntervalSec = 0.1, sleep = function(_) end, oktaHostPattern = "okta" }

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

function tests.test_login_failed_alerts_when_password_rejected()
  local actions, calls = fakeActions({
    getCanvasURL = function() return "https://login.okta.umich.edu/signin" end,
    isLoginComplete = function() return false end,
  })
  local status = flow.run(actions, opts)
  assert(status == "login_failed", status)
  assert(#calls == 5, "expected submitUsername, clickApprove, focusPasswordField, typePassword, alert, got " .. #calls)
  assert(calls[1] == "submitUsername", calls[1])
  assert(calls[2] == "clickApprove", calls[2])
  assert(calls[3] == "focusPasswordField", calls[3])
  assert(calls[4] == "typePassword:secret123", calls[4])
  assert(calls[5]:find("alert:", 1, true) == 1, calls[5])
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
