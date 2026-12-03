local M = {}

local function shellQuote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

function M.buildFindCommand(service, account)
  return "security find-generic-password -w -s " .. shellQuote(service) .. " -a " .. shellQuote(account)
end

function M.getPassword(exec, service, account)
  local output, ok = exec(M.buildFindCommand(service, account))
  local trimmed = (output or ""):gsub("%s+$", "")
  if not ok or trimmed == "" then
    return nil, "Keychain lookup failed for service/account " .. service .. "/" .. account
  end
  return trimmed, nil
end

return M
