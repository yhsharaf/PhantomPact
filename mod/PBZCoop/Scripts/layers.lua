-- (1.9.19) A place the story changes, the same in both worlds.
--
-- The game changes a place's look and people with world layers (data layers): a flow step, SetDataLayerVisibility
-- (/Game/PBZContent/Blueprint/FlowGraph/FlowGraphNode/SetDataLayerVisibility, a run-once node with its DataLayerAsset list
-- and IsLoad), switches a set of them on or off; no flag stands for them (DT_TagToDataLayer is empty). flowsync.lua tells
-- the host's flow steps, but a guest only marks a step done (ExecuteNodeGuid), it never runs it: the layers it switches
-- were never switched on the guest's, and the step, marked done there, never ran there later either. A report on an older
-- version: the post station in Beiqi canyon, its people infected on the host's screen after a talk with Lao Gentou,
-- normal on the guest's, and in the guest's own play too.
--
-- So the host tells its world's story layers: each runtime layer of this map whose state isn't what it starts as
-- (GetInitialRuntimeState), as they change and every SNAP_S (a guest just linked, or come to this map, gets them too). A
-- guest on the same map puts each in that state the game's way, when its own differs, and says so in the log. Distant
-- scenery layers (graphics, not story) are left alone. Nothing is taken with FollowHostStory = Off.
--
-- DLAY <map> <state>:<layer asset path>;...   (host to guests; state 0 unloaded, 1 loaded, 2 activated)

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local layers = { on = true, LOOK_S = 3.0, SNAP_S = 30, CHUNK = 520, applied = 0 }
    layers.SKIP_WORDS = { "yuanjing", "distant", "scenery", "hlod", "lod_", "fake", "weather", "lighting", "sky" }
    local STATES = { [0] = "unloaded", [1] = "loaded", [2] = "activated" }
    local told = { sig = nil, at = -1e9, map = nil }
    local said = {}

    local function once(key, text)
        if not said[key] then
            said[key] = true
            log(text)
        end
    end

    local function skipLayer(path)
        local l = tostring(path):lower()
        for _, w in ipairs(layers.SKIP_WORDS) do
            if l:find(w, 1, true) then
                return true
            end
        end
        return false
    end

    -- The world's data layer manager (not the class default).
    local function manager()
        local found = nil
        pcall(function()
            for _, m in ipairs(FindAllOf("DataLayerManager") or {}) do
                if valid(m) and not m:GetFullName():find("Default__", 1, true) then
                    found = m
                    return
                end
            end
        end)
        return found
    end

    local function pathOf(obj)
        local ok, p = pcall(function() return obj:GetPathName() end)
        if ok and type(p) == "string" then
            return p
        end
        ok, p = pcall(function() return obj:GetFullName():match("^%S+%s+(.+)$") end)
        return ok and p or nil
    end

    -- This map's runtime layers not in the state they start as: path -> state.
    local function storyLayers(m)
        local out = {}
        pcall(function()
            local list = m:GetDataLayerInstances()
            for i = 1, #list do
                pcall(function()
                    local inst = list[i]:get()
                    if valid(inst) and inst:IsRuntime() then
                        local state = tonumber(m:GetDataLayerInstanceRuntimeState(inst))
                        local init = tonumber(inst:GetInitialRuntimeState())
                        local asset = inst:GetAsset()
                        local path = valid(asset) and pathOf(asset) or nil
                        if path and state and init and state ~= init and not skipLayer(path) then
                            out[path] = state
                        end
                    end
                end)
            end
        end)
        return out
    end

    -- Host: what to tell, as it changes and every SNAP_S.
    local function hostLook(now)
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local m = manager()
        if not m then
            once("nomgr", "World layers: no layer manager in this world (nothing to tell).")
            return
        end
        local map = game.mapName and game.mapName(pawn) or "?"
        local cur = storyLayers(m)
        local items = {}
        for path, state in pairs(cur) do
            items[#items + 1] = state .. ":" .. path
        end
        table.sort(items)
        local sig = map .. "|" .. table.concat(items, ";")
        if sig == told.sig and now - told.at < layers.SNAP_S then
            return
        end
        local changed = sig ~= told.sig
        told.sig, told.at, told.map = sig, now, map
        if #items == 0 then
            return
        end
        local piece, size = {}, 0
        for _, it in ipairs(items) do
            if size + #it + 1 > layers.CHUNK and #piece > 0 then
                coop.sendEvent("DLAY", map .. " " .. table.concat(piece, ";"))
                piece, size = {}, 0
            end
            piece[#piece + 1] = it
            size = size + #it + 1
        end
        if #piece > 0 then
            coop.sendEvent("DLAY", map .. " " .. table.concat(piece, ";"))
        end
        if changed then
            log(string.format("World layers: %d of this map's (%s) not as they start, told to the other player.", #items, map))
        end
    end

    -- Guest: put a layer in the host's state, the game's way first (its game mode's own call), else the world's manager.
    local function apply(m, path, state)
        local asset = StaticFindObject(path)
        if not valid(asset) and type(LoadAsset) == "function" then
            pcall(LoadAsset, path:match("^([^%.]+)"))
            asset = StaticFindObject(path)
        end
        if not valid(asset) then
            once("noasset " .. path, "World layers: the host's " .. path .. " isn't known here.")
            return false
        end
        local inst = select(2, pcall(function() return m:GetDataLayerInstanceFromAsset(asset) end))
        if valid(inst) then
            local now = tonumber(select(2, pcall(function() return m:GetDataLayerInstanceRuntimeState(inst) end)))
            if now == state then
                return false                -- (as the host's already)
            end
        end
        local _, pawn = api.getPlayer1()
        local done = false
        pcall(function()
            local gm = api.gs():GetGameMode(pawn)
            if valid(gm) then
                gm:SetDataLayerAssetStateRecursive(asset, state)
                done = true
            end
        end)
        if not done then
            done = pcall(function() m:SetDataLayerRuntimeState(asset, state, true) end)
        end
        if done then
            layers.applied = layers.applied + 1
            log(string.format("World layers: %s %s here, as in the host's world (the story changed this place there).",
                path:match("([^/%.]+)$") or path, STATES[state] or tostring(state)))
        end
        return done
    end

    coop.handlers.DLAY = function(rest)
        if coop.isHost() or not layers.on then
            return
        end
        if api.story and (api.story.follow == false or api.story.mismatch) then
            return                          -- (FollowHostStory = Off, or another story table)
        end
        local map, list = tostring(rest or ""):match("^(%S+) (.+)$")
        if not (map and list) then
            return
        end
        local _, pawn = api.getPlayer1()
        if not valid(pawn) or (game.mapName and game.mapName(pawn) ~= map) then
            return                          -- (another map: told again every SNAP_S, taken once here)
        end
        local m = manager()
        if not m then
            return
        end
        for item in list:gmatch("[^;]+") do
            local s, path = item:match("^(%d):(.+)$")
            local state = tonumber(s)
            if state and path and STATES[state] and not skipLayer(path) then
                pcall(apply, m, path, state)
            end
        end
    end

    local nextLook = 0
    coop.extraTicks.layers = function()
        local now = os.clock()
        if now < nextLook then
            return
        end
        nextLook = now + layers.LOOK_S
        if not (layers.on and net.enabled and coop.linked and coop.linked() and coop.isHost()) then
            if not (net.enabled) then
                told.sig = nil
            end
            return
        end
        if net.pvp or net.arena then
            return
        end
        pcall(hostLook, now)
    end

    return layers
end
