-- Runs every test outside the game. From the repo root:
--   lua tests/run.lua
local here = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local H = dofile(here .. "/harness.lua")
H.ROOT = here .. "/.."
H.ADDON = H.ROOT .. "/BoardGames/"

local passed, failed = 0, 0

local function report(ok, name, err)
  if ok then
    passed = passed + 1
    print("  ok    " .. name)
  else
    failed = failed + 1
    print("  FAIL  " .. name .. "\n        " .. tostring(err):gsub("\n", "\n        "))
  end
end

-- Every file listed in the .toc must at least compile (this covers the UI
-- files, which need the real game to run).
print("compile")
local toc = assert(io.open(H.ADDON .. "BoardGames.toc"))
for line in toc:lines() do
  line = line:gsub("%s+$", "")
  if line ~= "" and not line:find("^#") then
    local path = H.ADDON .. (line:gsub("\\", "/"))
    local ok, err = pcall(H.compile, path)
    report(ok, line, err)
  end
end
toc:close()

for _, file in ipairs({ "test_serialize.lua", "test_connect4.lua", "test_session.lua" }) do
  print(file)
  local tests = H.compile(here .. "/" .. file)(H)
  for _, test in ipairs(tests) do
    local ok, err = xpcall(test[2], debug.traceback)
    report(ok, test[1], err)
  end
end

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
