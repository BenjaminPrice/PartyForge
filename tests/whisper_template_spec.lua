local loader = require("support.addon_loader")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Template = ns.WhisperTemplate

local ME = { activity = "Blackrock Depths", level = 57, spec = "Holy", class = "Priest", roles = "Healer" }

describe("Whisper templates", function()
    it("fills tokens into the default wording", function()
        assert.are.equal(
            "Hi! I'd like to join your Blackrock Depths group. Level 57 Holy Priest (Healer).",
            Template.render(Template.DEFAULTS.ask, ME)
        )
        assert.are.equal(
            "Hi! Would you like to join my group for Blackrock Depths?",
            Template.render(Template.DEFAULTS.invite, ME)
        )
    end)

    it("drops optional text whose tokens are empty and tidies the spaces they leave", function()
        assert.are.equal(
            "Hi! I'd like to join your group. Level 57 Priest.",
            Template.render(Template.DEFAULTS.ask, { level = 57, class = "Priest", spec = "", roles = nil })
        )
        assert.are.equal("Hi! Would you like to join my group?", Template.render(Template.DEFAULTS.invite, {}))
        assert.are.equal("a c", Template.render("a [b {spec}] [{class}] c", {}))
        assert.are.equal("Hi, there!", Template.render(" {spec} Hi {me} , there {class} ! ", {}))
    end)

    it("keeps unknown tokens, stray brackets and plain text as typed", function()
        assert.are.equal("{lvl} [x 60", Template.render("{lvl} [x {level}", { level = 60 }))
        assert.are.equal("{nope} 100%", Template.render("[{nope}] 100%", {}))
        assert.are.equal("Hey Bo, I'm Ji", Template.render("Hey {leader}, I'm {me}", { leader = "Bo", me = "Ji" }))
    end)
end)
