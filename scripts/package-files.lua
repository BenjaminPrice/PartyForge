package.path = "scripts/?.lua;" .. package.path

local toc = require("toc")

local addonName = assert(arg[1], "usage: lua scripts/package-files.lua <AddonName>")
local manifest = toc.read(addonName .. "/" .. addonName .. ".toc")

print(addonName .. "/" .. addonName .. ".toc")
for _, file in ipairs(manifest.files) do
    print(addonName .. "/" .. file)
end
