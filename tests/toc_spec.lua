local toc = require("toc")
local loader = require("support.addon_loader")

local ADDONS = { "PartyForge", "PartyForge_Diagnostics" }

local function listLuaFiles(dir)
    local files = {}
    local handle = assert(io.popen('find "' .. dir .. '" -type f -name "*.lua" | sort'))
    for line in handle:lines() do
        files[#files + 1] = line:sub(#dir + 2)
    end
    handle:close()
    return files
end

for _, addon in ipairs(ADDONS) do
    describe(addon .. ".toc", function()
        local manifest = toc.read(addon .. "/" .. addon .. ".toc")

        it("targets the Forever interface", function()
            assert.are.equal("16001", manifest.metadata.Interface)
        end)

        it("declares a title and version", function()
            assert.is_truthy(manifest.metadata.Title)
            assert.is_truthy(manifest.metadata.Version:match("^%d+%.%d+%.%d+"))
        end)

        it("lists exactly the addon's Lua files", function()
            local listed = {}
            for _, file in ipairs(manifest.files) do
                listed[#listed + 1] = file
            end
            table.sort(listed)
            assert.are.same(listLuaFiles(addon), listed)
        end)
    end)
end

local function keysOf(tbl)
    local keys = {}
    for key in pairs(tbl) do
        keys[#keys + 1] = key
    end
    return keys
end

describe("PartyForge load", function()
    it("exposes only the public API, its slash commands and its key binding names", function()
        local versions = {}
        local globals = loader.partyForgeGlobals({
            C_AddOns = {
                GetAddOnMetadata = function(name, field)
                    versions[#versions + 1] = name .. ":" .. field
                    return "1.2.3"
                end,
            },
        })

        local ns, env = loader.load("PartyForge", globals)

        assert.are.equal("PartyForge", ns.name)
        assert.are.equal("1.2.3", ns.version)
        assert.are.same({ "PartyForge:Version" }, versions)
        local names = keysOf(env)
        table.sort(names)
        assert.are.same({
            "BINDING_HEADER_PARTYFORGE",
            "BINDING_NAME_PARTYFORGE_TOGGLE",
            "PartyForge",
            "SLASH_PARTYFORGE1",
            "SLASH_PARTYFORGE2",
        }, names)
        assert.are.equal("/pf", env.SLASH_PARTYFORGE1)
        assert.are.equal("/partyforge", env.SLASH_PARTYFORGE2)
        assert.are.equal("function", type(globals.SlashCmdList.PARTYFORGE))
        assert.are.same({
            version = "1.2.3",
            Access = ns.Access,
            Capabilities = ns.Capabilities,
            Catalog = env.PartyForge.Catalog,
            Discovery = env.PartyForge.Discovery,
            UI = {
                toggle = ns.Browser.toggle,
                isShown = ns.Browser.isShown,
                openSettings = ns.Browser.openSettings,
                skin = ns.Browser.skinStatus,
            },
            Queue = { join = ns.Boot.joinQueue, leave = ns.Boot.leaveQueue, status = ns.Boot.queueStatus },
            OpenGroup = { status = ns.Boot.status, listings = ns.Boot.listings, ping = ns.Boot.ping },
        }, env.PartyForge)
        assert.are.same(
            { "byAlias", "get", "list", "matchable", "name" },
            (function()
                local functions = {}
                for name in pairs(env.PartyForge.Catalog) do
                    functions[#functions + 1] = name
                end
                table.sort(functions)
                return functions
            end)()
        )
    end)
end)

describe("toc.parse", function()
    it("separates metadata, comments and file entries", function()
        local parsed = toc.parse("## Interface: 16001\r\n# comment\n\n  Core\\A.lua  \nB.lua")

        assert.are.same({ Interface = "16001" }, parsed.metadata)
        assert.are.same({ "Core/A.lua", "B.lua" }, parsed.files)
    end)
end)

describe("release package", function()
    it("includes the key bindings file", function()
        local files = toc.packageFiles("PartyForge")
        assert.are.equal("PartyForge/Bindings.xml", files[#files])
    end)

    it("contains only PartyForge files", function()
        for _, file in ipairs(toc.packageFiles("PartyForge")) do
            assert.is_truthy(file:match("^PartyForge/"), file)
            assert.is_nil(file:find("..", 1, true), file)
            assert.is_nil(file:find("Diagnostics", 1, true), file)
        end
    end)
end)
