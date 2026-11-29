-- (1.9.36) A boss fight the game resets, said as one; and the arena's edge while its walls are down.
--
-- The game ends a boss fight when it "goes off combat" (its boss loses the players it fought, one who left the area): the
-- arena's fog walls are opened by its group's script (MobGroupScript_LinkFogDoor: FogDoorsToDeactivateOnOffCombat, beside
-- ...OnClear and ...PlayerDead; bRequirePlayerInside), the boss goes back whole and the fight can begin again. Some arenas
-- take their walls down in a phase (a report on Scavenger's third phase in Xigu, sp:Scavenger_Seq101: a player knocked past
-- where the arena ended, the bar gone for 4 s and back at 100%, the wall opened and shut). Nobody died, nobody rested, and
-- on both screens it read as the mod refilling the boss.
--
-- 1. Reset: a fight that was on here (pbz game.bossActors: this game's own or the one shown for the partner's) is over with
--    its boss alive and below LOW of its health, and within HEAL_WAIT_S that boss stands at WHOLE of it again, while nobody
--    was down, rested or watching a scene in EXCUSE_S: logged and told on screen as a reset. A bar back within FLICKER_S is
--    the same fight (a phase's).
-- 2. Edge: at a fight's start, its arena's fog walls (BP_FogDoor_C within DOOR_CM of the boss) are noted: a closed ring by
--    its points, an open line (a gate) by which side of it the boss stood. While every one of them is down in this world
--    and the fight goes on, this player past that line (out of the ring, or on the far side of a gate within GATE_CM of it)
--    for OUT_S is told to come back in; a partner in a fight past it is told of too. Arenas with no wall near: nothing to go
--    by (said once). The line is the wall's, not the game's own leash (that isn't in its files): a warning, nothing more.
-- fightedge.on = false turns both off.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local fe = { on = true, LOOK_S = 1.0, DOOR_CM = 6000, EXCUSE_S = 25.0, HEAL_WAIT_S = 8.0, FLICKER_S = 2.5,
        LOW = 0.90, WHOLE = 0.95, GATE_CM = 4000, FLOOR_CM = 2000, OUT_S = 1.5, TIP_S = 20.0, resets = 0, warned = 0 }
    local SPLINE_MESH = "/Script/Engine.SplineMeshComponent"
    local fights = {}           -- boss address -> { actor, name, hp, most, doors, outSince = {}, startedAt }
    local ended = {}            -- boss address -> { actor, name, at, hp, most, why }
    local lastRest = -1e9
    local lookAt = 0
    local tipAt = {}
    local noDoorsSaid = {}

    local function active()
        return fe.on and net.enabled and coop.linked() and not net.pvp and not net.arena
    end

    local function notify(key, text)
        log(text)
        if api.status and api.status.notify then
            pcall(api.status.notify, key, text)
        end
    end

    local function idOf(actor, addr)
        local ok, id = pcall(function() return game.enemyId(actor, addr) end)
        if ok and id then
            return id
        end
        local okN, n = pcall(function() return actor:GetFName():ToString() end)
        return okN and n or "?"
    end

    local function flat(a, b)
        return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2)
    end

    -- (A rest anywhere, this player's or a partner's: bell, death, sit, partnersit, gone.)
    if coop.restListeners then
        coop.restListeners.fightedge = function()
            lastRest = os.clock()
        end
    end

    -- Why a fight's end isn't a reset, or nil.
    function fe.excuse(now)
        if net.deadSince ~= nil or now - (net.upAt or -1e9) < fe.EXCUSE_S then
            return "you were down"
        end
        for _, p in ipairs(coop.partners and coop.partners() or {}) do
            if p.partnerGone then
                return "your partner is gone"
            end
            if p.downSeenAt and now - p.downSeenAt < fe.EXCUSE_S then
                return "your partner was down"
            end
            local t = p.target
            if t and t.Hp and t.Hp <= 0 then
                return "your partner is down"
            end
        end
        if now - lastRest < fe.EXCUSE_S then
            return "a rest"
        end
        if (game.inCutscene and game.inCutscene()) or (net.target ~= nil and net.target.Cine == true) then
            return "a scene"
        end
        return nil
    end

    -- (1) ---------------------------------------------------------------------------------------------------------------
    local function noteEnd(addr, f, now)
        if not (valid(f.actor) and not (game.isDead and game.isDead(f.actor))) then
            return
        end
        if not (f.hp and f.most and f.most > 0 and f.hp < f.most * fe.LOW) then
            return
        end
        ended[addr] = { actor = f.actor, name = f.name, at = now, hp = f.hp, most = f.most, why = fe.excuse(now) }
    end

    local function lookEnded(now)
        for addr, e in pairs(ended) do
            if now - e.at > fe.HEAL_WAIT_S or not valid(e.actor) or (game.isDead and game.isDead(e.actor)) then
                ended[addr] = nil
            elseif now - e.at >= fe.FLICKER_S then
                local hp, most = game.getHealth(e.actor)
                if hp and most and most > 0 and hp >= most * fe.WHOLE then
                    ended[addr] = nil
                    local why = e.why or fe.excuse(now)
                    if why then
                        log(string.format("The fight with %s ended and its boss is whole again (%.0f -> %.0f), after %s.",
                            e.name, e.hp, hp, why))
                    else
                        fe.resets = fe.resets + 1
                        log(string.format("The fight with %s reset with nobody down or resting: the game ended it and the boss is"
                            .. " whole again (%.0f -> %.0f of %.0f). The game ends a fight when its boss loses the players (one"
                            .. " who left its arena; some phases take the walls down).", e.name, e.hp, hp, most))
                        notify("fightreset", "the fight reset with nobody down: the boss is whole again. Someone likely left"
                            .. " the arena (its walls are down in some phases): stay inside it.")
                    end
                end
            end
        end
    end

    -- (2) ---------------------------------------------------------------------------------------------------------------
    local function doorClosed(door)
        local closed = false
        pcall(function()
            local meshes = door:K2_GetComponentsByClass(StaticFindObject(SPLINE_MESH))
            for i = 1, #meshes do
                local m = meshes[i]
                pcall(function() m = m:get() end)
                if m:GetCollisionEnabled() ~= 0 then
                    closed = true
                    return
                end
            end
        end)
        return closed
    end

    local function nearOn(door, spot)
        local ok, at, right = pcall(function()
            local s = door.Spline
            return s:FindLocationClosestToWorldLocation(spot, 1), s:FindRightVectorClosestToWorldLocation(spot, 1)
        end)
        if ok and at and at.X and right and right.X then
            return at, right
        end
        return nil
    end

    function fe.doorsOf(center)
        local out = {}
        for _, door in ipairs(FindAllOf("BP_FogDoor_C") or {}) do
            pcall(function()
                local at, right = nearOn(door, center)
                if not at or flat(at, center) > fe.DOOR_CM then
                    return
                end
                local s = door.Spline
                local pts, n = {}, s:GetNumberOfSplinePoints()
                for i = 0, n - 1 do
                    local p = s:GetLocationAtSplinePoint(i, 1)
                    pts[#pts + 1] = { X = p.X, Y = p.Y, Z = p.Z }
                end
                local loop = false
                pcall(function() loop = s:IsClosedLoop() == true end)
                if not loop then
                    pcall(function() loop = door.bIsClosedSpline == true end)
                end
                local d = { door = door, pts = pts, loop = loop and #pts >= 3 }
                if not d.loop then
                    d.arenaSide = ((center.X - at.X) * right.X + (center.Y - at.Y) * right.Y) >= 0
                end
                local z = 0
                for _, p in ipairs(pts) do
                    z = z + p.Z
                end
                d.z = #pts > 0 and z / #pts or center.Z
                out[#out + 1] = d
            end)
        end
        return out
    end

    local function inRing(pts, x, y)
        local inside, j = false, #pts
        for i = 1, #pts do
            local a, b = pts[i], pts[j]
            if ((a.Y > y) ~= (b.Y > y)) and (x < (b.X - a.X) * (y - a.Y) / ((b.Y - a.Y) ~= 0 and (b.Y - a.Y) or 1e-9) + a.X) then
                inside = not inside
            end
            j = i
        end
        return inside
    end

    -- Past this fight's wall line: the wall it's past, or nil.
    function fe.outside(f, spot)
        for _, d in ipairs(f.doors) do
            if math.abs(spot.Z - d.z) <= fe.FLOOR_CM then
                if d.loop then
                    if not inRing(d.pts, spot.X, spot.Y) then
                        return d
                    end
                elseif valid(d.door) then
                    local at, right = nearOn(d.door, spot)
                    if at and flat(at, spot) <= fe.GATE_CM then
                        local side = ((spot.X - at.X) * right.X + (spot.Y - at.Y) * right.Y) >= 0
                        if side ~= d.arenaSide then
                            return d
                        end
                    end
                end
            end
        end
        return nil
    end

    -- Every wall of it down in this world (none of them blocking): the line is all there is.
    function fe.wallsDown(f)
        if #f.doors == 0 then
            return false
        end
        for _, d in ipairs(f.doors) do
            if valid(d.door) and doorClosed(d.door) then
                return false
            end
        end
        return true
    end

    local function tip(key, now, text)
        if now - (tipAt[key] or -1e9) < fe.TIP_S then
            return
        end
        tipAt[key] = now
        fe.warned = fe.warned + 1
        notify("arenaedge" .. key, text)
    end

    local function watchEdge(f, now)
        if #f.doors == 0 then
            return
        end
        local down = fe.wallsDown(f)
        -- This player: only while this world's walls are down (shut, they can't be past them).
        local me = nil
        if down then
            pcall(function()
                local _, pawn = api.getPlayer1()
                if valid(pawn) and not game.isDead(pawn) then
                    me = pawn:K2_GetActorLocation()
                end
            end)
        end
        if me and fe.outside(f, me) then
            f.outSince.me = f.outSince.me or now
            if now - f.outSince.me >= fe.OUT_S then
                tip("me", now, "you're outside " .. f.name .. "'s arena and its walls are down: get back in, or the"
                    .. " game ends the fight and the boss is whole again.")
            end
        else
            f.outSince.me = nil
        end
        -- A partner in a fight: wherever this world's walls stand (a guest's are this mod's, shut for the host's fight).
        for _, p in ipairs(coop.partners and coop.partners() or {}) do
            local t = p.target
            local key = "p" .. tostring(p.number or 1)
            if t and t.X and not p.partnerGone and (p.fights == true or net.partnerFighting) and (t.Hp or 1) > 0
                and (t.Map == nil or t.Map == net.localMap) and fe.outside(f, t) then
                f.outSince[key] = f.outSince[key] or now
                if now - f.outSince[key] >= fe.OUT_S then
                    tip(key, now, "your partner is outside " .. f.name .. "'s arena (its walls are down there): the game may"
                        .. " end the fight and make the boss whole again.")
                end
            else
                f.outSince[key] = nil
            end
        end
    end

    local function look(now)
        local live = {}
        for _, a in ipairs(game.bossActors and game.bossActors() or {}) do
            if valid(a) and not (game.isDead and game.isDead(a)) then
                local addr = a:GetAddress()
                live[addr] = true
                local f = fights[addr]
                if not f or f.actor ~= a then
                    local at = nil
                    pcall(function() at = a:K2_GetActorLocation() end)
                    local name = idOf(a, addr)
                    f = { actor = a, name = name, doors = at and fe.doorsOf(at) or {}, outSince = {}, startedAt = now }
                    fights[addr] = f
                    -- (Its bar back within FLICKER_S: the same fight, a phase's. Later, the end still waits for its heal.)
                    local e = ended[addr]
                    if e and now - e.at < fe.FLICKER_S then
                        ended[addr] = nil
                    end
                    if #f.doors == 0 and not noDoorsSaid[name] then
                        noDoorsSaid[name] = true
                        log("Arena edge: no fog wall near " .. name .. " to go by (its edge isn't watched).")
                    end
                end
                f.hp, f.most = game.getHealth(a)
                pcall(watchEdge, f, now)
            end
        end
        for addr, f in pairs(fights) do
            if not live[addr] then
                fights[addr] = nil
                noteEnd(addr, f, now)
            end
        end
        lookEnded(now)
    end

    coop.extraTicks.fightedge = function()
        if not active() then
            return
        end
        local now = os.clock()
        if now < lookAt then
            return
        end
        lookAt = now + fe.LOOK_S
        local ok, err = pcall(look, now)
        if not ok and not fe.failSaid then
            fe.failSaid = true
            log("Fight edge: a look failed (" .. tostring(err) .. ").")
        end
    end

    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        fights, ended, tipAt = {}, {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return fe
end
