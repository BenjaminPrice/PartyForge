local loader = require("support.addon_loader")
local secret = require("support.secret")

local ns = loader.load("PartyForge", loader.partyForgeGlobals())
local Access = ns.Access

describe("Access reader", function()
    local hidden, env, reader

    before_each(function()
        hidden = secret.new()
        env = secret.env({ [hidden] = true }, {
            C_Test = {
                answer = function(...)
                    return ...
                end,
                nothing = function() end,
                hidden = function()
                    return 1, hidden
                end,
                fails = function()
                    error("boom")
                end,
                failsWithTable = function()
                    error({ code = 1 })
                end,
            },
            NotATable = 5,
            globalAnswer = function()
                return "global"
            end,
        })
        reader = Access.new(env)
    end)

    describe("call", function()
        it("returns every value when available", function()
            local read = reader:call("C_Test", "answer", "a", false, 3)

            assert.are.equal(Access.AVAILABLE, read.status)
            assert.are.equal("a", read.value)
            assert.are.same({ n = 3, "a", false, 3 }, read.values)
        end)

        it("reads global functions without a namespace", function()
            assert.are.equal("global", reader:call(nil, "globalAnswer").value)
        end)

        it("reports nil when the API returns nothing", function()
            local read = reader:call("C_Test", "nothing")

            assert.are.equal(Access.NIL, read.status)
            assert.is_nil(read.values)
        end)

        it("reports secret and drops every value if any return is secret", function()
            local read = reader:call("C_Test", "hidden")

            assert.are.equal(Access.SECRET, read.status)
            assert.is_nil(read.value)
            assert.is_nil(read.values)
            assert.is_false(secret.contains(read, hidden))
        end)

        it("reports missing functions and namespaces", function()
            assert.are.equal(Access.MISSING, reader:call("C_Test", "absent").status)
            assert.are.equal(Access.MISSING, reader:call("C_Absent", "answer").status)
            assert.are.equal(Access.MISSING, reader:call("NotATable", "answer").status)
            assert.are.equal(Access.MISSING, reader:call(nil, "NotATable").status)
        end)

        it("reports errors with a string message only", function()
            local read = reader:call("C_Test", "fails")
            assert.are.equal(Access.ERROR, read.status)
            assert.is_truthy(read.message:find("boom", 1, true))

            local tableError = reader:call("C_Test", "failsWithTable")
            assert.are.equal(Access.ERROR, tableError.status)
            assert.is_nil(tableError.message)
        end)
    end)

    describe("field", function()
        it("reads available fields", function()
            local read = reader:field({ count = 4 }, "count")

            assert.are.equal(Access.AVAILABLE, read.status)
            assert.are.equal(4, read.value)
        end)

        it("distinguishes nil fields and non-table inputs", function()
            assert.are.equal(Access.NIL, reader:field({}, "count").status)
            assert.are.equal(Access.NIL, reader:field(nil, "count").status)
        end)

        it("keeps false as an available value", function()
            local read = reader:field({ flag = false }, "flag")

            assert.are.equal(Access.AVAILABLE, read.status)
            assert.is_false(read.value)
        end)

        it("never indexes a secret table", function()
            local read = reader:field(hidden, "anything")

            assert.are.equal(Access.SECRET, read.status)
        end)

        it("reports secret field values without exposing them", function()
            local read = reader:field({ comment = hidden }, "comment")

            assert.are.equal(Access.SECRET, read.status)
            assert.is_false(secret.contains(read, hidden))
        end)

        it("reports errors raised while indexing", function()
            local guarded = setmetatable({}, {
                __index = function()
                    error("blocked")
                end,
            })

            assert.are.equal(Access.ERROR, reader:field(guarded, "x").status)
        end)
    end)

    describe("isSecret", function()
        it("honours every available client check", function()
            local inaccessibleValue, secretTable, inaccessibleTable = {}, {}, {}
            local checks = Access.new({
                canaccessvalue = function(value)
                    return value ~= inaccessibleValue
                end,
                issecrettable = function(value)
                    return value == secretTable
                end,
                canaccesstable = function(value)
                    return value ~= inaccessibleTable
                end,
            })

            assert.is_true(checks:isSecret(inaccessibleValue))
            assert.is_true(checks:isSecret(secretTable))
            assert.is_true(checks:isSecret(inaccessibleTable))
            assert.is_false(checks:isSecret({}))
            assert.is_false(checks:isSecret("plain"))
        end)

        it("treats values as accessible when the client has no secret checks", function()
            assert.is_false(Access.new({}):isSecret("plain"))
        end)
    end)
end)
