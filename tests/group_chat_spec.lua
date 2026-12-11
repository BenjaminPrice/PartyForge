local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local GroupChat = ns.GroupChat

describe("GroupChat channels", function()
    it("watches LookingForGroup, Trade, General and World, by full or base name", function()
        local watched = { "2. Trade 47", "Trade 47", "LookingForGroup 12", "1. General - Elwynn Forest 3", "World" }
        for _, name in ipairs(watched) do
            assert.is_true(GroupChat.isWatchedChannel(name), name)
        end
        for _, name in ipairs({ "MyGuildChannel 5", "4. LocalDefense 3", "Raiders", nil }) do
            assert.is_false(GroupChat.isWatchedChannel(name), tostring(name))
        end
    end)
end)

describe("GroupChat group posts", function()
    local posts = {
        "LFM BRD need tank",
        "LF2M Strat UD",
        "LFG Scholo, priest healer",
        "lf tank for ubrs",
        "Looking for group for Dire Maul",
        "need 1 more dps for LBRS",
        "need priest for SM",
        "3/5 strat live, need heals",
        "Suche Gruppe für BRT",
        "|cffffd000|Hdungeon:1|h[Blackrock Depths]|h|r LFM 2 dps",
        "LFM BRD, can summon",
        "need heals",
    }
    local notPosts = {
        "WTS [Arcanite Bar] cheap",
        "WTB mats",
        "selling boosts, LFM buyers",
        "<Forge> recruiting, LF guild members, apply",
        "Can summon to BRD",
        "need help with a quest",
        "anyone know where the trainer is?",
        "lol",
        "hi",
    }

    it("recognises group posts", function()
        for _, text in ipairs(posts) do
            assert.is_true(GroupChat.looksLikeGroupPost(text), text)
        end
    end)

    it("leaves sales, services and other chatter alone", function()
        for _, text in ipairs(notPosts) do
            assert.is_false(GroupChat.looksLikeGroupPost(text), text)
        end
        assert.is_false(GroupChat.looksLikeGroupPost(nil))
    end)

    it("labels channels without their number or zone", function()
        assert.are.equal("LookingForGroup", GroupChat.channelLabel("LookingForGroup 47", "2. LookingForGroup 47"))
        assert.are.equal("Trade", GroupChat.channelLabel("", "2. Trade - City"))
        assert.are.equal("World", GroupChat.channelLabel(nil, "5. World"))
        assert.is_nil(GroupChat.channelLabel(nil, nil))
    end)
end)
