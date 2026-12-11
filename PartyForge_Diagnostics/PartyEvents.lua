local addonName, ns = ...

local PartyEvents = {}
ns.PartyEvents = PartyEvents

PartyEvents.FIELDS = {
    ADDON_ACTION_BLOCKED = { "addon", "function" },
    ADDON_ACTION_FORBIDDEN = { "addon", "function" },
    PARTY_INVITE_REQUEST = {
        "name",
        "isTank",
        "isHealer",
        "isDamage",
        "isNativeRealm",
        "isCrossShard",
        "allowMultipleRoles",
    },
    PARTY_INVITE_CANCEL = {},
    GROUP_ROSTER_UPDATE = {},
    READY_CHECK = { "initiator", "timeLeft" },
    READY_CHECK_CONFIRM = { "unit", "isReady" },
    READY_CHECK_FINISHED = { "preempted" },
    ROLE_CHANGED_INFORM = { "changedName", "fromName", "oldRole", "newRole" },
}

local RECORDED_OUTSIDE_ACTIONS = {
    PARTY_INVITE_REQUEST = true,
    PARTY_INVITE_CANCEL = true,
    READY_CHECK = true,
    READY_CHECK_CONFIRM = true,
    READY_CHECK_FINISHED = true,
    ROLE_CHANGED_INFORM = true,
}

local function isRecordable(value)
    local kind = type(value)
    return kind == "string" or kind == "number" or kind == "boolean"
end

function PartyEvents.extract(isSecret, event, ...)
    local names = PartyEvents.FIELDS[event]
    local fields = {}
    for index, name in ipairs(names) do
        local value = select(index, ...)
        if isSecret(value) then
            fields[name] = "SECRET"
        elseif isRecordable(value) then
            fields[name] = value
        end
    end
    return fields
end

function PartyEvents.concernsUs(event, fields)
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        return fields.addon == addonName
    end
    return true
end

function PartyEvents.recordedOutsideActions(event)
    return RECORDED_OUTSIDE_ACTIONS[event] == true
end
