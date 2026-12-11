local _, ns = ...

local Social = {
    MAX_FRIENDS = 50,
    MAX_BATTLE_NET_FRIENDS = 100,
    MAX_WHO_RESULTS = 50,
}
ns.Social = Social

local function value(reader, tbl, key)
    local read = reader:field(tbl, key)
    if read.status == ns.Access.AVAILABLE then
        return read.value
    end
    return nil
end

local function count(reader, namespace, name, limit)
    local read = reader:call(namespace, name)
    if read.status ~= ns.Access.AVAILABLE or type(read.value) ~= "number" then
        return 0
    end
    return math.min(limit, read.value)
end

local function onlineCharacterFriends(reader, names)
    for index = 1, count(reader, "C_FriendList", "GetNumFriends", Social.MAX_FRIENDS) do
        local info = reader:call("C_FriendList", "GetFriendInfoByIndex", index).value
        local name = value(reader, info, "name")
        if value(reader, info, "connected") == true and type(name) == "string" and name ~= "" then
            names[#names + 1] = name
        end
    end
end

local function sameGameAndFaction(reader, game, faction, projectId)
    local client = value(reader, game, "clientProgram")
    local gameFaction = value(reader, game, "factionName")
    local gameProject = value(reader, game, "wowProjectID")
    return value(reader, game, "isOnline") == true
        and client == (reader.env.BNET_CLIENT_WOW or "WoW")
        and (gameFaction == nil or gameFaction == faction)
        and (projectId == nil or gameProject == nil or gameProject == projectId)
end

local function onlineBattleNetFriends(reader, faction, names)
    local projectId = reader.env.WOW_PROJECT_ID
    for index = 1, count(reader, nil, "BNGetNumFriends", Social.MAX_BATTLE_NET_FRIENDS) do
        local account = reader:call("C_BattleNet", "GetFriendAccountInfo", index).value
        local game = value(reader, account, "gameAccountInfo")
        local character = value(reader, game, "characterName")
        if type(character) == "string" and character ~= "" and sameGameAndFaction(reader, game, faction, projectId) then
            local realm = value(reader, game, "realmName")
            if type(realm) == "string" and realm ~= "" then
                character = character .. "-" .. realm:gsub("%s", "")
            end
            names[#names + 1] = character
        end
    end
end

-- Names of online friends and same-game, same-faction Battle.net friends.
function Social.onlineFriends(reader, faction)
    local names = {}
    onlineCharacterFriends(reader, names)
    onlineBattleNetFriends(reader, faction, names)
    return names
end

function Social.isIgnored(reader, name)
    local read = reader:call("C_FriendList", "IsIgnored", name)
    return read.status == ns.Access.AVAILABLE and read.value == true
end

-- Names in the current /who results (whoever ran the search), at most MAX_WHO_RESULTS.
function Social.whoNames(reader)
    local names = {}
    for index = 1, count(reader, "C_FriendList", "GetNumWhoResults", Social.MAX_WHO_RESULTS) do
        local name = value(reader, reader:call("C_FriendList", "GetWhoInfo", index).value, "fullName")
        if type(name) == "string" and name ~= "" then
            names[#names + 1] = name
        end
    end
    return names
end
