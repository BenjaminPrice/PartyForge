package.path = "scripts/?.lua;" .. package.path

local toc = require("toc")

local addonName = assert(arg[1], "usage: lua scripts/package-files.lua <AddonName>")
for _, file in ipairs(toc.packageFiles(addonName)) do
    print(file)
end
