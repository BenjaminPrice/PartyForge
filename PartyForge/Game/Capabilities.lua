local _, ns = ...

local Access = ns.Access

local Capabilities = {}
ns.Capabilities = Capabilities

Capabilities.APIS = {
    "C_LFGList.Search",
    "C_LFGList.GetSearchResults",
    "C_LFGList.GetSearchResultInfo",
    "C_LFGList.GetSearchResultLeaderInfo",
    "C_LFGList.GetSearchResultPlayerInfo",
    "C_LFGList.GetActivityInfoTable",
    "C_LFGList.GetAvailableActivities",
    "C_LFGList.HasActiveEntryInfo",
    "C_LFGList.GetActiveEntryInfo",
    "C_LFGList.CreateListing",
    "C_LFGList.UpdateListing",
    "C_LFGList.RemoveListing",
    "C_LFGList.ApplyToGroup",
    "C_LFGList.InviteApplicant",
    "C_ChatInfo.RegisterAddonMessagePrefix",
    "C_ChatInfo.SendAddonMessage",
    "C_ChatInfo.InChatMessagingLockdown",
    "C_ChatInfo.AreOutgoingAddonChatMessagesRestricted",
    "C_PartyInfo.InviteUnit",
    "C_PartyInfo.LeaveParty",
    "AcceptGroup",
    "DeclineGroup",
    "DoReadyCheck",
    "ConfirmReadyCheck",
    "UnitSetRole",
    "UnitGroupRolesAssigned",
    "UnitGetAvailableRoles",
    "issecretvalue",
    "issecrettable",
    "canaccessvalue",
    "canaccesstable",
}

local function splitName(qualifiedName)
    local namespace, name = qualifiedName:match("^([^.]+)%.(.+)$")
    if namespace then
        return namespace, name
    end
    return nil, qualifiedName
end

local function summarize(read)
    return { status = read.status, value = read.value }
end

local function buildInfo(reader)
    local read = reader:call(nil, "GetBuildInfo")
    if read.status ~= Access.AVAILABLE then
        return { status = read.status }
    end
    local values = read.values
    return {
        status = read.status,
        version = values[1],
        build = values[2],
        date = values[3],
        interface = values[4],
    }
end

function Capabilities.inventory(reader)
    local apis = {}
    for _, qualifiedName in ipairs(Capabilities.APIS) do
        apis[qualifiedName] = reader:has(splitName(qualifiedName))
    end

    return {
        build = buildInfo(reader),
        apis = apis,
        lockdown = {
            chatMessaging = summarize(reader:call("C_ChatInfo", "InChatMessagingLockdown")),
            outgoingChatRestricted = summarize(reader:call("C_ChatInfo", "AreOutgoingAddonChatMessagesRestricted")),
        },
    }
end
