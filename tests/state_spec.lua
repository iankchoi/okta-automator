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
