local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Access, Capabilities = ns.Access, ns.Capabilities

describe("Capabilities.inventory", function()
    it("records build, API presence and lockdown state", function()
        local called = {}
        local env = {
            GetBuildInfo = function()
                return "1.60.1", "71346", "Dec  7 2026", 16001, "", " "
            end,
            AcceptGroup = function()
                called.AcceptGroup = true
            end,
            C_LFGList = {
                Search = function()
                    called.Search = true
                end,
            },
            C_ChatInfo = {
                InChatMessagingLockdown = function()
                    return false
                end,
                AreOutgoingAddonChatMessagesRestricted = function()
                    return true
                end,
            },
        }

        local inventory = Capabilities.inventory(Access.new(env))

        assert.are.same({
            status = Access.AVAILABLE,
            version = "1.60.1",
            build = "71346",
            date = "Dec  7 2026",
            interface = 16001,
        }, inventory.build)
        assert.is_true(inventory.apis["C_LFGList.Search"])
        assert.is_true(inventory.apis["AcceptGroup"])
        assert.is_true(inventory.apis["C_ChatInfo.InChatMessagingLockdown"])
        assert.is_false(inventory.apis["C_PartyInfo.InviteUnit"])
        assert.is_false(inventory.apis["issecretvalue"])
        assert.are.same({ status = Access.AVAILABLE, value = false }, inventory.lockdown.chatMessaging)
        assert.are.same({ status = Access.AVAILABLE, value = true }, inventory.lockdown.outgoingChatRestricted)
        assert.are.same({}, called)
    end)

    it("lists an entry for every tracked API", function()
        local inventory = Capabilities.inventory(Access.new({}))

        for _, name in ipairs(Capabilities.APIS) do
            assert.is_false(inventory.apis[name], name)
        end
        assert.are.same({ status = Access.MISSING }, inventory.build)
        assert.are.equal(Access.MISSING, inventory.lockdown.chatMessaging.status)
    end)
end)
