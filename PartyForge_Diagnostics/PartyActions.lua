local _, ns = ...

local PartyActions = {}
ns.PartyActions = PartyActions

PartyActions.LIST = {
    {
        key = "invite",
        label = "Invite",
        needsTarget = true,
        delayed = true,
        run = function(env, target)
            env.C_PartyInfo.InviteUnit(target)
        end,
    },
    {
        key = "leave",
        label = "Leave",
        run = function(env)
            env.C_PartyInfo.LeaveParty()
        end,
    },
    {
        key = "readycheck",
        label = "Ready check",
        delayed = true,
        run = function(env)
            env.DoReadyCheck()
        end,
    },
    {
        key = "ready",
        label = "Answer ready",
        run = function(env)
            env.ConfirmReadyCheck(true)
        end,
    },
    {
        key = "notready",
        label = "Answer not ready",
        run = function(env)
            env.ConfirmReadyCheck(false)
        end,
    },
    {
        key = "tank",
        label = "Role: Tank",
        run = function(env)
            env.UnitSetRole("player", "TANK")
        end,
    },
    {
        key = "healer",
        label = "Role: Healer",
        run = function(env)
            env.UnitSetRole("player", "HEALER")
        end,
    },
    {
        key = "damager",
        label = "Role: DPS",
        run = function(env)
            env.UnitSetRole("player", "DAMAGER")
        end,
    },
    {
        key = "accept",
        label = "Accept invite",
        delayed = true,
        run = function(env)
            env.AcceptGroup()
        end,
    },
    {
        key = "decline",
        label = "Decline invite",
        run = function(env)
            env.DeclineGroup()
        end,
    },
}

function PartyActions.find(key)
    for _, action in ipairs(PartyActions.LIST) do
        if action.key == key then
            return action
        end
    end
    return nil
end

function PartyActions.execute(action, env, target)
    local ok, message = pcall(action.run, env, target)
    if ok then
        return true, nil
    end
    return false, type(message) == "string" and message or "error"
end

-- deps: env, recorder, after(seconds, fn)
function PartyActions.perform(deps, action, variant, target)
    local id = deps.recorder:begin(action.key, variant)
    local function run()
        local ok, message = PartyActions.execute(action, deps.env, target)
        deps.recorder:called(id, ok, message)
    end
    if variant == "timer" then
        deps.after(1, run)
    else
        run()
    end
end
