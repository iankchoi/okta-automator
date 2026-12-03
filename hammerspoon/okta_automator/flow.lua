local state = require("okta_automator.state")

local M = {}

function M.run(actions, opts)
  local url = actions.getCanvasURL()
  if not state.isLoginPage(url, opts.oktaHostPattern) then
    return "already_logged_in"
  end

  actions.submitUsername()

  local approveOk = state.waitFor(actions.isApproveVisible, {
    intervalSec = opts.pollIntervalSec,
    timeoutSec = opts.approveTimeoutSec,
    sleep = opts.sleep,
  })
  if not approveOk then
    actions.alert("Okta auto-verify: timed out waiting for the approve button")
    return "timeout_approve"
  end

  actions.clickApprove()

  local passwordVisibleOk = state.waitFor(actions.isPasswordFieldVisible, {
    intervalSec = opts.pollIntervalSec,
    timeoutSec = opts.passwordTimeoutSec,
    sleep = opts.sleep,
  })
  if not passwordVisibleOk then
    actions.alert("Okta auto-verify: timed out waiting for the password field")
    return "timeout_password"
  end

  actions.focusPasswordField()

  if not actions.isPasswordFieldFocused() then
    actions.alert("Okta auto-verify: password field did not become focused")
    return "password_not_focused"
  end

  local password, err = actions.getPassword()
  if not password then
    actions.alert("Okta auto-verify: could not read password from Keychain (" .. tostring(err) .. ")")
    return "missing_password"
  end

  actions.typePassword(password)

  local loginOk = state.waitFor(actions.isLoginComplete, {
    intervalSec = opts.pollIntervalSec,
    timeoutSec = opts.loginTimeoutSec,
    sleep = opts.sleep,
  })
  if not loginOk then
    actions.alert("Okta auto-verify: password submitted but login did not complete (wrong password?)")
    return "login_failed"
  end

  return "ok"
end

return M
