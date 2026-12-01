-- SCTAFix has no lobby options of its own; the lobby reads AIOpts from this file.
AIOpts = {}

--------------------------------------------------------------------------------------------------
-- Lobby faction picker: makes the factions a mod adds pickable in the lobby.
--
-- The lobby imports this file for every installed mod while lobby.lua itself is still loading
-- (ImportModAIOptions), which is the only point where mod code runs in the lobby. The same code
-- ships in every mod that uses it (Medieval FAF, SCTA Balance): each copy registers its mod's
-- factions, and the newest copy patches the lobby for all of them. It catches six lobby functions
-- as lobby.lua defines them and wraps them:
--   GetSanitisedLastFaction    the remembered pick, by key; a faction whose mod is off falls back
--                              to its base-game counterpart
--   SetSlotInfo                tells a slot index from a selector index when LastFaction is saved
--   UpdateAvailableSlots       slots offer a mod's factions only while that mod is enabled
--   CreateUI_Faction_Selector  the big selector shows their buttons only while it is enabled
--   RefreshLobbyBackground     a mod faction shows its counterpart's background
--   InitHostUtils              at launch, AI players set to a mod faction play its counterpart and
--                              every pick becomes its index in the game's faction list
-- Nothing changes in a lobby that enables none of these mods.
--------------------------------------------------------------------------------------------------
do
    local VERSION = 3

    -- this mod's factions
    local GROUP = {
        id = 'scta',
        name = 'SCTA',
        -- base-game faction an AI that is not an SCTA AI plays instead, and that a pick falls back to
        -- while the mod is off
        counterparts = { arm = 'uef', core = 'cybran' },
        -- selector buttons: <this mod>/textures/ui/common/factionselector/<key>/
        textures = '/textures/ui/common/factionselector/',
        -- SCTA's own tooltips for the two factions (hook/lua/ui/help/tooltips.lua)
        tooltips = {
            arm = { title = 'ARM', description = 'A group of rebels from another era who refuse to transfer their mind into the machine' },
            core = { title = 'CORE', description = 'A rulers of the universe from a prior era who sought immortality for mankind via transferring the mind into the machine' },
        },
        -- an SCTA AI set to ARM or CORE plays that side: SCTA picks the commander from the AI type
        -- (sctaairandom -> sctaaiarm, m28tacoreai -> m28taarmai, ...)
        AIPick = function(player, key)
            local per = player.AIPersonality
            if type(per) ~= 'string' or not (string.find(per, 'scta') or string.find(per, 'm28ta')) then return end
            local other = (key == 'arm') and 'core' or 'arm'
            local new, n = string.gsub(per, 'random', key)
            if n == 0 then new = string.gsub(per, other, key) end
            player.AIPersonality = new
        end,
    }

    local function Warn(msg)
        WARN('[LobbyFactions] ' .. tostring(msg))
    end

    -- engine functions (doscript, ...) are of type 'cfunction' in FA, not 'function'
    local function Callable(f)
        local t = type(f)
        return t == 'function' or t == 'cfunction'
    end

    local dbg = rawget(_G, 'debug')
    local modules = rawget(_G, '__modules')
    local lobby = modules and rawget(modules, '/lua/ui/lobby/lobby.lua')

    -- the patch itself; the newest copy among the installed mods builds it
    local function MakeWrappers(R)
        local S = {
            ok = false,       -- true once the factions are registered in the lobby
            fn = nil,         -- the original UpdateAvailableSlots, read for its upvalues
            upGUI = nil,
            upInfo = nil,
            upComm = nil,
            full = {},        -- index in the lobby's faction list -> key, 'random' last
            index = {},       -- key -> index in the lobby's faction list
            plain = {},       -- keys no group added (the base game's), in list order
            groupOf = {},     -- key -> group that added it
            stockOf = {},     -- key -> base-game counterpart of a group's faction
            groups = {},      -- groups whose factions are registered, in list order
            slotCtx = nil,    -- slot whose SetSlotInfo is running
            lastInfo = nil,
            lastSig = nil,
        }

        local function FindUp(fn, name)
            local info = dbg.getinfo(fn)
            local n = (info and info.nups) or 0
            for i = 1, n do
                if dbg.getupvalue(fn, i) == name then return i end
            end
            return nil
        end

        local function Up(index)
            local _, value = dbg.getupvalue(S.fn, index)
            return value
        end

        -- the groups whose mod is enabled in this lobby, and a readable signature of them
        local function ActiveGroups()
            local info = Up(S.upInfo)
            local mods = type(info) == 'table' and info.GameMods
            local set, sig = {}, ''
            if type(mods) ~= 'table' then return set, sig end
            for i = 1, table.getn(S.groups) do
                local g = S.groups[i]
                local on = false
                for k, v in mods do
                    if g.uids[k] or (type(v) == 'table' and v.uid and g.uids[v.uid]) then on = true end
                end
                if on then
                    set[g] = true
                    sig = sig .. ' ' .. g.def.name
                end
            end
            return set, sig
        end

        local function Offered(key, active)
            local g = S.groupOf[key]
            return g == nil or active[g] == true
        end

        -- base-game numbering: 1 to 4, random 5 (a group's faction counts as its counterpart)
        local function StockNumber(key)
            local stock = S.stockOf[key] or key
            for i = 1, table.getn(S.plain) do
                if S.plain[i] == stock then return i end
            end
            return table.getn(S.plain) + 1
        end

        -- the lobby index of a faction, or of its counterpart while its group is not enabled
        local function IndexFor(key, active)
            if key == 'random' then return table.getn(S.full) end
            if not Offered(key, active) then key = S.stockOf[key] end
            return S.index[key]
        end

        -- a slot list exactly as UpdateAvailableSlots builds it from this scenario
        local function SlotList(scenario, slot)
            local names = S.names
            local conf = type(scenario) == 'table' and scenario.Configurations
            local std = type(conf) == 'table' and conf.standard
            if type(std) == 'table' and std.factions then names = std.factions[slot] end
            local list = {}
            if type(names) ~= 'table' then return list end
            for i, key in names do
                if S.index[key] and key ~= 'random' then list[i] = key end
            end
            if table.getn(list) > 1 then table.insert(list, 'random') end
            return list
        end

        -- the scenario as UpdateAvailableSlots reads it, offering only these factions
        local function OfferScenario(scenario, slotCount, keys)
            if type(scenario) ~= 'table' then return scenario end
            local conf = scenario.Configurations
            local std = type(conf) == 'table' and conf.standard or nil
            if type(std) == 'table' and std.factions then
                return scenario    -- the map sets its own factions per slot
            end
            local perSlot = {}
            for i = 1, slotCount do perSlot[i] = keys end
            local newStd = setmetatable({ factions = perSlot }, { __index = std or {} })
            local newConf = setmetatable({ standard = newStd }, { __index = conf or {} })
            return setmetatable({ Configurations = newConf }, { __index = scenario })
        end

        -- a client's first state from the host holds picks made against the host's slot lists:
        -- give every taken slot those lists (plus an end marker, so the lobby still sees a change)
        -- and the lobby's own remapping keeps each pick where it is
        local function PrepareFresh(scenario, slotCount)
            local GUI = Up(S.upGUI)
            local info = Up(S.upInfo)
            if type(GUI) ~= 'table' or type(GUI.slots) ~= 'table' or type(info) ~= 'table' or not info.PlayerOptions then
                return
            end
            for i = 1, slotCount do
                local slot = GUI.slots[i]
                if slot and info.PlayerOptions[i] then
                    local list = SlotList(scenario, i)
                    table.insert(list, '-')
                    slot.AvailableFactions = list
                end
            end
        end

        -- a pick whose group was just switched off moves to its counterpart
        local function MoveUnoffered(slotCount, active)
            local GUI = Up(S.upGUI)
            local info = Up(S.upInfo)
            if type(GUI) ~= 'table' or type(GUI.slots) ~= 'table' or type(info) ~= 'table' or not info.PlayerOptions then
                return
            end
            for i = 1, slotCount do
                local slot = GUI.slots[i]
                local opts = info.PlayerOptions[i]
                local list = slot and slot.AvailableFactions
                if opts and list then
                    local key = list[opts.Faction]
                    if key and not Offered(key, active) then
                        local stock = S.stockOf[key]
                        for j = 1, table.getn(list) do
                            if list[j] == stock then
                                opts.Faction = j
                                break
                            end
                        end
                    end
                end
            end
        end

        local function RefreshSelector()
            local GUI = Up(S.upGUI)
            local sel = type(GUI) == 'table' and GUI.factionSelector
            if not sel or type(sel.mButtons) ~= 'table' then return end
            local active, sig = ActiveGroups()
            local relayout = sel.LFPSig ~= sig
            sel.LFPSig = sig
            local visible = 0
            for i = 1, table.getn(sel.mButtons) do
                local key = S.full[i]
                if not key or Offered(key, active) then visible = visible + 1 end
            end
            local LayoutHelpers = import('/lua/maui/layouthelpers.lua')
            local prev = nil
            for i = 1, table.getn(sel.mButtons) do
                local btn = sel.mButtons[i]
                local key = S.full[i]
                if key and S.groupOf[key] then
                    if btn.LFPHidden == nil then
                        -- stay hidden when the whole lobby is shown again
                        local baseOnHide = btn.OnHide
                        btn.OnHide = function(self, hidden)
                            if not hidden and self.LFPHidden then return true end
                            if baseOnHide then return baseOnHide(self, hidden) end
                        end
                    end
                    local hide = not Offered(key, active)
                    if btn.LFPHidden ~= hide then
                        btn.LFPHidden = hide
                        if hide then btn:Hide() else btn:Show() end
                    end
                end
                if not btn.LFPHidden then
                    if prev and relayout then
                        LayoutHelpers.RightOf(btn, prev, (visible <= 7) and 25 or 15)
                    end
                    prev = btn
                end
            end
        end

        -- at launch: AI never plays a group's faction (their code knows the base-game factions
        -- only), and every pick becomes its index in the game's faction list, which holds the
        -- base-game factions and then those of the enabled groups
        local function ToGame()
            local info = Up(S.upInfo)
            local players = type(info) == 'table' and info.PlayerOptions
            if type(players) ~= 'table' then return end
            local active = ActiveGroups()
            local gameIndex, n = {}, 0
            for i = 1, table.getn(S.full) - 1 do
                if Offered(S.full[i], active) then
                    n = n + 1
                    gameIndex[S.full[i]] = n
                end
            end
            for slot = 1, 16 do
                local p = players[slot]
                local key = type(p) == 'table' and S.full[p.Faction]
                if key then
                    local g = S.groupOf[key]
                    if g and not p.Human then
                        if Callable(g.def.AIPick) then
                            local ok, err = pcall(g.def.AIPick, p, key)
                            if not ok then Warn(err) end
                        end
                        key = S.stockOf[key]
                    end
                    if gameIndex[key] then p.Faction = gameIndex[key] end
                end
            end
        end

        local function Activate(origSlots)
            S.fn = origSlots
            S.upGUI = FindUp(origSlots, 'GUI')
            S.upInfo = FindUp(origSlots, 'gameInfo')
            S.upComm = FindUp(origSlots, 'lobbyComm')
            local upNames = FindUp(origSlots, 'FACTION_NAMES')
            if not (S.upGUI and S.upInfo and S.upComm and upNames) then
                Warn('lobby internals not found, no extra factions in the lobby')
                return
            end
            local _, names = dbg.getupvalue(origSlots, upNames)
            local playerInit = import('/lua/ui/lobby/data/playerdata.lua').PlayerData.__init
            local upDefaults = FindUp(playerInit, 'DEFAULT_MAPPING')
            local defaults = nil
            if upDefaults then
                local _, value = dbg.getupvalue(playerInit, upDefaults)
                defaults = value
            end
            if type(names) ~= 'table' or type(defaults) ~= 'table' then
                Warn('lobby faction tables not found, no extra factions in the lobby')
                return
            end
            S.names = names

            -- everything that can fail comes before the faction list changes
            local doscriptFn = rawget(_G, 'doscript')
            local FD = import('/lua/factions.lua')
            local skinsModule = import('/lua/skins/skins.lua')
            local tooltips = import('/lua/ui/help/tooltips.lua').Tooltips
            local ainames = import('/lua/ui/lobby/ainames.lua').ainames
            local UIUtil = import('/lua/ui/uiutil.lua')
            local oldUIFile = UIUtil.UIFile
            local Prefs = import('/lua/user/prefs.lua')
            local oldSetPref = Prefs.SetToCurrentProfile
            local allMods = import('/lua/mods.lua').AllMods()
            local diskInfo = rawget(_G, 'DiskGetFileInfo')
            if not Callable(doscriptFn) or type(tooltips) ~= 'table' or type(ainames) ~= 'table'
                or not Callable(oldUIFile) or not Callable(oldSetPref) or not Callable(Prefs.GetFromCurrentProfile)
                or type(allMods) ~= 'table' then
                Warn('lobby modules not found, no extra factions in the lobby')
                return
            end

            -- the lobby runs without mod hooks, so run each group's faction and skin hooks here;
            -- a hook sees the module it hooks, plus an empty __blueprints if the lobby has none
            local function HookEnv(target)
                return setmetatable({}, {
                    __index = function(_, k)
                        if k == '__blueprints' then return rawget(_G, '__blueprints') or {} end
                        return target[k]
                    end,
                    __newindex = target,
                })
            end
            local ids = {}
            for id in R.groups do table.insert(ids, id) end
            table.sort(ids)
            for n = 1, table.getn(ids) do
                local g = R.groups[ids[n]]
                local def = g.def
                local hookMod = g.mod
                if def.hookMod then hookMod = allMods[def.hookMod] end
                if not hookMod then
                    Warn(def.name .. ': ' .. tostring(def.hookMod) .. ' is not installed')
                else
                    local before = {}
                    for i = 1, table.getn(FD.Factions) do before[FD.Factions[i].Key] = true end
                    local okSkins, errSkins = pcall(doscriptFn, hookMod.location .. (def.skinsHook or '/hook/lua/skins/skins.lua'), HookEnv(skinsModule))
                    if not okSkins then Warn(def.name .. ': ' .. tostring(errSkins)) end
                    local okFactions, errFactions = pcall(doscriptFn, hookMod.location .. (def.factionsHook or '/hook/lua/factions.lua'), HookEnv(FD))
                    if not okFactions then Warn(def.name .. ': ' .. tostring(errFactions)) end
                    -- every faction the hook added belongs to the group
                    g.keys = {}
                    for i = 1, table.getn(FD.Factions) do
                        local key = FD.Factions[i].Key
                        if not before[key] then
                            S.groupOf[key] = g
                            S.stockOf[key] = def.counterparts[key]
                            table.insert(g.keys, key)
                        end
                    end
                    if table.getn(g.keys) > 0 then table.insert(S.groups, g) end
                end
            end

            -- from here on only table updates, which keep the lobby consistent with whatever the
            -- faction list now holds
            local count = table.getn(FD.Factions)
            for i = 1, count do
                local key = FD.Factions[i].Key
                S.full[i] = key
                S.index[key] = i
                if not S.groupOf[key] then table.insert(S.plain, key) end
            end
            table.insert(S.full, 'random')
            S.index.random = count + 1
            for i = 1, count do
                local f = FD.Factions[i]
                local g = S.groupOf[f.Key]
                if g then
                    if not S.index[S.stockOf[f.Key]] or S.groupOf[S.stockOf[f.Key]] then
                        Warn(g.def.name .. ': no base-game counterpart for ' .. f.Key .. ', using ' .. S.plain[1])
                        S.stockOf[f.Key] = S.plain[1]
                    end
                    local id = 'lobbyfactions_' .. f.Key
                    tooltips[id] = (g.def.tooltips and g.def.tooltips[f.Key]) or { title = f.DisplayName, description = g.def.name }
                    f.TooltipID = id
                    -- slot dropdowns: an icon the size of the base game's (18 px), when the mod has one
                    local slotIcon = g.mod.location .. g.def.textures .. f.Key .. '/slot_ico.dds'
                    if Callable(diskInfo) and diskInfo(slotIcon) then f.SmallIcon = slotIcon end
                    -- AI names are drawn by faction before AI factions are mapped back at launch
                    if not ainames[f.Key] then ainames[f.Key] = ainames[S.stockOf[f.Key]] end
                end
            end

            -- FACTION_NAMES maps lobby indices to keys; keep it in step with the faction list
            for i = 1, math.max(table.getn(names), count + 1) do
                names[i] = S.full[i]
            end
            -- players and AI with no faction set start as random, which is now the last index
            defaults.Faction = count + 1

            -- the big selector buttons: the lobby looks them up as /factionselector/<key>/
            UIUtil.UIFile = function(filespec, checkMods)
                if type(filespec) == 'string' and string.sub(filespec, 1, 17) == '/factionselector/' then
                    local _, _, key, rest = string.find(filespec, '^/factionselector/([%w_]+)/(.+)$')
                    local g = key and S.groupOf[key]
                    if g then
                        return g.mod.location .. g.def.textures .. key .. '/' .. rest
                    end
                end
                return oldUIFile(filespec, checkMods)
            end

            -- LastFaction keeps base-game numbering, so it means the same in a lobby without these
            -- mods; the exact pick is kept by key. The lobby writes a slot index (SetSlotInfo) or a
            -- selector index (the big selector); the slot's list tells which faction a slot index is
            Prefs.SetToCurrentProfile = function(fieldName, data)
                if fieldName == 'LastFaction' and type(data) == 'number' and S.ok then
                    local ok, key = pcall(function()
                        if S.slotCtx then
                            local GUI = Up(S.upGUI)
                            local slot = type(GUI) == 'table' and GUI.slots and GUI.slots[S.slotCtx]
                            return slot and slot.AvailableFactions and slot.AvailableFactions[data]
                        end
                        return S.full[data]
                    end)
                    if ok and type(key) == 'string' and S.index[key] then
                        oldSetPref('LobbyFactionPick', key)
                        data = StockNumber(key)
                    end
                end
                return oldSetPref(fieldName, data)
            end

            S.ok = true
            local text = ''
            for i = 1, table.getn(S.groups) do
                local g = S.groups[i]
                local uids = ''
                for uid in g.uids do uids = uids .. ' ' .. uid end
                text = text .. ' ' .. g.def.name .. ' (' .. table.concat(g.keys, ', ') .. '; mod' .. uids .. ')'
            end
            LOG('[LobbyFactions] factions registered:' .. text)
        end

        local wrappers = {}

        wrappers.GetSanitisedLastFaction = function(orig)
            return function()
                local faction = orig()
                if not S.ok then return faction end
                local ok, res = pcall(function()
                    local Prefs = import('/lua/user/prefs.lua')
                    local key = Prefs.GetFromCurrentProfile('LobbyFactionPick')
                    if not (type(key) == 'string' and S.index[key] and Prefs.GetFromCurrentProfile('LastFaction') == StockNumber(key)) then
                        -- no record, or LastFaction changed without one: base-game numbering
                        key = S.plain[faction] or 'random'
                    end
                    return IndexFor(key, ActiveGroups())
                end)
                if ok and res then return res end
                if not ok then Warn(res) end
                return faction
            end
        end

        wrappers.SetSlotInfo = function(orig)
            return function(slotNum, playerInfo)
                S.slotCtx = slotNum
                orig(slotNum, playerInfo)
                S.slotCtx = nil
            end
        end

        wrappers.UpdateAvailableSlots = function(orig)
            local okActivate, err = pcall(Activate, orig)
            if not okActivate then Warn(err) end
            return function(numAvailStartSpots, scenario)
                if S.ok then
                    local ok, res = pcall(function()
                        local active, sig = ActiveGroups()
                        if sig ~= S.lastSig then
                            S.lastSig = sig
                            LOG('[LobbyFactions] ' .. (sig == '' and 'no faction mod enabled, base-game factions only' or ('offering the factions of' .. sig)))
                        end
                        local keys = {}
                        for i = 1, table.getn(S.full) - 1 do
                            if Offered(S.full[i], active) then table.insert(keys, S.full[i]) end
                        end
                        local scen = scenario
                        if table.getn(keys) < table.getn(S.full) - 1 then
                            scen = OfferScenario(scenario, numAvailStartSpots, keys)
                        end
                        -- a client given a new gameInfo by the host holds the host's picks
                        local info = Up(S.upInfo)
                        local comm = Up(S.upComm)
                        local isHost = comm and comm:IsHost()
                        if info ~= S.lastInfo and not isHost then
                            PrepareFresh(scen, numAvailStartSpots)
                        else
                            MoveUnoffered(numAvailStartSpots, active)
                        end
                        S.lastInfo = info
                        return scen
                    end)
                    if ok then scenario = res else Warn(res) end
                end
                orig(numAvailStartSpots, scenario)
                if S.ok then
                    local ok, res = pcall(RefreshSelector)
                    if not ok then Warn(res) end
                end
            end
        end

        wrappers.CreateUI_Faction_Selector = function(orig)
            return function(lastFaction)
                orig(lastFaction)
                if S.ok then
                    local ok, res = pcall(RefreshSelector)
                    if not ok then Warn(res) end
                end
            end
        end

        wrappers.RefreshLobbyBackground = function(orig)
            return function(faction)
                if S.ok then
                    local key = S.full[faction or lobby.GetSanitisedLastFaction()]
                    if key and S.groupOf[key] then faction = S.index[S.stockOf[key]] end
                end
                return orig(faction)
            end
        end

        wrappers.InitHostUtils = function(orig)
            local upHost = FindUp(orig, 'HostUtils')
            if not upHost then
                Warn('HostUtils not found, AI players cannot be set to an extra faction')
            end
            return function()
                orig()
                if not (S.ok and upHost) then return end
                local _, hostUtils = dbg.getupvalue(orig, upHost)
                if type(hostUtils) ~= 'table' or not Callable(hostUtils.SendArmySettingsToServer) then return end
                local send = hostUtils.SendArmySettingsToServer
                -- runs at launch after factions are final and AI names are drawn, before the launch broadcast
                hostUtils.SendArmySettingsToServer = function()
                    local ok, res = pcall(ToGame)
                    if not ok then Warn(res) end
                    return send()
                end
            end
        end

        return wrappers
    end

    -- which installed mod this copy of the file belongs to
    local myMod = nil
    local okMods, allMods = pcall(function() return import('/lua/mods.lua').AllMods() end)
    if okMods and type(allMods) == 'table' then
        local myName = __moduleinfo.name
        for _, mod in allMods do
            if type(mod) == 'table' and mod.location and mod.uid
                and string.lower(mod.location .. '/lua/AI/LobbyOptions/lobbyoptions.lua') == myName then
                myMod = mod
            end
        end
    end

    if not myMod then
        Warn('no installed mod matches ' .. tostring(__moduleinfo.name))
    elseif type(lobby) ~= 'table' or rawget(lobby, 'UpdateAvailableSlots') ~= nil then
        Warn(GROUP.name .. ': not loaded by the lobby, no extra factions in the lobby')
    elseif type(dbg) ~= 'table' or not dbg.getinfo or not dbg.getupvalue then
        Warn(GROUP.name .. ': debug library not available, no extra factions in the lobby')
    else
        -- every mod using this patch registers its factions; installed copies of one mod share a group
        local R = rawget(_G, 'LobbyFactionPicker')
        if not R then
            R = { groups = {}, version = 0 }
            rawset(_G, 'LobbyFactionPicker', R)
        end
        local group = R.groups[GROUP.id]
        if not group then
            group = { def = GROUP, mod = myMod, uids = {} }
            R.groups[GROUP.id] = group
        end
        group.uids[myMod.uid] = true
        if VERSION > R.version then
            R.version = VERSION
            R.factory = function() return MakeWrappers(R) end
        end

        -- the first copy catches the lobby's functions as lobby.lua defines them; the wrappers
        -- come from the newest copy, which has registered by then (the lobby imports every mod's
        -- file before it defines any of them)
        if not R.catcher then
            local prevMt = getmetatable(lobby)
            local prevNewIndex = prevMt and prevMt.__newindex
            local catcher = {}
            R.catcher = catcher
            catcher.__index = (prevMt and prevMt.__index) or _G
            -- the wrappers are built when the first of these is defined, long after every mod's file
            -- has registered, so the newest copy's are used
            local first = { GetSanitisedLastFaction = true, SetSlotInfo = true, UpdateAvailableSlots = true,
                CreateUI_Faction_Selector = true, RefreshLobbyBackground = true, InitHostUtils = true }
            catcher.__newindex = function(t, k, v)
                if not R.wrappers and first[k] then
                    local ok, res = pcall(R.factory)
                    if ok and type(res) == 'table' then R.wrappers = res else R.wrappers = {}; Warn(res) end
                    R.pending = 0
                    for _ in R.wrappers do R.pending = R.pending + 1 end
                end
                local wrap = R.wrappers and R.wrappers[k]
                if wrap and Callable(v) then
                    R.wrappers[k] = nil
                    R.pending = R.pending - 1
                    local ok, res = pcall(wrap, v)
                    if ok and Callable(res) then v = res else Warn(res) end
                end
                if R.wrappers and R.pending == 0 and getmetatable(t) == catcher then
                    setmetatable(t, prevMt)
                end
                if Callable(prevNewIndex) then
                    prevNewIndex(t, k, v)
                else
                    rawset(t, k, v)
                end
            end
            setmetatable(lobby, catcher)
        end
    end
end