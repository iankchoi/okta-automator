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
