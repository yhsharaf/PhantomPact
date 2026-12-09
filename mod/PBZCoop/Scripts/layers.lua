-- (444) A place the story changes, the same in both worlds (issue 22). From pull request 25, by XxaymanXx.
--
-- The game changes a place's look and people with world layers (data layers): a flow step, SetDataLayerVisibility
-- (/Game/PBZContent/Blueprint/FlowGraph/FlowGraphNode/SetDataLayerVisibility, a run-once node with its DataLayerAsset list
-- and IsLoad), switches a set of them on or off; no flag stands for them (DT_TagToDataLayer is empty). flowsync.lua tells
-- the host's flow steps, but a guest only marks a step done (ExecuteNodeGuid), it never runs it: the layers it switches
-- were never switched on the guest's, and the step, marked done there, never ran there later either. Issue 22, on 1.7.8:
-- the post station in Beiqi canyon, its people infected on the host's screen after a talk with Lao Gentou, normal on the
-- guest's, and in the guest's own play too.
--
-- So the host tells its world's story layers: each runtime layer of this map whose state isn't what it starts as
-- (GetInitialRuntimeState), as they change and every SNAP_S (a guest just linked, or come to this map, gets them too). A
-- guest on the same map puts each in that state the game's way, when its own differs, and says so in the log. Distant
-- scenery layers (graphics, not story) are left alone. Nothing is taken with FollowHostStory = Off.
--
-- (ours) Off unless WorldLayers = On in PhantomPact.ini, each PC by its own setting: the host's tells, a guest's takes.
-- It switches parts of a world on and off, and we haven't seen it in the game (12-09).
-- (ours) Only a layer this world has: a guest goes through its own world's list of layers, and a path from the network
-- that isn't in it is never looked up or loaded (the contributor's loaded the asset it named). And only the host's word.
-- (ours) A picture the host's world has held for two looks: what a load switches for a moment isn't told. And taken at a
-- quiet moment, as flowsync's flags are: not under a scene or a talk, not in this player's own boss fight, not with
-- this player down. (Nor in the quiet after a load, on either side: coop.lua runs no module's tick in it.) What waits is
-- taken at the first quiet look, while the host still tells it: a picture not heard of for HEARD_S is nobody's.
-- (ours) Put back: a layer taken from the host that the host has as it starts again (its whole picture says so, DLAYE)
-- goes back to how it starts here too. Only what this module switched here: a layer this player's own game changed is
-- its own.
-- (ours) Switched by the state read back, not by a call that didn't throw; and a layer whose switch another's undid (a
-- parent's goes down to its children) is switched again, PASSES times at most.
-- (ours) A look's cost is measured: one over SLOW_MS and the host looks every SLOW_LOOK_S from then on, said once.
--
-- DLAY <map> <state>:<layer asset path>;...   (host to guests; state 0 unloaded, 1 loaded, 2 activated. An older version
--                                              ignores it.)
-- DLAYE <map> <n>                             (ours; host to guests: that was the whole picture, n layers. The same.)

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local layers = { on = false, LOOK_S = 3.0, SNAP_S = 30.0, CHUNK = 520, SLOW_MS = 8.0, SLOW_LOOK_S = 15.0,
        RECHECK_S = 120.0, HEARD_S = 75.0, PATH_MOST = 300, ITEMS_MOST = 400, TRIES = 3, PASSES = 4, SAID_MOST = 300,
        NAMES_MOST = 24,
        applied = 0, putBack = 0, looks = 0, lastMs = 0 }
    layers.SKIP_WORDS = { "yuanjing", "distant", "scenery", "hlod", "lod_", "fake", "weather", "lighting", "sky" }
    local STATES = { [0] = "unloaded", [1] = "loaded", [2] = "activated" }
    local said, saidN = {}, 0
    local nextLook = 0

    local function once(key, text)
        if not said[key] and saidN < layers.SAID_MOST then
            said[key] = true
            saidN = saidN + 1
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

    local function short(path)
        return tostring(path):match("([^/%.]+)$") or tostring(path)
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

    -- This world's runtime layers, scenery left out: fn(path, state, init, asset) for each. How many there were.
    local function each(m, fn)
        local n = 0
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
                        if path and state and init and not skipLayer(path) then
                            n = n + 1
                            fn(path, state, init, asset)
                        end
                    end
                end)
            end
        end)
        return n
    end

    local function here(pawn)
        local map = valid(pawn) and game.mapName and game.mapName(pawn) or nil
        return map ~= "?" and map or nil
    end

    -- Host ------------------------------------------------------------------------------------------------------------
    local told = { sig = nil, at = -1e9, seen = nil }

    -- What to tell, as it changes and every SNAP_S.
    local function hostLook(now)
        local _, pawn = api.getPlayer1()
        local map = here(pawn)
        if not map then
            return
        end
        local m = manager()
        if not m then
            once("nomgr", "World layers: no layer manager in this world (nothing to tell).")
            return
        end
        local items, more = {}, 0
        local t0 = os.clock()
        local all = each(m, function(path, state, init)
            if state ~= init and #path <= layers.PATH_MOST then
                if #items < layers.ITEMS_MOST then
                    items[#items + 1] = state .. ":" .. path
                else
                    more = more + 1
                end
            end
        end)
        layers.lastMs = (os.clock() - t0) * 1000
        layers.looks = layers.looks + 1
        once("map " .. map, string.format("World layers: %d layers on this map (%s), a look at them took %.1f ms.", all, map,
            layers.lastMs))
        if layers.lastMs > layers.SLOW_MS and layers.lookS ~= layers.SLOW_LOOK_S then
            layers.lookS = layers.SLOW_LOOK_S
            log(string.format("World layers: a look took %.1f ms (%d layers): looked at every %.0f s from now on.",
                layers.lastMs, all, layers.SLOW_LOOK_S))
        end
        table.sort(items)
        local sig = map .. "|" .. table.concat(items, ";")
        if sig == told.sig then
            if now - told.at < layers.SNAP_S then
                return
            end
        elseif sig ~= told.seen then
            told.seen = sig             -- (new this look: told if it still stands at the next)
            return
        end
        local changed = sig ~= told.sig
        told.sig, told.at, told.seen = sig, now, nil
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
        if more == 0 then
            coop.sendEvent("DLAYE", map .. " " .. #items)
        else
            -- (Not the whole picture: nothing may be put back on it.)
            once("many " .. map, string.format("World layers: %d of this map's (%s) aren't as they start: the first %d are told.",
                #items + more, map, #items))
        end
        if changed then
            log(string.format("World layers: %d of this map's (%s) not as they start, told to the other player.", #items, map))
        end
    end

    -- Guest -----------------------------------------------------------------------------------------------------------
    -- want: the host's picture of its map, as told: items path -> state; round and count, the telling under way; whole,
    -- once a telling came whole (then what isn't in it, the host has as it starts); heardAt, when it was last told.
    local function fresh(map)
        return { map = map, items = {}, round = {}, count = 0, whole = false, heardAt = os.clock() }
    end
    local want = fresh(nil)
    local took = {}             -- path -> true: switched here by this module, in this world
    local failed = {}           -- path -> looks at which the game wouldn't switch it
    local worldOf = nil         -- this world's layer manager's address (a new world has another)
    local dirty = false
    local done = { sig = nil, at = -1e9 }

    -- (The host's word alone: from is another guest's slot, passed on by a party's relay.)
    local function taking(from)
        return layers.on and from == nil and not coop.isHost()
            and not (api.story and (api.story.follow == false or api.story.mismatch))
    end

    coop.handlers.DLAY = function(rest, from)
        if not taking(from) then
            return                          -- (FollowHostStory = Off, or another story table: nothing is taken)
        end
        local map, list = tostring(rest or ""):match("^(%S+) (.+)$")
        if not (map and list) or #list > layers.CHUNK + layers.PATH_MOST then
            return
        end
        if map ~= want.map then
            want = fresh(map)
        end
        want.heardAt = os.clock()
        for item in list:gmatch("[^;]+") do
            local s, path = item:match("^(%d):(.+)$")
            local state = tonumber(s)
            if state and path then
                want.count = want.count + 1
                if STATES[state] and #path <= layers.PATH_MOST and not skipLayer(path) then
                    want.items[path] = state
                    want.round[path] = true
                end
            end
        end
        dirty = true
    end

    coop.handlers.DLAYE = function(rest, from)
        if not taking(from) then
            return
        end
        local map, n = tostring(rest or ""):match("^(%S+) (%d+)$")
        n = tonumber(n)
        if not (map and n) then
            return
        end
        if map ~= want.map then
            want = fresh(map)
        end
        want.heardAt = os.clock()
        if want.count == n then
            for path in pairs(want.items) do
                if not want.round[path] then
                    want.items[path] = nil      -- (not in this telling: the host has it as it starts again)
                end
            end
            want.whole = true
        else
            once("pieces", string.format("World layers: the host's picture didn't come whole (%d of %d layers): what it"
                .. " names is taken, nothing is put back on it.", want.count, n))
        end
        want.round, want.count = {}, 0
        dirty = true
        nextLook = 0                        -- (the whole telling is here: taken at the next frame)
    end

    local function quiet(pawn)
        local ownFight = net.ownBosses and #net.ownBosses() > 0
        return valid(pawn) and not game.isDead(pawn) and not (game.sequenceOn or game.inCutscene)() and not ownFight
            and not (game.inDialogue and game.inDialogue())
    end

    -- One of this world's layers put in a state, the game's way first (its game mode's own call), else the world's
    -- manager. Done by the state read back.
    local function put(m, pawn, asset, state)
        local function read()
            local got = nil
            pcall(function()
                got = tonumber(m:GetDataLayerInstanceRuntimeState(m:GetDataLayerInstanceFromAsset(asset)))
            end)
            return got
        end
        local called = pcall(function()
            local gm = api.gs():GetGameMode(pawn)
            if not valid(gm) then
                error("no game mode")
            end
            gm:SetDataLayerAssetStateRecursive(asset, state)
        end)
        local got = read()
        if not called or (got ~= nil and got ~= state) then
            called = pcall(function() m:SetDataLayerRuntimeState(asset, state, true) end)
            got = read()
        end
        if got ~= nil then
            return got == state
        end
        return called                       -- (a state that can't be read back: the call's own word)
    end

    local function wantSig()
        local items = {}
        for path, state in pairs(want.items) do
            items[#items + 1] = state .. ":" .. path
        end
        table.sort(items)
        return tostring(want.map) .. "|" .. (want.whole and "w" or "p") .. "|" .. table.concat(items, ";")
    end

    -- The host's picture taken here: on its map, at a quiet moment.
    local function take(now)
        local _, pawn = api.getPlayer1()
        local map = here(pawn)
        if not map or not want.map then
            return
        end
        if map ~= want.map then
            dirty = false                   -- (another map: told again every SNAP_S, taken once this player is on it)
            return
        end
        if now - want.heardAt > layers.HEARD_S then
            dirty = false                   -- (told too long ago, by a host gone since or one that tells no more: nobody's)
            return
        end
        if not quiet(pawn) then
            return                          -- (waits: asked again next look)
        end
        local m = manager()
        if not m then
            return
        end
        local addr = select(2, pcall(function() return m:GetAddress() end))
        if addr ~= worldOf then
            worldOf, took, failed, done.sig = addr, {}, {}, nil     -- (a new world: nothing of this module's in it)
        end
        local sig = wantSig()
        if sig == done.sig and now - done.at < layers.RECHECK_S then
            dirty = false                   -- (the same picture, taken already)
            return
        end
        local logged, missed, known = {}, {}, nil
        for _ = 1, layers.PASSES do
            local todo, seen = {}, {}
            each(m, function(path, state, init, asset)
                seen[path] = true
                local to, back = want.items[path], false
                if to == nil and took[path] and want.whole then
                    to, back = init, true
                end
                if to ~= nil and to ~= state then
                    if (failed[path] or 0) < layers.TRIES and not missed[path] then
                        todo[#todo + 1] = { path = path, to = to, back = back, asset = asset }
                    end
                elseif back then
                    took[path] = nil        -- (as it starts already)
                end
            end)
            known = known or seen
            if #todo == 0 then
                break
            end
            for _, t in ipairs(todo) do
                if put(m, pawn, t.asset, t.to) then
                    took[t.path] = (not t.back) or nil
                    if not logged[t.path] then
                        logged[t.path] = true
                        if t.back then
                            layers.putBack = layers.putBack + 1
                            log(string.format("World layers: %s %s here again, as it starts: the host's world has it so"
                                .. " again.", short(t.path), STATES[t.to] or tostring(t.to)))
                        else
                            layers.applied = layers.applied + 1
                            log(string.format("World layers: %s %s here, as in the host's world (the story changed this"
                                .. " place there).", short(t.path), STATES[t.to] or tostring(t.to)))
                        end
                    end
                else
                    missed[t.path] = true
                end
            end
        end
        for path in pairs(missed) do
            failed[path] = (failed[path] or 0) + 1
            if failed[path] >= layers.TRIES then
                once("failed " .. path, "World layers: " .. short(path) .. " couldn't be switched here (left as it is).")
            end
        end
        for path in pairs(want.items) do
            if known and not known[path] then
                once("unknown " .. path, "World layers: the host's " .. short(path) .. " isn't a layer of this world (left"
                    .. " alone).")
            end
        end
        done.sig, done.at, dirty = sig, now, false
        for _, n in pairs(failed) do
            if n < layers.TRIES then
                done.sig, dirty = nil, true     -- (one the game didn't switch: tried again next look, TRIES in all)
                break
            end
        end
    end

    -- For the play log's mark (F7): this world's story layers, to hold against the other player's.
    function layers.snap()
        if not layers.on then
            return nil
        end
        local _, pawn = api.getPlayer1()
        local map = here(pawn)
        local m = map and manager() or nil
        if not m then
            return "world layers: no layer manager in this world"
        end
        local names, changed = {}, 0
        local all = each(m, function(path, state, init)
            if state ~= init then
                changed = changed + 1
                names[#names + 1] = short(path) .. "=" .. state
            end
        end)
        table.sort(names)
        for i = #names, layers.NAMES_MOST + 1, -1 do
            names[i] = nil
        end
        local mine = 0
        for _ in pairs(took) do
            mine = mine + 1
        end
        return string.format("world layers (%s): %d of %d not as they start%s%s", map, changed, all,
            #names > 0 and (": " .. table.concat(names, " ")) or "",
            mine > 0 and string.format("; %d taken from the host", mine) or "")
    end

    coop.extraTicks.layers = function()
        local now = os.clock()
        if now < nextLook then
            return
        end
        nextLook = now + (layers.lookS or layers.LOOK_S)
        if not (layers.on and net.enabled and coop.linked and coop.linked()) then
            told.sig, told.seen = nil, nil
            if dirty or want.map then
                want, dirty, done.sig = fresh(nil), false, nil      -- (no host: its picture is nobody's)
            end
            return
        end
        if net.pvp or net.arena then
            return
        end
        -- (445: one search of every object a frame. A frame that has had one: this look comes back at the next turn.)
        if game.maySearch and not game.maySearch() then
            nextLook = now
            return
        end
        local began = net.lookBegan and net.lookBegan()     -- (the play log's "longest look", coop.lua)
        local looked = false
        if coop.isHost() then
            looked = true
            pcall(hostLook, now)
        elseif dirty and taking(nil) then
            looked = true
            local ok, err = pcall(take, now)
            if not ok then
                dirty = false
                once("take", "World layers: taking the host's picture failed (" .. tostring(err) .. ").")
            end
        end
        if looked and game.searched then
            game.searched()         -- (this frame is taken, from the look's end)
        end
        if began and looked then
            net.lookTook("layers", began)
        end
    end

    return layers
end
