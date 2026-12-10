local toc = require("toc")

local ADDON = "PartyForge"
local TOC_PATH = ADDON .. "/" .. ADDON .. ".toc"

local function listLuaFiles(dir)
    local files = {}
    local handle = assert(io.popen('find "' .. dir .. '" -type f -name "*.lua" | sort'))
    for line in handle:lines() do
        files[#files + 1] = line:sub(#dir + 2)
    end
    handle:close()
    return files
end

local function loadAddon(manifest, globals)
    local ns = {}
    for _, file in ipairs(manifest.files) do
        local chunk = assert(loadfile(ADDON .. "/" .. file))
        setfenv(chunk, setmetatable({}, { __index = globals }))
        chunk(ADDON, ns)
    end
    return ns
end

describe("PartyForge.toc", function()
    local manifest = toc.read(TOC_PATH)

    it("targets the Forever interface", function()
        assert.are.equal("16001", manifest.metadata.Interface)
    end)

    it("declares a title and version", function()
        assert.are.equal("PartyForge", manifest.metadata.Title)
        assert.is_truthy(manifest.metadata.Version:match("^%d+%.%d+%.%d+"))
    end)

    it("lists exactly the addon's Lua files", function()
        local listed = {}
        for _, file in ipairs(manifest.files) do
            listed[#listed + 1] = file
        end
        table.sort(listed)
        assert.are.same(listLuaFiles(ADDON), listed)
    end)

    it("loads every listed file into the shared namespace", function()
        local globals = {
            C_AddOns = {
                GetAddOnMetadata = function(name, field)
                    assert.are.equal(ADDON, name)
                    return manifest.metadata[field]
                end,
            },
        }

        local ns = loadAddon(manifest, globals)

        assert.are.equal(ADDON, ns.name)
        assert.are.equal(manifest.metadata.Version, ns.version)
    end)
end)

describe("toc.parse", function()
    it("separates metadata, comments and file entries", function()
        local parsed = toc.parse("## Interface: 16001\r\n# comment\n\n  Core\\A.lua  \nB.lua")

        assert.are.same({ Interface = "16001" }, parsed.metadata)
        assert.are.same({ "Core/A.lua", "B.lua" }, parsed.files)
    end)
end)
