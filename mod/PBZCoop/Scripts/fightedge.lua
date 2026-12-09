-- A boss fight the game resets, said as one; and the arena's edge while its walls are down. Issue 24, 443.
-- From pull request 25, by XxaymanXx (their fightedge.lua), taken in for 1.7.9 with what's marked (ours) below.
--
-- The game ends a boss fight when it "goes off combat" (its boss loses the players it fought, one who left the area): the
-- arena's fog walls are opened by its group's script (MobGroupScript_LinkFogDoor: FogDoorsToDeactivateOnOffCombat, beside
-- ...OnClear and ...PlayerDead; bRequirePlayerInside), the boss goes back whole and the fight can begin again. Some arenas
-- take their walls down in a phase (issue 24, the Scavenger's third phase in Xigu, sp:Scavenger_Seq101: a player past
-- where the arena ended, the bar gone for 4 s and back at 100%, the wall opened and shut). Nobody died, nobody rested, and
-- on both screens it read as the mod refilling the boss.
--
-- 1. Reset: a fight that was on here (pbz game.bossActors: this game's own or the one shown for the partner's) is over with
--    its boss alive and below LOW of its health, and within HEAL_WAIT_S that boss stands at WHOLE of it again, while nobody
--    was down, rested or watching a scene in EXCUSE_S: logged and told on screen as a reset.
--    (ours) It is said by the game that runs that boss, which sees whether it went off combat (pbz game.aiState): one
--    that fought on throughout, its bar gone a moment and its health filled, is in a phase of its own, and nothing is
--    said. The other players are told by that game (FRS). Where the game doesn't say what its boss does, the bar is all
--    there is: back within FLICKER_S is the same fight.
-- 2. Edge: at a fight's start, its arena's fog walls (BP_FogDoor_C within DOOR_CM of the boss) are noted: a closed ring by
--    its points, an open line (a gate) by which side of it the boss stood. While every one of them is down in this world
--    and the fight goes on, this player past that line (out of the ring, or on the far side of a gate) for OUT_S is told
--    so. Arenas with no wall near: nothing to go by (said once in the log). The line is the wall's, not the game's own
--    leash (that isn't in its files): a warning, nothing more.
--    (ours) Only in a fight whose walls were seen up in this world: a gate that merely stands near a fight in the open
--    says nothing. Only by the game that runs the boss, of its own player: that game ends the fight for its own
--    player's leaving, and a partner's figure in it is no player of its (so in issue 24 the host is told). It tells the
--    others (FOUT), who are told of their partner while that fight is shown to them: their own walls say nothing of
--    it (a guest's are this mod's, shut for the host's fight). Only within GATE_CM of the wall, a ring's too. And
--    TIPS_MOST times a fight at most, TIP_S apart. A wall's side is the one first noted for that boss: a fight begun
--    again after a reset can find its boss past the edge (447).
-- (ours) No boss is kept from one look to the next (its name is, and the actor asked for again), and a wall kept is
-- asked first whether it is that wall still.
-- fightedge.on = false turns both off.
--
-- FRS <boss>      (from the game that runs it to the others: that fight was reset. An older version ignores it.)
-- FOUT <boss>     (from the game that runs it to the others: its own player is past that arena's edge. The same.)

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    -- (TIP_S: status.lua shows the same line once a minute at most. SAID_S: a fight reset is on again in a few seconds,
    -- and its boss whole for a while: one saying of it.)
    local fe = { on = true, LOOK_S = 1.0, DOOR_CM = 6000, EXCUSE_S = 25.0, HEAL_WAIT_S = 8.0, FLICKER_S = 2.5,
        LOW = 0.90, WHOLE = 0.95, GATE_CM = 4000, FLOOR_CM = 2000, OUT_S = 1.5, TIP_S = 60.0, TIPS_MOST = 3,
        SAID_S = 30.0, resets = 0, warned = 0 }
    -- (On screen: lang.lua and art/arabic.tsv have these three, word for word.)
    fe.RESET_LINE = "the boss fight reset with nobody down: the boss is whole again. Someone likely left the arena: stay inside it, even when its walls are down."
    fe.OUT_LINE = "you're past the arena's edge and its walls are down: get back in, or the game may end the fight and make the boss whole again."
    fe.PARTNER_OUT_LINE = "your partner is past the arena's edge: the game may end the fight and make the boss whole again."
    local SPLINE_MESH = "/Script/Engine.SplineMeshComponent"
    local fights = {}           -- boss name -> { name, hp, most, doors, wallsUp, outSince, tips, startedAt }
    local ended = {}            -- boss name -> { name, at, hp, most, why, idle, fought, whole }
    local saidAt = {}           -- boss name -> when its reset was last said here
    local lastRest = -1e9
    local lookAt = 0
    local tipAt = -1e9          -- when this player was last told they're past an edge
    local noDoorsSaid = {}
    local sides = {}            -- boss and wall, by their names -> the arena's side of that wall, as first noted (447)

    local function active()
        return fe.on and net.enabled and coop.linked() and not net.pvp and not net.arena
    end

    local function notify(key, text)
        if api.status and api.status.notify then
            pcall(api.status.notify, key, text)
        end
    end

    local function nameOf(actor, addr)
        local ok, id = pcall(function() return game.enemyId(actor, addr) end)
        if ok and id then
            return id
        end
        local okN, n = pcall(function() return actor:GetFName():ToString() end)
        return okN and n or "?"
    end

    -- The boss of that name in this world now, alive: asked for at each look, never kept.
    local function bossNow(name)
        local actor = coop.enemyActor and coop.enemyActor(name)
        if valid(actor) and not (game.isDead and game.isDead(actor)) then
            return actor
        end
        return nil
    end

    local function flat(a, b)
        return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2)
    end

    -- (A rest anywhere, this player's or a partner's: bell, death, trip, sit, partnersit, gone.)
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
    -- Whether this game runs that boss: its own AI, not a copy steered from another PC. (A party's bosses are the host's,
    -- but for one asleep there with a guest by it, coop.lua's handover: each guest by it then runs a copy of its own
    -- for its own player, on the host's health all the same, so what such a copy's game does to it fills no boss, and
    -- none of them is the one to say.)
    function fe.runsHere(name)
        if net.party then
            local ho = coop.handover
            return coop.isHost() and not (ho and ho.asleep and ho.asleep[name] == true)
        end
        if coop.isHost() then
            return not (net.guestRuns and net.guestRuns[name])
        end
        return net.mine ~= nil and net.mine[name] == true
    end

    -- What the game says its boss does: "fights", "off" (off combat: idle, or searching for the players it lost), or nil
    -- when it doesn't say. (The names seen on the bench: AI.State.Combat, AI.State.Idle, AI.State.Search.)
    local function doing(actor)
        local s = game.aiState and game.aiState(actor)
        if s == nil or s == "None" then
            return nil
        end
        return s == "AI.State.Combat" and "fights" or "off"
    end

    local function noteEnd(name, f, now)
        local actor = bossNow(name)
        if not actor then
            return
        end
        if not (f.hp and f.most and f.most > 0 and f.hp < f.most * fe.LOW) then
            return
        end
        local d = doing(actor)
        ended[name] = { name = name, at = now, hp = f.hp, most = f.most, why = fe.excuse(now), idle = d == "off",
            fought = d == "fights" }
    end

    -- A reset, said once: here, and by this game to the others when it's the one that runs the boss.
    local function sayReset(name, now, line, tell)
        if saidAt[name] and now - saidAt[name] < fe.SAID_S then
            return
        end
        saidAt[name] = now
        fe.resets = fe.resets + 1
        log(line)
        notify("fightreset" .. fe.resets, fe.RESET_LINE)        -- (each reset its own saying, a minute apart or not)
        if tell then
            coop.sendEvent("FRS", name)
        end
    end

    local function lookEnded(now)
        for name, e in pairs(ended) do
            local actor = bossNow(name)
            if not actor then
                ended[name] = nil
            elseif now - e.at > fe.HEAL_WAIT_S then
                ended[name] = nil
                if e.whole then
                    log(string.format("The fight with %s: its bar was gone a moment and its health filled (%.0f -> %.0f) while"
                        .. " it fought on. A phase of its own, not a reset: nothing said.", name, e.hp, e.whole))
                end
            else
                e.why = e.why or fe.excuse(now)
                local d = doing(actor)
                e.idle, e.fought = e.idle or d == "off", e.fought or d == "fights"
                local hp, most = game.getHealth(actor)
                if hp and most and most > 0 and hp >= most * fe.WHOLE then
                    if e.why then
                        ended[name] = nil
                        log(string.format("The fight with %s ended and its boss is whole again (%.0f -> %.0f), after %s.",
                            name, e.hp, hp, e.why))
                    elseif not fe.runsHere(name) then
                        ended[name] = nil
                        log(string.format("The fight with %s ended and its boss is whole again (%.0f -> %.0f): this game"
                            .. " doesn't run it. The one that does says whether that was a reset.", name, e.hp, hp))
                    elseif e.idle or (not e.fought and now - e.at >= fe.FLICKER_S) then
                        ended[name] = nil
                        sayReset(name, now, string.format("The fight with %s reset with nobody down or resting: the game"
                            .. " ended it and the boss is whole again (%.0f -> %.0f of %.0f). The game ends a fight when its"
                            .. " boss loses the players (one who left its arena; some phases take the walls down).",
                            name, e.hp, hp, most), true)
                    else
                        e.whole = hp        -- (it fights on: a phase's, unless it's seen off combat before HEAL_WAIT_S is up)
                    end
                end
            end
        end
    end

    coop.handlers.FRS = function(rest)
        local name = tostring(rest or ""):match("^(%S+)")
        if not name or not active() then
            return
        end
        ended[name] = nil
        sayReset(name, os.clock(), "The fight with " .. name .. " reset with nobody down or resting, says the game that runs"
            .. " its boss: the boss is whole again. The game ends a fight when its boss loses the players (one who left its"
            .. " arena; some phases take the walls down).", false)
    end

    -- (2) ---------------------------------------------------------------------------------------------------------------
    -- (As pbz's own look at a wall: its spline meshes block only while it's up, collision 3 closed and 0 open.)
    local function doorClosed(door)
        local closed = false
        pcall(function()
            local meshes = door:K2_GetComponentsByClass(StaticFindObject(SPLINE_MESH))
            for i = 1, #meshes do
                if meshes[i]:get():GetCollisionEnabled() ~= 0 then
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
                -- (Its points are for a ring, and for the wall's height. A spline that won't give them is gone by as a
                -- gate, by the two calls pbz's own walls are found by.)
                local pts = {}
                pcall(function()
                    local got = {}
                    for i = 0, s:GetNumberOfSplinePoints() - 1 do
                        local p = s:GetLocationAtSplinePoint(i, 1)
                        got[#got + 1] = { X = p.X, Y = p.Y, Z = p.Z }
                    end
                    pts = got
                end)
                -- (A ring the spline doesn't call closed is gone by as a line: its right-hand side is the same side all
                -- the way round.)
                local loop = false
                pcall(function() loop = s:IsClosedLoop() == true end)
                local d = { door = door, name = door:GetFName():ToString(), pts = pts, loop = loop and #pts >= 3 }
                -- (The side the boss stood on, by the wall's own line where it's nearest: all there is to go by for a
                -- gate, and asked of a ring as well, fe.outside.)
                d.arenaSide = ((center.X - at.X) * right.X + (center.Y - at.Y) * right.Y) >= 0
                local z = 0
                for _, p in ipairs(pts) do
                    z = z + p.Z
                end
                d.z = #pts > 0 and z / #pts or at.Z
                out[#out + 1] = d
            end)
        end
        if game.searched then
            game.searched()         -- (a search of every object, at a fight's start: this frame is taken. 445, 446)
        end
        return out
    end

    -- That wall still: the same actor under the name it had when it was noted.
    local function still(d)
        local ok, same = pcall(function() return valid(d.door) and d.door:GetFName():ToString() == d.name end)
        return ok and same == true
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

    -- Past this fight's wall line: the wall it's past, or nil. (After fe.walls said every wall is that wall still.)
    -- Within GATE_CM of that wall only: someone far off (at a bell, in another fight) is past nothing.
    function fe.outside(f, spot)
        for _, d in ipairs(f.doors) do
            if math.abs(spot.Z - d.z) <= fe.FLOOR_CM then
                local at, right = nearOn(d.door, spot)
                if at and flat(at, spot) <= fe.GATE_CM then
                    -- (Past the wall's own line, by its right-hand side where it's nearest: a ring's is the same side
                    -- all the way round. A ring must be past its points' line as well. 446, the read-through of 1.7.9:
                    -- the points are a rough ring inside a round wall's curve, so by them alone a player inside the
                    -- wall, between two points, read as out and was told to get back in.)
                    local side = ((spot.X - at.X) * right.X + (spot.Y - at.Y) * right.Y) >= 0
                    if side ~= d.arenaSide and not (d.loop and inRing(d.pts, spot.X, spot.Y)) then
                        return d
                    end
                end
            end
        end
        return nil
    end

    -- This fight's walls in this world: 1 up (one of them blocks), 0 down (none does: the line is all there is), nil when
    -- there's nothing to go by (no wall near, or one gone from this world).
    function fe.walls(f)
        if #f.doors == 0 then
            return nil
        end
        for _, d in ipairs(f.doors) do
            if not still(d) then
                return nil
            end
        end
        for _, d in ipairs(f.doors) do
            if doorClosed(d.door) then
                return 1
            end
        end
        return 0
    end

    local function watchEdge(f, now)
        -- The game that runs the boss ends its fight for its own player's leaving (a partner's figure there is no player
        -- of its): that game alone looks, at its own player, and tells the others what it told them (FOUT).
        if not fe.runsHere(f.name) then
            f.outSince = nil
            return
        end
        local walls = fe.walls(f)
        if walls == nil then
            return
        end
        if walls == 1 then
            f.wallsUp = true
        end
        -- (Only while this world's walls are down, having been up: shut, nobody is past them.)
        local me = nil
        if walls == 0 and f.wallsUp then
            pcall(function()
                local _, pawn = api.getPlayer1()
                if valid(pawn) and not game.isDead(pawn) then
                    me = pawn:K2_GetActorLocation()
                end
            end)
        end
        if not (me and fe.outside(f, me)) then
            f.outSince = nil
            return
        end
        f.outSince = f.outSince or now
        if now - f.outSince >= fe.OUT_S and now - tipAt >= fe.TIP_S and f.tips < fe.TIPS_MOST then
            tipAt = now
            f.tips = f.tips + 1
            fe.warned = fe.warned + 1
            notify("arenaedge", fe.OUT_LINE)
            coop.sendEvent("FOUT", f.name)
        end
    end

    -- The player whose game runs that boss is past its arena's edge, says that game. Said here while that fight is shown
    -- here (this player is in it, or by it).
    coop.handlers.FOUT = function(rest)
        local name = tostring(rest or ""):match("^(%S+)")
        if not name or not active() or not fights[name] then
            return
        end
        fe.warned = fe.warned + 1
        notify("arenaedgepartner", fe.PARTNER_OUT_LINE)
    end

    local function look(now)
        local live = {}
        for _, a in ipairs(game.bossActors and game.bossActors() or {}) do
            local addr = a:GetAddress()
            local name = nameOf(a, addr)
            live[name] = true
            local f = fights[name]
            if not f then
                local at = nil
                pcall(function() at = a:K2_GetActorLocation() end)
                f = { name = name, doors = at and fe.doorsOf(at) or {}, tips = 0, startedAt = now }
                fights[name] = f
                -- (A fight begun again keeps each wall's side as first noted. After the game's own reset the boss can
                -- stand past its arena's edge as its bar comes back, and the side it stands on then isn't the arena's:
                -- a ring never warned in the fight after a reset, the one the warning is for, and a gate warned those
                -- inside. 447, the second read of 1.7.9. Words and a yes or no are kept, no wall: for this run of the
                -- game.)
                for _, d in ipairs(f.doors) do
                    local key = name .. " " .. d.name
                    if sides[key] == nil then
                        sides[key] = d.arenaSide
                    else
                        d.arenaSide = sides[key]
                    end
                end
                -- (Its bar back within FLICKER_S: the same fight, a phase's, unless the game said its boss went off combat.
                -- Later, the end still waits for its heal.)
                local e = ended[name]
                if e and not e.idle and now - e.at < fe.FLICKER_S then
                    ended[name] = nil
                end
                if #f.doors == 0 and not noDoorsSaid[name] then
                    noDoorsSaid[name] = true
                    log("Arena edge: no fog wall near " .. name .. " to go by (its edge isn't watched).")
                end
            end
            f.hp, f.most = game.getHealth(a)
            pcall(watchEdge, f, now)
        end
        for name, f in pairs(fights) do
            if not live[name] then
                fights[name] = nil
                noteEnd(name, f, now)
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
        fights, ended, tipAt, saidAt = {}, {}, -1e9, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return fe
end
