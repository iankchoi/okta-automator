-- tests/run.lua
local specFiles = { "tests/state_spec.lua", "tests/keychain_spec.lua", "tests/flow_spec.lua" }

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
