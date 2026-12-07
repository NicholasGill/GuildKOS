-- Run from the addon folder:  luajit tests/run.lua
local dir = arg[0]:match("^(.*)/[^/]*$") or "."
package.path = dir .. "/?.lua;" .. package.path

local H = require("harness")
for _, name in ipairs({ "test_names", "test_killer", "test_recap", "test_lfg" }) do
    print(name)
    require(name)
    if not H.run() then os.exit(1) end
end
