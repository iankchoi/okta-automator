local M = {}

function M.isLoginPage(url, pattern)
  return url:lower():find(pattern:lower(), 1, true) ~= nil
end

function M.waitFor(predicate, opts)
  local elapsed = 0
  while true do
    if predicate() then
      return true
    end
    if elapsed >= opts.timeoutSec then
      return false
    end
    opts.sleep(opts.intervalSec)
    elapsed = elapsed + opts.intervalSec
  end
end

return M
