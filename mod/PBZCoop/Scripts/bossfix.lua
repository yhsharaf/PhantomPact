-- (1.9.5) Boss fights with two players, from the logs of 11-26 (host and guest, 01:11 to 01:44).
--
-- 1. A guard bar stuck at empty. Both screens showed the boss's posture at 0 or 1 for minutes (the YouLong brother from
--    01:14:33 to his death at 01:17:30, BiYuan twice, ChangHong once) with no break: real blows took it the last bit to
--    empty and the game held it there, its break never came, and only a bar a partner's number emptied was ever filled
--    (game.refillEmptied, 6 s on). Here, on the PC that runs the boss: a bar at its empty mark for STUCK_S with no break
--    and no execution gets the game's own break effect (GE_Break) once; no break from that in BREAK_WAIT_S, and the bar
--    is filled to its most, as the game's break would leave it. GE_Break that never breaks anything is let go after
--    GE_MISSES tries in a session (the fill alone from then on).
-- 2. Who a boss goes for. The host took about twice the damage of the guest (6 deaths to 2), and nothing said who the
--    boss was after. Host: each boss in a fight with both players near it is looked at every second, and every
--    AGGRO_LOG_S its share of the time on each is logged, with the turns asked for and refused (pbz.lua's aim.turn).
-- 3. A respawn that didn't wait. The host down in the ChangHong fight was back after 5 s twice, its world refreshed,
--    and the boss the guest still fought came back whole (131090 and 73079 of 148750, both lost). The share of health
--    each boss had is kept while a fight is on; when the respawn comes with the partner still in that fight (coop.lua's
--    holdForFight calls game.respawnUnheld; a guest hears the host's death, R), the new body of that boss is held at it
--    for CARRY_S, on the PC that runs it (a guest's copies follow the host's line).
-- 4. Moves that won't start. A move whose ability is refused on a copy or on a partner's figure played as its animation
--    alone, no blow from it: the drunk sword's Drunk/Tipsy combos, the Snaps and weapon swaps on the host's figure of the
--    guest, a boss's GA_YouLong_CACombo_01, GA_BiYuan_GP_Fast. Most need a state the body there hasn't got (the drunk
--    state, a combo's window): its ability's ActivationRequiredTags. game.forceAbility gives the body those tags for the
--    moment of the start and takes them off again (pbz.lua's playAbility and the figure's moves call it last).
-- 5. The game's boss bar dropping and coming back in the middle of a fight (pbz.lua counts it in game.barFlickers):
--    logged with the aggro line, with who the boss was after at the time.
--
-- (1.9.6) From the logs of 11-26 evening (LionDancer, both phases):
-- 1b. GE_Break broke nothing, and the fill that followed read on screen as the bar "refilling at once, no knock-out" (5
--    fills). The break is the game's when a blow takes the bar the last bit to empty; one taken there while the boss
--    endured (GE_TemporaryEndure*, in its attacks) stood at empty with no break, and no later blow "took it the last
--    bit". So a bar stuck at empty is lifted to one blow short of a break (game.partnerPostureFloor), once the boss isn't
--    enduring: the next real blow, either player's, breaks it the game's way. Filled only after LIFT_GIVE_UP_S of that.
-- 6. A boss's summons (GE_SummonLabel: LionDancer P2's DaTouWaWa) outlived the respawn that ended their fight and stood
--    round the bell, on both PCs. Gone from this world when this player respawns or this world refreshes.
-- 7. Host: a boss the guest's game ran (handed over as the host went down) is taken back the moment the guest is down
--    too: the guest's game took it along to the guest's bell, and the host's copy followed it there.
-- 8. The host's respawn that didn't wait (coop.lua's holdForFight): the guest's world isn't refreshed under the guest's
--    fight; the host's R for it is held (net.heldDeathR) and told when the partner's fight is over.
-- 9. Guest: the health share is kept only by one who's up and fought the whole while (a guest just back from its own
--    death took the host's death for an early respawn: its copy jumped 2061 times).
-- 10. Props of a boss fight shown by the host's game alone (LionDancer P2's poles, BP_LionDancing_Pole_*): told as they
--    show, hide and move (PROP), and set so on the guest's.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local fix = {
        on = true,
        LOOK_S = 0.25,
        STUCK_S = 1.0,          -- at its empty mark this long, no break, not enduring: lifted to one blow short
        LIFT_GIVE_UP_S = 20,    -- stuck (lifted and emptied again, no break) this long: filled
        PROP_LOOK_S = 0.25,
        PROP_NEAR_CM = 8000,
        PROP_WORDS = { "Pole" },        -- class names of a fight's props told to the guest (PROP)
        AGGRO_LOOK_S = 1.0,
        AGGRO_LOG_S = 30,
        AGGRO_NEAR_CM = 4000,
        CARRY_S = 30,
        CARRY_KEEP_S = 20,      -- a share read this recently before the respawn is the one kept
        breaks = 0, fills = 0, lifts = 0, forced = 0, carried = 0, cleared = 0,
    }

    local stuck = {}            -- boss address -> { name, since, last, liftAt, firstAt }
    local aggro = {}            -- boss name -> { host, guest, none, turnsGuest, turnsHost, refusedGuest, refusedHost, flick }
    local shares = {}           -- boss name -> { frac, at }
    local carry = {}            -- boss name -> { frac, untilAt, said }
    local nextLook, nextAggro, nextAggroLog = 0, 0, 0
    local said = {}

    local function once(key, text)
        if not said[key] then
            said[key] = true
            log(text)
        end
    end

    local function isBoss(actor, addr)
        return (game.isBoss and game.isBoss(actor, addr)) or (game.bossTwin and game.bossTwin(actor, addr)) or false
    end

    -- This PC runs it: the host's own (not one the guest's game runs, nor its held copy), a guest's own by handover.
    local function runsHere(name, addr)
        if coop.isHost() then
            return not net.guestRuns[name] and not (net.heldAlive and net.heldAlive[addr])
        end
        return net.mine ~= nil and net.mine[name] == true
    end

    ------------------------------------------------------------------ 1. the stuck guard bar

    -- (1.9.7) The guard bar is the game's own again: nothing here lifts it, fills it or runs a break on it (1.9.5's fill and
    -- 1.9.6's lift read on screen as a bar that refilled at once, or a boss left at a sliver for good, "weak the whole
    -- time"). What kept the game's own break from coming: co-op's boss poise (CoopBossPoise, scaling.lua), every blow's
    -- poise taken at 1/3. With the bar empty the game breaks a boss on a blow whose poise gets through; at a third, the
    -- blows that came never did, and the bar stood empty with no break (the YouLong brother for three minutes, 11-26).
    -- So while a boss's bar is empty (or at the floor a partner's number stops at, one blow short) its poise is the game's
    -- own, and co-op's comes back as the bar is up again: after the break the game gives it, and its refill, as ever.
    local function setPoiseTaken(actor, v)
        return pcall(function()
            local a = actor.AttributeSetBase.TakenReductionMultiplier_Poise
            a.BaseValue = v
            a.CurrentValue = v
        end)
    end

    local function watchBar(name, actor, addr, now)
        local f = api.scaling and api.scaling.bossPoise or 1
        if not (f and f > 1.001) then
            return
        end
        local p = game.getPosture(actor)
        local most = game.postureMax and game.postureMax(actor)
        if not (p and most and most > 0) then
            return
        end
        local s = stuck[addr]
        if s and s.name ~= name then
            s, stuck[addr] = nil, nil
        end
        local st = game.hitStateOf and game.hitStateOf(actor) or ""
        local floor = game.partnerPostureFloor and game.partnerPostureFloor(actor) or (game.emptyBar(actor) * 2 + 1)
        if not s and p <= floor + 1 then
            if setPoiseTaken(actor, 1) then
                stuck[addr] = { name = name, at = now }
                fix.lifts = fix.lifts + 1
                once("open " .. name, name .. ": guard bar empty: its poise is the game's own till it breaks (told once a boss).")
            end
        elseif s and (st:find("Break", 1, true) or p > most * 0.3 or now - s.at > 60) then
            if st:find("Break", 1, true) then
                fix.breaks = fix.breaks + 1
                once("broke " .. name, name .. ": guard bar broke, the game's own break (told once a boss).")
            end
            setPoiseTaken(actor, 1 / f)
            stuck[addr] = nil
        end
    end

    ------------------------------------------------------------------ 2. who a boss goes for (host)

    local function ghostOf()
        local p = coop.partners()[1]
        return p and valid(p.ghost) and not p.ghostHidden and p.ghost or nil
    end

    local function aggroOf(name)
        local a = aggro[name]
        if not a then
            a = { host = 0, guest = 0, none = 0, turnsGuest = 0, turnsHost = 0, refusedGuest = 0, refusedHost = 0, flick = 0 }
            aggro[name] = a
        end
        return a
    end

    local function lookAggro(name, actor, now)
        local ghost = ghostOf()
        local _, pawn = api.getPlayer1()
        if not (ghost and valid(pawn) and game.enemyAfter) then
            return
        end
        local ok, near = pcall(function()
            local at = actor:K2_GetActorLocation()
            return api.distance(at, pawn:K2_GetActorLocation()) <= fix.AGGRO_NEAR_CM
                and api.distance(at, ghost:K2_GetActorLocation()) <= fix.AGGRO_NEAR_CM
        end)
        if not (ok and near) then
            return
        end
        local who = game.enemyAfter(actor, ghost)
        local a = aggroOf(name)
        if who == "host" then
            a.host = a.host + fix.AGGRO_LOOK_S
        elseif who == "guest" then
            a.guest = a.guest + fix.AGGRO_LOOK_S
        else
            a.none = a.none + fix.AGGRO_LOOK_S
        end
        a.lastWho = who
    end

    local function logAggro()
        for name, a in pairs(aggro) do
            local total = a.host + a.guest + a.none
            if total >= 10 then
                log(string.format("Aggro: %s went for the host %d%%, the guest %d%%, nobody %d%% of %d s; turns to the guest "
                    .. "%d (refused %d), to the host %d (refused %d); its bar dropped and came back %d times.", name,
                    math.floor(100 * a.host / total + 0.5), math.floor(100 * a.guest / total + 0.5),
                    math.floor(100 * a.none / total + 0.5), math.floor(total + 0.5), a.turnsGuest, a.refusedGuest,
                    a.turnsHost, a.refusedHost, a.flick))
            end
        end
        aggro = {}
    end

    -- (pbz.lua's aim: its turn and its refusal, counted by the slot asked for. 1 the host, 2 the guest.)
    local function wrapAim()
        local aim = game.aim
        if not aim or aim.wrapped then
            return
        end
        aim.wrapped = true
        local turn0, refused0 = aim.turn, aim.refused
        aim.turn = function(actor, f, best, ...)
            local before = f and f.since
            local r = turn0(actor, f, best, ...)
            pcall(function()
                local name = nil
                for n, e in pairs(coop.enemies()) do
                    if valid(e) and e:GetAddress() == actor:GetAddress() then
                        name = n
                        break
                    end
                end
                if name and f and f.since ~= before and f.slot == best.slot then
                    local a = aggroOf(name)
                    if best.slot == 1 then a.turnsHost = a.turnsHost + 1 else a.turnsGuest = a.turnsGuest + 1 end
                end
            end)
            return r
        end
        aim.refused = function(f, actor, best, now, ...)
            pcall(function()
                for n, e in pairs(coop.enemies()) do
                    if valid(e) and e:GetAddress() == actor:GetAddress() then
                        local a = aggroOf(n)
                        if best.slot == 1 then a.refusedHost = a.refusedHost + 1 else a.refusedGuest = a.refusedGuest + 1 end
                        break
                    end
                end
            end)
            return refused0(f, actor, best, now, ...)
        end
    end

    -- (pbz.lua: the game took a boss's bar down and put it up again within a moment.)
    function game.noteBarFlicker(name)
        if name then
            aggroOf(name).flick = aggroOf(name).flick + 1
        end
    end

    ------------------------------------------------------------------ 3. a respawn that didn't wait

    local function noteShares(name, actor, now)
        local hp, max = game.getHealth(actor)
        if hp and max and max > 0 and hp > 0 then
            shares[name] = { frac = hp / max, at = now }
        end
    end

    local function startCarry(why)
        local now = os.clock()
        local names = {}
        for name, s in pairs(shares) do
            if now - s.at <= fix.CARRY_KEEP_S and s.frac < 0.98 then
                carry[name] = { frac = s.frac, untilAt = now + fix.CARRY_S }
                names[#names + 1] = string.format("%s at %d%%", name, math.floor(s.frac * 100 + 0.5))
            end
        end
        if #names > 0 then
            log(why .. ": the boss keeps the health it had (" .. table.concat(names, ", ") .. ").")
        end
    end

    ------------------------------------------------------------------ 6. a fight's summons, after it

    -- Summons of this world's own (not a copy made here for the host's: net.dynSpawned), gone from it.
    local function clearSummons(why)
        local copies = {}
        for _, rec in pairs(net.dynSpawned or {}) do
            if rec.addr then
                copies[rec.addr] = true
            end
        end
        local n = 0
        for _, a in pairs((game.listEnemies and game.listEnemies()) or coop.enemies()) do
            if valid(a) and not game.isDead(a) and not copies[a:GetAddress()] and not isBoss(a, a:GetAddress())
                and game.hasEffect and game.hasEffect(a, "GE_SummonLabel") then
                if pcall(function() a:K2_DestroyActor() end) then
                    n = n + 1
                end
            end
        end
        if n > 0 then
            fix.cleared = fix.cleared + n
            log(string.format("%s: %d of a boss's summons gone from this world, their fight over here.", why, n))
        end
    end
    local function clearSummonsSoon(why)
        if game.after then
            game.after(1.5, function() clearSummons(why) end)
            game.after(4.0, function() clearSummons(why) end)
        else
            clearSummons(why)
        end
    end
    fix.clearSummons = clearSummons

    -- Host: coop.lua's holdForFight, back up with the hold still wanted (the game's own respawn didn't wait).
    function game.respawnUnheld()
        if fix.on and coop.isHost() and net.partnerFighting then
            startCarry("Your respawn came while your partner still fought")
            net.holdDeathRAt = os.clock()       -- (coop.lua's refresh: its R held, the partner's world left as it is)
        end
    end

    -- Host: the R held for a partner's fight (coop.lua sets net.heldDeathR), told once that fight is over.
    local function tellHeldR(now)
        if not net.heldDeathR then
            return
        end
        if net.partnerFighting then
            net.heldDeathRQuietAt = nil
            return
        end
        net.heldDeathRQuietAt = net.heldDeathRQuietAt or now
        if now - net.heldDeathRQuietAt >= 3 then
            net.heldDeathR, net.heldDeathRQuietAt = nil, nil
            coop.sendEvent("R", "death")
            log("Your partner's fight is over: the respawn you had during it told now (their enemies come back too).")
        end
    end

    ------------------------------------------------------------------ 7. a boss the guest's game ran, the guest down

    local takenBack = {}
    local function takeBack(now)
        if not (coop.isHost() and next(net.guestRuns) and net.upHere and coop.handlers.RUNNO) then
            return
        end
        local p = coop.partners()[1]
        if not p or net.upHere(p) then
            return
        end
        for name in pairs(net.guestRuns) do
            local a = coop.enemies()[name]
            if valid(a) and isBoss(a, a:GetAddress()) and now - (takenBack[name] or -1e9) > 5 then
                takenBack[name] = now
                coop.handlers.RUNNO(name)
                log(name .. ": the other player is down: this game runs it again, where it is (not by their bell).")
            end
        end
    end

    ------------------------------------------------------------------ 10. a fight's props (PROPB)

    -- (1.9.9) LionDancer P2's poles rise and sink as his fight goes; on the guest's screen they came up late and in steps
    -- (1.9.7-1.9.8 sent each pole once it had moved 1.5 m, checked once a second). Now: the host looks four times a second
    -- at the poles it knows (the list made anew every 3 s, not each look), and sends every pole that moved 30 cm or showed
    -- or hid, many to one event (PROPB); the guest keeps each pole's goal and slides it there frame by frame.
    local PROP_CLASSES = { "BP_LionDancing_Pole_Base_C", "BP_LionDancing_Pole_Base_Child_01_C", "BP_LionDancing_Pole_Exit_C",
        "BP_LionDancing_Pole_Fire_C" }
    local PROP_CLASS_OK = {}
    for _, c in ipairs(PROP_CLASSES) do
        PROP_CLASS_OK[c] = true
    end
    local propTold, propSet, nextProp = {}, {}, 0
    local propMatch, propLists = {}, {}
    local hostProps = { at = -1e9, list = {} }     -- host: { actor, cls } of the poles near, made anew every 3 s
    local propGoal = {}                            -- guest: fname -> { actor, x, y, z }
    local function hiddenOf(a)
        local ok, h = pcall(function() return a.bHidden == true end)
        return ok and h or false
    end
    local function propsHost(now)
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local here = pawn:K2_GetActorLocation()
        if now - hostProps.at >= 3 then
            hostProps.at, hostProps.list = now, {}
            for _, cls in ipairs(PROP_CLASSES) do
                for _, a in ipairs(FindAllOf(cls) or {}) do
                    pcall(function()
                        if api.distance(a:K2_GetActorLocation(), here) <= fix.PROP_NEAR_CM then
                            hostProps.list[#hostProps.list + 1] = { actor = a, cls = cls, fname = a:GetFName():ToString() }
                        end
                    end)
                end
            end
        end
        local batch = {}
        for _, e in ipairs(hostProps.list) do
            pcall(function()
                if not valid(e.actor) then
                    return
                end
                local l = e.actor:K2_GetActorLocation()
                local h = hiddenOf(e.actor)
                local t = propTold[e.fname]
                if not t or t.h ~= h or now - t.at >= 10
                    or math.abs(t.x - l.X) + math.abs(t.y - l.Y) + math.abs(t.z - l.Z) > 30 then
                    propTold[e.fname] = { h = h, at = now, x = l.X, y = l.Y, z = l.Z }
                    batch[#batch + 1] = string.format("%s %s %d %.0f %.0f %.0f", e.fname, e.cls, h and 1 or 0, l.X, l.Y, l.Z)
                end
            end)
        end
        for i = 1, #batch, 12 do
            coop.sendEvent("PROPB", table.concat(batch, ";", i, math.min(#batch, i + 11)))
        end
    end

    local function propActor(fname, cls, x, y, z)
        local best = propMatch[fname]
        if valid(best) then
            return best
        end
        best = nil
        local now = os.clock()
        local list = propLists[cls]
        if not list or now - list.at > 5 then
            list = { at = now, actors = FindAllOf(cls) or {} }
            propLists[cls] = list
        end
        local bestD = 2000
        for _, a in ipairs(list.actors) do
            pcall(function()
                if bestD >= 0 and a:GetFName():ToString() == fname then
                    best, bestD = a, -1
                elseif bestD >= 0 then
                    local d = api.distance(a:K2_GetActorLocation(), { X = x, Y = y, Z = z })
                    if d < bestD then
                        best, bestD = a, d
                    end
                end
            end)
        end
        propMatch[fname] = best
        return best
    end

    local function applyProp(fname, cls, h, x, y, z)
        if not (PROP_CLASS_OK[cls] and x and y and z and x == x and y == y and z == z) then
            return
        end
        local best = propActor(fname, cls, x, y, z)
        if not valid(best) then
            once("noprop " .. cls, "Props: the host's " .. cls .. " has no match here (told once).")
            return
        end
        local hide = h == "1"
        local changed = false
        pcall(function()
            if hiddenOf(best) ~= hide then
                best:SetActorHiddenInGame(hide)
                best:SetActorEnableCollision(not hide)
                changed = true
            end
        end)
        local g = propGoal[fname]
        if not g or g.actor ~= best then
            g = { actor = best }
            propGoal[fname] = g
        end
        -- (1.9.22: told again with the same spot (every 10 s), it isn't set sliding again; how long it's been sliding is
        -- kept, bossfixProps below.)
        local same = g.x ~= nil and math.abs(g.x - x) + math.abs(g.y - y) + math.abs(g.z - z) < 3
        if not same or changed then
            if not g.moving then
                g.since = os.clock()
            end
            g.x, g.y, g.z, g.moving = x, y, z, true
        end
        if changed then
            propSet[fname] = (propSet[fname] or 0) + 1
            fix.propsSet = (fix.propsSet or 0) + 1
            if fix.propsSet <= 3 then
                log(string.format("Props: %s %s here as on the host.", fname, hide and "hidden" or "shown"))
            elseif os.clock() - (fix.propsSaidAt or -1e9) >= 30 then
                fix.propsSaidAt = os.clock()
                log(string.format("Props: %d changes made here as on the host so far.", fix.propsSet))
            end
        end
    end
    coop.handlers.PROPB = function(rest)
        if not fix.on or coop.isHost() or type(rest) ~= "string" or #rest > 4000 then
            return
        end
        for entry in rest:gmatch("[^;]+") do
            local fname, cls, h, sx, sy, sz = entry:match("^(%S+) (BP_[%w_]+_C) ([01]) (%S+) (%S+) (%S+)$")
            if fname then
                applyProp(fname, cls, h, tonumber(sx), tonumber(sy), tonumber(sz))
            end
        end
    end
    coop.handlers.PROP = function(rest)      -- (one pole a word: 1.9.6 to 1.9.8)
        if not fix.on or coop.isHost() then
            return
        end
        local fname, cls, h, sx, sy, sz = (rest or ""):match("^(%S+) (BP_[%w_]+_C) ([01]) (%S+) (%S+) (%S+)$")
        if fname then
            applyProp(fname, cls, h, tonumber(sx), tonumber(sy), tonumber(sz))
        end
    end
    -- Guest, every frame: each pole on its way slides to where the host's is.
    local propFrameAt = nil
    coop.frameTicks.bossfixProps = function()
        if not next(propGoal) then
            propFrameAt = nil
            return
        end
        local clock = os.clock()
        local dt = math.min(0.05, math.max(0.001, clock - (propFrameAt or (clock - 0.016))))
        propFrameAt = clock
        local a = 1 - math.exp(-14.0 * dt)
        for fname, g in pairs(propGoal) do
            -- (1.9.10: only the moving ones looked at each frame: all forty asked every frame cost 40 ms a second.)
            -- (1.9.22: and none for more than 2 s. 11-28 02:08-02:10 by a bell in Pangzhen, no fight on: 37-43 ms a second
            -- in here, poles that never came within 3 cm of the host's spot (the game moving them here too) slid every
            -- frame for good. Past 2 s one is put there at once and left still till the host's moves again.)
            if not g.moving then
                -- (still)
            elseif not valid(g.actor) then
                propGoal[fname] = nil
            elseif clock - (g.since or clock) > 2.0 then
                g.moving = false
                pcall(function() g.actor:K2_SetActorLocation({ X = g.x, Y = g.y, Z = g.z }, false, {}, true) end)
                fix.propsStuck = (fix.propsStuck or 0) + 1
                once("propstuck", "Props: " .. fname .. " didn't settle where the host's is in 2 s: put there at once,"
                    .. " not slid (told once).")
            else
                pcall(function()
                    local l = g.actor:K2_GetActorLocation()
                    local dx, dy, dz = g.x - l.X, g.y - l.Y, g.z - l.Z
                    if math.abs(dx) + math.abs(dy) + math.abs(dz) < 3 then
                        g.moving = false
                    elseif math.abs(dx) + math.abs(dy) + math.abs(dz) > 3000 then
                        g.actor:K2_SetActorLocation({ X = g.x, Y = g.y, Z = g.z }, false, {}, true)
                        g.moving = false
                    else
                        g.actor:K2_SetActorLocation({ X = l.X + dx * a, Y = l.Y + dy * a, Z = l.Z + dz * a }, false, {}, true)
                    end
                end)
            end
        end
    end

    ------------------------------------------------------------------ 11. the masks of LionDancer's summons

    -- (1.9.9) The HouHouHou summons' masks (Weapon_Hun_Temp_HouHouHouHead), what blocks the boss's fire on his poles: the
    -- game hands one to the player of the world a summon dies in, and only so; with two worlds, 22:22-22:26 on 11-26
    -- nobody had one, the summons dying in the other's world or as a copy, and the fire went on for good. Here: a summon of
    -- that kind dying near this player (20 m), in this world or as its copy, gives them the mask, each PC its own; taken
    -- back once no boss fight has been on for 8 s.
    local MASKS = { { word = "DaTouWaWa_HouHouHou",
        path = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/Temp_HouHouHouHead/Weapon_Hun_Temp_HouHouHouHead.Weapon_Hun_Temp_HouHouHouHead" } }
    local maskWatch, maskGiven, maskOffAt = {}, false, nil
    local function maskOf(actor)
        local ok, cn = pcall(function() return actor:GetClass():GetFName():ToString() end)
        if not ok or type(cn) ~= "string" then
            return nil
        end
        for _, m in ipairs(MASKS) do
            if cn:find(m.word, 1, true) then
                return m
            end
        end
        return nil
    end
    local function watchMasks(now)
        if not (api.moves and api.moves.giveTemp) then
            return
        end
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local seen = {}
        for _, a in pairs((game.listEnemies and game.listEnemies()) or {}) do
            if valid(a) then
                local addr = a:GetAddress()
                local w = maskWatch[addr]
                if w == nil then
                    local m = maskOf(a)
                    w = m and { m = m } or false
                    maskWatch[addr] = w
                end
                if w then
                    seen[addr] = true
                    if game.isDead(a) then
                        w.dead = true
                    else
                        pcall(function() w.at = a:K2_GetActorLocation() end)
                    end
                end
            end
        end
        for addr, w in pairs(maskWatch) do
            if w and (w.dead or not seen[addr]) then
                maskWatch[addr] = nil
                local near = false
                if w.at then
                    pcall(function() near = api.distance(w.at, pawn:K2_GetActorLocation()) <= 2000 end)
                end
                if near and not game.isDead(pawn) and api.moves.giveTemp(w.m.path, "a LionDancer summon fell by you") then
                    maskGiven = true
                end
            elseif w == false and not seen[addr] then
                maskWatch[addr] = nil
            end
        end
        local fighting = (game.bossFightActive and game.bossFightActive()) or net.partnerFighting or net.toldFighting
        if maskGiven then
            if fighting then
                maskOffAt = nil
            else
                maskOffAt = maskOffAt or now
                if now - maskOffAt >= 8 then
                    maskGiven, maskOffAt = false, nil
                    if api.moves.endTemp then
                        api.moves.endTemp("the fight is over")
                    end
                end
            end
        end
    end

    -- (1.9.12) The game's own way, from its files: the HouHouHou finisher (GA_Hun_BEx_HouHouHou_01) equips the mask itself
    -- (LGAAction_EquipTemporaryWeapon, Weapon_Hun_Temp_HouHouHouHead, slot Weapon.Slot.Main), the weapon's passive
    -- (GA_TempWeaponPassive) marks it worn (GE_HasTempWeapon, tag CharacterState.HasTempWeapon.HouHouHouHead), and the same
    -- finisher makes this world's pole (GAA_FindOrCreatePole). So each player's own finisher is what gives it (1.9.10-11:
    -- both may finish summons, the E prompt copied). Here only told: a fight's weapon coming into this player's hand or
    -- going, and whether the game marked it worn, so the next log says whether the guest's finisher gave it.
    local tempSeen = { path = nil, worn = nil, at = 0 }
    local function watchTempWeapon(now)
        if now < tempSeen.at or not (api.moves and api.moves.heldPath) then
            return
        end
        tempSeen.at = now + 1.0
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local p = api.moves.heldPath(pawn)
        local temp = p and p:find("/Weapon/Temp_", 1, true) and p or nil
        local worn = temp ~= nil and game.hasEffect ~= nil and game.hasEffect(pawn, "HasTempWeapon") == true
        if temp ~= tempSeen.path or worn ~= tempSeen.worn then
            if temp then
                log(string.format("Fight's weapon in your hand: %s, the game's worn mark (GE_HasTempWeapon): %s.",
                    temp:match("([^./]+)$") or temp, worn and "yes" or "NO"))
            elseif tempSeen.path then
                log("Fight's weapon gone from your hand: " .. (tempSeen.path:match("([^./]+)$") or tempSeen.path) .. ".")
            end
            tempSeen.path, tempSeen.worn = temp, worn
        end
    end

    local function holdCarry(now)
        for name, c in pairs(carry) do
            local actor = coop.enemies()[name]
            if now > c.untilAt then
                carry[name] = nil
            elseif valid(actor) and not game.isDead(actor) and runsHere(name, actor:GetAddress()) then
                local hp, max = game.getHealth(actor)
                if hp and max and max > 0 and hp / max > c.frac + 0.02 then
                    game.setHealth(actor, math.max(1, c.frac * max))
                    fix.carried = fix.carried + 1
                    if not c.said then
                        c.said = true
                        log(string.format("%s came back whole after the host's respawn: held at %d%% of its health, as it was.",
                            name, math.floor(c.frac * 100 + 0.5)))
                    end
                end
            end
        end
    end

    -- Guest: the host's death refreshed this world too (handlers.R "death"): a boss this game runs keeps its share.
    local onR = coop.handlers.R
    coop.handlers.R = function(kind, from, ...)
        -- (1.9.6: and up the whole while, not just back from a death of one's own: net.upAt.)
        if fix.on and kind == "death" and not coop.isHost() and from == nil and net.deadSince == nil
            and os.clock() - (net.upAt or -1e9) > 10
            and (net.toldFighting or (game.bossFightActive and game.bossFightActive())) then
            startCarry("The host's respawn came while you still fought")
        end
        local r = onR(kind, from, ...)
        if fix.on and not coop.isHost() and from == nil then
            clearSummonsSoon("This world refreshed")
        end
        return r
    end

    ------------------------------------------------------------------ 4. moves that won't start

    local tagLib = nil
    local function requiredTags(cls)
        local tags = {}
        pcall(function()
            local cdo = cls:GetCDO()
            cdo.ActivationRequiredTags.GameplayTags:ForEach(function(_, e)
                local t = e:get()
                local n = t and t.TagName and t.TagName:ToString()
                if n and n ~= "None" then
                    tags[#tags + 1] = n
                end
            end)
        end)
        return tags
    end

    local function container(tags)
        local list = {}
        for _, n in ipairs(tags) do
            list[#list + 1] = { TagName = FName(n) }
        end
        return { GameplayTags = list, ParentTags = {} }
    end

    -- The move's needed state given to the body for its start, taken off again. True if it started.
    function game.forceAbility(actor, asc, cls)
        if not (fix.on and valid(actor) and valid(asc) and valid(cls)) then
            return false
        end
        local tags = requiredTags(cls)
        if #tags == 0 then
            return false
        end
        tagLib = valid(tagLib) and tagLib or StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
        if not valid(tagLib) then
            return false
        end
        local c = container(tags)
        if not pcall(function() tagLib:AddLooseGameplayTags(actor, c, false) end) then
            once("tags", "Moves: a move's needed state can't be given here (AddLooseGameplayTags refused).")
            return false
        end
        local ok, started = pcall(function() return asc:TryActivateAbilityByClass(cls, true) end)
        local function off()
            pcall(function() tagLib:RemoveLooseGameplayTags(actor, container(tags), false) end)
        end
        if game.after then
            game.after(0.05, off)
        else
            off()
        end
        started = ok and started == true
        if started then
            fix.forced = fix.forced + 1
            local cn = select(2, pcall(function() return cls:GetFName():ToString() end))
            once("forced " .. tostring(cn), string.format("Moves: %s started with the state it needs (%s) given for its start.",
                tostring(cn), table.concat(tags, " ")))
        end
        return started
    end

    ------------------------------------------------------------------ 12. a weapon's state on the partner's figure

    -- (1.9.14) From the game's files: the player's moves that need a weapon state to start (ActivationRequiredTags) and to
    -- pick their branch mid-move (the RequireTags of their timeline's actions): the drunk sword's Drunk/Zui combos and dashes
    -- (HuaQianXiao.PreZui, ZuiJian), the chaos blade's forms and its fire/ice versions (ChaosBlade.Normal, Ice, Fire), the
    -- twin snakes' thrown and normal moves (SnakeDual.Normal, Thrown), LuanYing's Snap Soul, YanYueDao reinforced, the bronze
    -- sword's deflect. The player's own weapon keeps that state on them the whole while; the figure of them on the other PC
    -- never had it, and forceAbility gave it for the start alone, so those moves started wrong or not at all there. Each
    -- PC tells its own player's (AST, when it changes and every 5 s); the other keeps exactly those on that figure.
    fix.STATE_TAGS = {
        "CharacterState.AbilityState.HuaQianXiao.PreZui", "CharacterState.AbilityState.HuaQianXiao.ZuiJian",
        "CharacterState.AbilityState.ChaosBlade.Normal", "CharacterState.AbilityState.ChaosBlade.Ice",
        "CharacterState.AbilityState.ChaosBlade.Fire", "CharacterState.AbilityState.SnakeDual.Normal",
        "CharacterState.AbilityState.SnakeDual.Thrown", "CharacterState.AbilityState.LuanYing.SnapSoul",
        "CharacterState.AbilityState.YanYueDao.Reinforced.On", "CharacterState.AbilityState.BronzeSword.Deflect",
        -- (1.9.15) More a move needs to start (ActivationRequiredTags in the player's abilities): the draw-attack talent of
        -- the SWT_Power swaps (Chaos, DualHook, Horizontal, ShuangYue, LuanYing P2), the weapon upgrades of 13 moves, the
        -- chained finishers' window (the _01_B ones), the MoJian edge's own tag (its perfect dodge, its run-up finisher).
        -- Only what the player really has is told (read off their own body); nothing is ever given to the player here.
        "CharacterState.Talent.EnableDrawAttack",
        "CharacterState.WeaponUpgrade.BronzeSword.Nsp", "CharacterState.WeaponUpgrade.BronzeSword.BHold",
        "CharacterState.WeaponUpgrade.ChaosBlade.FireHold", "CharacterState.WeaponUpgrade.ChaosBlade.IceHold",
        "CharacterState.WeaponUpgrade.ChaosBlade.PhysicHold", "CharacterState.WeaponUpgrade.Double.YingSha",
        "CharacterState.WeaponUpgrade.YuuBlade.FastHeavyAttack", "CharacterState.WeaponUpgrade.DualHook.Evolution",
        "CharacterState.WeaponUpgrade.Jade.EnableDA", "CharacterState.WeaponUpgrade.ZhuoBiDun.Slide",
        "CharacterState.WeaponUpgrade.ShuangYue.CanSwiftDash", "CharacterState.WeaponUpgrade.Tang.ShunSha",
        "CharacterState.Execution.CanContinuousExecution", "Weapon.Type.ShaqiWeapon.Mojian",
    }
    -- (1.9.16) And every other state the player's moves look at, to start or mid-move to pick their version (the RequireTags
    -- of their timelines): the buffs, charges, elements and phases of each weapon, its upgrades, the talent, the weapon-type
    -- tags a weapon put in a figure's hand doesn't give (178 more, from the player's ability files). Not the short gates of
    -- moving (Dash.Cooldown/Forbid, Stance.Forbid, InStrongPush, LocoTransition): a figure kept in one a moment too long would
    -- refuse a dash. The first 25 are looked at each time, these a slice each time (all of them in about a second).
    fix.STATE_ALWAYS = #fix.STATE_TAGS
    for _, t in ipairs({
        "CharacterState.AbilityState.BaiShanFengLeiJian.Thunder",
        "CharacterState.AbilityState.BaiShanFengLeiJian.Unleashed",
        "CharacterState.AbilityState.BaiShanFengLeiJian.Wind", "CharacterState.AbilityState.BaiYing.Buff.Bing",
        "CharacterState.AbilityState.BaiYing.GhostTrail", "CharacterState.AbilityState.BaiYing.SWT.DodgeSuccess",
        "CharacterState.AbilityState.ChangHong.P1.ThunderState", "CharacterState.AbilityState.ChaosBlade.Exe.Fire",
        "CharacterState.AbilityState.ChaosBlade.Exe.Frost", "CharacterState.AbilityState.ChaosBlade.FireReady",
        "CharacterState.AbilityState.ChaosBlade.RemoveBuff", "CharacterState.AbilityState.ChaosBlade.Switch",
        "CharacterState.AbilityState.ChiRen.Burning",
        "CharacterState.AbilityState.ChiZheCanJian.Zui.Dodge",
        "CharacterState.AbilityState.DaTouWaWa.WuWuWu",
        "CharacterState.AbilityState.DualHook.CanConnect", "CharacterState.AbilityState.DualHook.CanPursure",
        "CharacterState.AbilityState.Environment.WeaponFlame", "CharacterState.AbilityState.FengLeiJian.HasAnyEnergy",
        "CharacterState.AbilityState.FengLeiJian.InBHold", "CharacterState.AbilityState.GuiTouBlade.InBHold",
        "CharacterState.AbilityState.GuiTouDao.Buff", "CharacterState.AbilityState.HeiMoShang.Buff",
        "CharacterState.AbilityState.HeiMoShang.GpSuccess",
        "CharacterState.AbilityState.Horizontal.CantCriticalHitWindow",
        "CharacterState.AbilityState.Horizontal.Charging", "CharacterState.AbilityState.Horizontal.HitPowered",
        "CharacterState.AbilityState.Horizontal.HitPowerWindow", "CharacterState.AbilityState.Horizontal.Overcharged",
        "CharacterState.AbilityState.HuaQianXiao.Drinking", "CharacterState.AbilityState.HuoLiuXing.CanJumpTimeline",
        "CharacterState.AbilityState.InSpecialPerform",
        "CharacterState.AbilityState.Iron.Buff.Lv1", "CharacterState.AbilityState.Iron.Buff.Lv2",
        "CharacterState.AbilityState.Iron.Buff.Lv3", "CharacterState.AbilityState.JiangJun.WuXuan",
        "CharacterState.AbilityState.Jigsaw", "CharacterState.AbilityState.Jigsaw.HasSawHit",
        "CharacterState.AbilityState.JinGua.CanRelease", "CharacterState.AbilityState.JinGua.Charge2",
        "CharacterState.AbilityState.JinGua.Charge3", "CharacterState.AbilityState.LionHead.Main",
        "CharacterState.AbilityState.Long.CanBBB", "CharacterState.AbilityState.LuanYing.Buff",
        "CharacterState.AbilityState.LuanYing.BuffP2", "CharacterState.AbilityState.LuanYing.TianMiaoShown",
        "CharacterState.AbilityState.MiaoShouFeiDao.DBCanmove", "CharacterState.AbilityState.MiaoShouFeiDao.DBFade",
        "CharacterState.AbilityState.PoJun.Enhanced", "CharacterState.AbilityState.PoJun.ExtendedEnhanced",
        "CharacterState.AbilityState.ShachiBow.Great", "CharacterState.AbilityState.ShachiBow.Perfect",
        "CharacterState.AbilityState.ShuangYue.Enhanced", "CharacterState.AbilityState.ShuangYue.Enhanced.Phase1",
        "CharacterState.AbilityState.ShuangYue.Enhanced.Phase2", "CharacterState.AbilityState.ShuangYue.PerfectDodge",
        "CharacterState.AbilityState.ShuangYue.PerfectDodgeWindow",
        "CharacterState.AbilityState.SlitheringSword.DA.InLoop",
        "CharacterState.AbilityState.SlitheringSword.DA.NoShachi",
        "CharacterState.AbilityState.SlitheringSword.DeflectReinforced",
        "CharacterState.AbilityState.SlitheringSword.RandomDB.DB1",
        "CharacterState.AbilityState.SlitheringSword.RandomDB.DB3",
        "CharacterState.AbilityState.SlitheringSword.StanceEnter",
        "CharacterState.AbilityState.SlitheringSword.StanceLoop",
        "CharacterState.AbilityState.SnakeDual.Deflect.Right", "CharacterState.AbilityState.SnakeDual.HasProjectile",
        "CharacterState.AbilityState.Stance.DeflectAttackToStance",
        "CharacterState.AbilityState.Stance.DeflectingBack",
        "CharacterState.AbilityState.Stance.NoTickShachiCost", "CharacterState.AbilityState.ThrownWeaponTrace",
        "CharacterState.AbilityState.TianShaShuangYue.DB.Phase0.1",
        "CharacterState.AbilityState.TianShaShuangYue.DB.Phase0.2",
        "CharacterState.AbilityState.TianShaShuangYue.DB.Phase0.3",
        "CharacterState.AbilityState.TianShaShuangYue.DB.Phase1",
        "CharacterState.AbilityState.TianShaShuangYue.DB.Phase1.1",
        "CharacterState.AbilityState.TianShaShuangYue.DB.Phase1.2",
        "CharacterState.AbilityState.TianShaShuangYue.DB.Phase1.3",
        "CharacterState.AbilityState.TianShaShuangYue.DB.Phase2",
        "CharacterState.AbilityState.TieKuangQuanTao.Charge.LV.1",
        "CharacterState.AbilityState.TieKuangQuanTao.Charge.PeffectSuccess",
        "CharacterState.AbilityState.TieKuangQuanTao.Charge.PerfectTime",
        "CharacterState.AbilityState.TieKuangQuanTao.Charge.Window",
        "CharacterState.AbilityState.TieKuangQuanTao.Deflect.L",
        "CharacterState.AbilityState.TieKuangQuanTao.Deflect.R",
        "CharacterState.AbilityState.TieKuangQuanTao.GpSuccess.Lv1",
        "CharacterState.AbilityState.TigerCannon.CanQuickCharge", "CharacterState.AbilityState.TigerCannon.Great",
        "CharacterState.AbilityState.TigerCannon.Perfect", "CharacterState.AbilityState.Troop.Blue",
        "CharacterState.AbilityState.WoodenSword.OnPerfect",
        "CharacterState.AbilityState.WoodenSword.PerfectTimingWindow",
        "CharacterState.AbilityState.XieShan.AcquireOnce.AAAB",
        "CharacterState.AbilityState.XieShan.AcquireOnce.AAABB",
        "CharacterState.AbilityState.XieShan.AcquireOnce.AABB", "CharacterState.AbilityState.XieShan.AcquireOnce.BBB",
        "CharacterState.AbilityState.XieShan.AcquireOnce.SWT.First",
        "CharacterState.AbilityState.XieShan.AcquireOnce.SWT.Second",
        "CharacterState.AbilityState.XieShan.DB.FullCharge", "CharacterState.AbilityState.XieShan.LastElement.Fire",
        "CharacterState.AbilityState.XieShan.LastElement.Ice",
        "CharacterState.AbilityState.XieShan.LastElement.Thunder",
        "CharacterState.AbilityState.XieShan.SWT.Element.Fire", "CharacterState.AbilityState.XieShan.SWT.Element.Ice",
        "CharacterState.AbilityState.XieShan.SWT.Element.Thunder", "CharacterState.AbilityState.YuBi.P2",
        "CharacterState.AbilityState.YuuBlade.CriticalBuff", "CharacterState.AbilityState.ZhanMa.ChargeAttack",
        "CharacterState.AbilityState.ZhanMa.DrawBlood", "CharacterState.AbilityState.ZhuoBiDun.BlockElectrified",
        "CharacterState.AbilityState.ZhuoBiDun.Cost", "CharacterState.AbilityState.ZhuoBiDun.CounterAttack",
        "CharacterState.AbilityState.ZhuoBiDun.DisableBlockEffect", "CharacterState.AbilityState.ZhuoBiDun.FastEnd",
        "CharacterState.AbilityState.ZhuoBiDun.FromBlocker", "CharacterState.AbilityState.ZhuoBiDun.Push",
        "CharacterState.AbilityState.ZhuoBiDun.SoftCollision", "CharacterState.Talent.UltimateInvulnerable",
        "CharacterState.WeaponUpgrade.BaiShanFengLeiJian.Evolution",
        "CharacterState.WeaponUpgrade.BaiYing.GainShachiBuffAtk", "CharacterState.WeaponUpgrade.BrutalAxe.FastCharge",
        "CharacterState.WeaponUpgrade.BrutalAxe.RunChargeCombo",
        "CharacterState.WeaponUpgrade.ChaosBlade.ShaQiReplay", "CharacterState.WeaponUpgrade.ChaosBlade.ZhuHun",
        "CharacterState.WeaponUpgrade.ChiZheCanJian.FastDrink", "CharacterState.WeaponUpgrade.Double.CanBuff",
        "CharacterState.WeaponUpgrade.Double.YingSha.Lv2", "CharacterState.WeaponUpgrade.Double.YingSha.Lv3",
        "CharacterState.WeaponUpgrade.DualHook.CanReflectPowerAttack",
        "CharacterState.WeaponUpgrade.DualHook.InputWindow", "CharacterState.WeaponUpgrade.DualHook.InputWindow.Lv1",
        "CharacterState.WeaponUpgrade.DualHook.InputWindow.Lv2",
        "CharacterState.WeaponUpgrade.DualHook.InputWindow.Lv3", "CharacterState.WeaponUpgrade.DuYanBow.LaserEyes",
        "CharacterState.WeaponUpgrade.GuiTouBlade.CanBuff",
        "CharacterState.WeaponUpgrade.GuiTouBlade.CanManualExplode",
        "CharacterState.WeaponUpgrade.HuoLiuXing.Evolution", "CharacterState.WeaponUpgrade.Jade.Afterimage",
        "CharacterState.WeaponUpgrade.JinGua.AdditiveWave", "CharacterState.WeaponUpgrade.LionHead.Evolution",
        "CharacterState.WeaponUpgrade.Long.LieZhan.Lv2", "CharacterState.WeaponUpgrade.Long.LieZhan.Lv3",
        "CharacterState.WeaponUpgrade.MiaoShouFeiDao.Dash_F",
        "CharacterState.WeaponUpgrade.MiaoShouFeiDao.DeflectCounter", "CharacterState.WeaponUpgrade.MoJian.Evolution",
        "CharacterState.WeaponUpgrade.PoJun.DB.02", "CharacterState.WeaponUpgrade.PoJun.Evolution",
        "CharacterState.WeaponUpgrade.ShachiHook.CanJumpOut", "CharacterState.WeaponUpgrade.TanLang.Evolution",
        "CharacterState.WeaponUpgrade.TieKuangQuanTao.Shockwave",
        "CharacterState.WeaponUpgrade.YanYueDao.ReinforcedAfterSpecialState",
        "CharacterState.WeaponUpgrade.YanYueDao.Unstoppable", "CharacterState.WeaponUpgrade.YanYueDao.Wind",
        "CharacterState.WeaponUpgrade.YouLongCha.PerfectHit", "CharacterState.WeaponUpgrade.YouLongTou.StikeThrough",
        "CharacterState.WeaponUpgrade.YouLongTou.WaterCannon_V2",
        "CharacterState.WeaponUpgrade.YuuBlade.YaoQiExplode.V1",
        "CharacterState.WeaponUpgrade.YuuBlade.YaoQiExplode.V2",
        "CharacterState.WeaponUpgrade.YuuBlade.YaoQiExplode.V3", "CharacterState.WeaponUpgrade.ZhuoBiDun.Fast",
        "CharacterState.WeaponUpgrade.ZiMingJian.CCC.StopUpdatingIK", "Weapon.Type.DoubleBlade",
        "Weapon.Type.DoubleBlade.Default", "Weapon.Type.DoubleBlade.Jade", "Weapon.Type.Horizontal",
        "Weapon.Type.Jade", "Weapon.Type.Jade.Evaluation", "Weapon.Type.Jigsaw", "Weapon.Type.LongBlade.ChiRen",
        "Weapon.Type.LongBlade.Default", "Weapon.Type.LongBlade.Horizontal", "Weapon.Type.ShaqiWeapon.Lute.Evolution",
        "Weapon.Type.SlitheringSword", "Weapon.Type.SnakeDual",
    }) do
        fix.STATE_TAGS[#fix.STATE_TAGS + 1] = t
    end
    fix.STATE_SLICE = 30        -- (1.9.18: 60 before; all of them now in about 1.5 s, half the reads each look)
    fix.STATE_LOOK_S, fix.STATE_AGAIN_S = 0.2, 5.0
    local stateTold = { text = nil, at = -1e9, look = 0 }
    local stateOn = {}          -- figure's address -> { [tag] = true } given it here
    local stateWant = {}        -- partner number -> { [tag] = true } they last told
    local function ascOf(actor)
        local bl = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
        local asc = nil
        pcall(function() asc = bl:GetAbilitySystemComponent(actor) end)
        return valid(asc) and asc or nil
    end
    local function tellStates(now)
        if now < stateTold.look then
            return
        end
        stateTold.look = now + fix.STATE_LOOK_S
        local _, pawn = api.getPlayer1()
        local asc = valid(pawn) and ascOf(pawn) or nil
        if not asc then
            return
        end
        stateTold.have = stateTold.have or {}
        stateTold.keys = stateTold.keys or {}
        local all = #fix.STATE_TAGS
        local function look(i)
            local key = stateTold.keys[i]
            if not key then
                key = { TagName = FName(fix.STATE_TAGS[i]) }
                stateTold.keys[i] = key
            end
            local ok, n = pcall(function() return asc:GetGameplayTagCount(key) end)
            stateTold.have[i] = (ok and type(n) == "number" and n > 0) or nil
        end
        for i = 1, math.min(fix.STATE_ALWAYS or all, all) do
            look(i)
        end
        local c = stateTold.cursor or ((fix.STATE_ALWAYS or all) + 1)
        for _ = 1, (fix.STATE_SLICE or 0) do
            if c > all then
                c = (fix.STATE_ALWAYS or all) + 1
            end
            if c <= all then
                look(c)
            end
            c = c + 1
        end
        stateTold.cursor = c
        local have = {}
        for i = 1, all do
            if stateTold.have[i] then
                have[#have + 1] = tostring(i)
            end
        end
        local text = #have > 0 and table.concat(have, ",") or "-"
        if text ~= stateTold.text or now - stateTold.at >= fix.STATE_AGAIN_S then
            stateTold.text, stateTold.at = text, now
            coop.sendEvent("AST", text)
        end
    end
    coop.handlers.AST = function(rest, from)
        local want = {}
        for i in tostring(rest or ""):gmatch("(%d+)") do
            local t = fix.STATE_TAGS[tonumber(i)]
            if t then
                want[t] = true
            end
        end
        stateWant[from or 1] = want
    end
    local function keepStates(now)
        if now < (stateTold.keepAt or 0) then
            return
        end
        stateTold.keepAt = now + fix.STATE_LOOK_S
        tagLib = valid(tagLib) and tagLib or StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
        if not valid(tagLib) then
            return
        end
        for _, p in ipairs(coop.partners() or {}) do
            local ghost = p.ghost
            if valid(ghost) then
                local addr = ghost:GetAddress()
                local on = stateOn[addr] or {}
                stateOn[addr] = on
                local want = stateWant[p.number or 1] or stateWant[1] or {}
                for t in pairs(want) do
                    if not on[t] and pcall(function() tagLib:AddLooseGameplayTags(ghost, container({ t }), false) end) then
                        on[t] = true
                        once("state " .. t, "Moves: your partner's figure keeps their weapon state " .. t:gsub("^CharacterState%.AbilityState%.", "")
                            .. " while they have it.")
                    end
                end
                for t in pairs(on) do
                    if not want[t] then
                        pcall(function() tagLib:RemoveLooseGameplayTags(ghost, container({ t }), false) end)
                        on[t] = nil
                    end
                end
            end
        end
    end

    ------------------------------------------------------------------ 13. the boss's tension meter (host)

    -- (1.9.14) The game's TensionMeter rates the player's stress in a boss fight (UCombatTelemetryComponent on this PC's own
    -- player), and 244 conditions in the bosses' behaviour trees pick moves by it (BTDecorator_TensionQuery: raw <= 1, > 3,
    -- > 4): MoTian, LengTu, MengHua, YuBi, GuiChai Red/P2/Yellow, ChiLian, GuWanYue, the SmartAttack trees. It reads the
    -- host alone. Not changed (the game's own code), only logged: the boss's reading every 30 s of a fight, on the host.
    fix.TENSION_LOG_S = 30
    local tensionAt = 0
    local function logTension(now)
        if now < tensionAt then
            return
        end
        tensionAt = now + fix.TENSION_LOG_S
        local tl = StaticFindObject("/Script/TensionMeter.Default__TensionLibrary")
        if not valid(tl) then
            return
        end
        local tiers = { [0] = "Calm", "Steady", "Neutral", "Pressured", "Panic", "Overwhelmed" }
        for name, actor in pairs(coop.enemies() or {}) do
            if valid(actor) and not game.isDead(actor) and game.isBoss and game.isBoss(actor, actor:GetAddress())
                and game.bossAt and game.bossAt(actor:GetAddress(), actor) then
                local ok, r = pcall(function() return tl:GetTensionReadout(actor, actor) end)
                if ok and r then
                    local okV, raw, tier = pcall(function() return r.Raw, r.Tier end)
                    if okV and type(raw) == "number" then
                        log(string.format("Tension (the game's, the host's alone): %s at %.2f, %s; its moves are picked by it.",
                            name, raw, tiers[tonumber(tier) or -1] or tostring(tier)))
                    end
                end
            end
        end
    end

    ------------------------------------------------------------------ 13b. which kinds of boss are near (1.9.18)

    -- (1.9.18) The scans of the world for one boss's props and breakables (FindAllOf) only while a boss of that kind is
    -- near either player, looked at once a second from the enemy list. Before, six scans four times a second with none of
    -- them anywhere: bossfix 16 ms a second, single steps up to 33 ms (the play log of 11-27).
    fix.KIND_WORDS = { menghua = "menghua", liondancer = "liondancer", zuoshang = "zuoshang", chilian = "chilian",
        qishu = "qishu" }
    local kinds = { at = 0, near = {}, cls = {}, clearAt = 0 }
    local function nearKinds(now)
        if now < kinds.at then
            return kinds.near
        end
        kinds.at = now + 1.0
        if now >= kinds.clearAt then
            kinds.cls, kinds.clearAt = {}, now + 30     -- (addresses are reused: the classes known are forgotten now and then)
        end
        local near = {}
        local _, pawn = api.getPlayer1()
        local here = valid(pawn) and pawn:K2_GetActorLocation() or nil
        local p = coop.partners()[1]
        local their = p and p.target
        for _, a in pairs(coop.enemies() or {}) do
            if valid(a) then
                local addr = a:GetAddress()
                local cn = kinds.cls[addr]
                if cn == nil then
                    local ok, c = pcall(function() return a:GetClass():GetFName():ToString() end)
                    cn = (ok and type(c) == "string") and c:lower() or ""
                    kinds.cls[addr] = cn
                end
                for k, w in pairs(fix.KIND_WORDS) do
                    if not near[k] and cn:find(w, 1, true) then
                        local ok, l = pcall(function() return a:K2_GetActorLocation() end)
                        if ok and l and ((here and api.distance(l, here) <= 8000)
                            or (their and their.X and api.distance(l, their) <= 8000)) then
                            near[k] = true
                        end
                    end
                end
            end
        end
        kinds.near = near
        return near
    end

    ------------------------------------------------------------------ 14. a fight's breakable things (DBRK)

    -- (1.9.15) Breakable things of a boss fight, each world's own: ZuoShang P2's dragon pillars (BP_ZuoShang_P2_DragonPillar,
    -- a BP_EnvironmentalDestructibleBase that keeps his guard bar filling: GE_DragonPillar_ShachiAura), ChiLian P2's snakes
    -- (BP_Destructible_Snake, from BP_ChiLian_CA_SnakeSpawner), QiShu's icicles (BP_QiShu_Bing_Icicle). Broken on one screen,
    -- standing on the other, and the host's pillar kept the boss's bar filling. One broken here (its health to 0, or gone
    -- from low health) is told; the other world breaks the one of that kind nearest that spot, the game's way first.
    fix.BREAK_CLASSES = { "BP_ZuoShang_P2_DragonPillar_C", "BP_Destructible_Snake_C", "BP_QiShu_Bing_Icicle_C" }
    fix.BREAK_KIND = { BP_ZuoShang_P2_DragonPillar_C = "zuoshang", BP_Destructible_Snake_C = "chilian",
        BP_QiShu_Bing_Icicle_C = "qishu" }
    fix.BREAK_LOOK_S, fix.BREAK_NEAR_CM, fix.BREAK_MATCH_CM = 0.25, 6000, 400
    local brk = { at = 0, seen = {}, quiet = {} }      -- seen: address -> { cls, fname, x, y, z, frac }
    local function healthFrac(a)
        local h, m = game.getHealth(a)
        return (h and m and m > 0) and h / m or nil
    end
    local function lookBreaks(now)
        if now < brk.at then
            return
        end
        brk.at = now + fix.BREAK_LOOK_S
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local here = pawn:K2_GetActorLocation()
        local alive, scanned = {}, {}
        local near = nearKinds(now)
        for _, cls in ipairs(fix.BREAK_CLASSES) do
            if near[fix.BREAK_KIND[cls]] then
                scanned[cls] = true
            end
            for _, a in ipairs(scanned[cls] and (FindAllOf(cls) or {}) or {}) do
                pcall(function()
                    local l = a:K2_GetActorLocation()
                    if api.distance(l, here) <= fix.BREAK_NEAR_CM then
                        local addr = a:GetAddress()
                        local f = healthFrac(a)
                        local s = brk.seen[addr]
                        alive[addr] = true
                        if s == nil then
                            s = { cls = cls, fname = a:GetFName():ToString() }
                            brk.seen[addr] = s
                        end
                        s.x, s.y, s.z = l.X, l.Y, l.Z
                        if f ~= nil and f <= 0 and (s.frac == nil or s.frac > 0) and not brk.quiet[addr] then
                            coop.sendEvent("DBRK", string.format("%s %.0f %.0f %.0f", cls, l.X, l.Y, l.Z))
                            once("brk " .. cls, "Broken here, told to the other world: " .. cls .. ".")
                            brk.quiet[addr] = true
                        end
                        s.frac = f or s.frac
                    end
                end)
            end
        end
        for addr, s in pairs(brk.seen) do
            if not alive[addr] and scanned[s.cls] then
                -- (Gone from low health between two looks: broken. Gone whole: a despawn, each world's own.)
                if s.frac ~= nil and s.frac > 0 and s.frac < 0.35 and not brk.quiet[addr] then
                    coop.sendEvent("DBRK", string.format("%s %.0f %.0f %.0f", s.cls, s.x, s.y, s.z))
                end
                brk.seen[addr], brk.quiet[addr] = nil, nil
            end
        end
    end
    coop.handlers.DBRK = function(rest)
        local cls, sx, sy, sz = (rest or ""):match("^(%S+) (%S+) (%S+) (%S+)$")
        local x, y, z = tonumber(sx), tonumber(sy), tonumber(sz)
        local known = false
        for _, c in ipairs(fix.BREAK_CLASSES) do
            known = known or c == cls
        end
        if not (known and x and y and z) then
            return
        end
        local best, bestD = nil, fix.BREAK_MATCH_CM
        for _, a in ipairs(FindAllOf(cls) or {}) do
            pcall(function()
                local d = api.distance(a:K2_GetActorLocation(), { X = x, Y = y, Z = z })
                if d <= bestD and (healthFrac(a) or 1) > 0 then
                    best, bestD = a, d
                end
            end)
        end
        if not valid(best) then
            return
        end
        brk.quiet[best:GetAddress()] = true
        local done = false
        for _, call in ipairs({ "Death", "EnterDeadState", "Explode" }) do
            if not done then
                done = pcall(function() best[call](best) end)
            end
        end
        if not done then
            pcall(function()
                local set = best.AttributeSetBase
                set.Health.CurrentValue, set.Health.BaseValue = 0, 0
            end)
        end
        log("Broken in the other world, so here too: " .. cls .. (done and "" or " (its health to 0)") .. ".")
    end

    ------------------------------------------------------------------ 15. a fight's props only the host makes (MPROP)

    -- (1.9.15) Props a boss makes from its passive or its AI, which a copy never runs, so only the host's world has them:
    -- MengHua's energy (BP_MengHua_Energy, from GA_MengHua_Energy_Passive / GA_MengHua_XuKong_Passive: the players take it
    -- by touch, PlayerCollide; the boss draws in what is left, BossCollide), LionDancer P2's area and the links between his
    -- poles (BP_LionDance_Area, BP_LionDancing_Link: BTService_FindPole, GA_LionDancer_P2_PolePassive). The host tells each
    -- one near the guest (MPROP id class x y z yaw, many to an event) and when it goes (MPROPX id); the guest has its own
    -- made there and moved along. A guest who walks into the host's energy tells it (MPROPC id): the host's is taken the
    -- game's way (PlayerCollide), so the boss can't draw it in.
    fix.MIRROR_PROPS = { "BP_MengHua_Energy_C", "BP_LionDance_Area_C", "BP_LionDancing_Link_C" }
    -- (1.9.18: only while their boss is near: a LionDancer area left in the host's world was made on the guest's in Houjie,
    -- with no LionDancer fight, 11-27 17:31. One told whose boss went away is taken back, MPROPX.)
    fix.MIRROR_PROP_KIND = { BP_MengHua_Energy_C = "menghua", BP_LionDance_Area_C = "liondancer",
        BP_LionDancing_Link_C = "liondancer" }
    fix.MPROP_LOOK_S, fix.MPROP_NEAR_CM, fix.MPROP_TAKE_CM = 0.25, 8000, 160
    -- (1.9.17: by whichever game made them, its boss run there (handover): each PC tells its own, never the ones it made for
    -- the other's (mp.made), and its ids say whose (h.. or g..).)
    local mp = { at = 0, told = {}, byId = {}, ids = {}, nextId = 1, mine = {}, lastHeard = {}, made = {} }
    local function myTag()
        return coop.isHost() and "h" or "g"
    end
    local function mpropHost(now)
        if now < mp.at then
            return
        end
        mp.at = now + fix.MPROP_LOOK_S
        local p = coop.partners()[1]
        local their = p and (p.target or (valid(p.ghost) and p.ghost:K2_GetActorLocation())) or nil
        if not their then
            return
        end
        local seen, batch = {}, {}
        local near = nearKinds(now)
        for _, cls in ipairs(fix.MIRROR_PROPS) do
            for _, a in ipairs(near[fix.MIRROR_PROP_KIND[cls]] and (FindAllOf(cls) or {}) or {}) do
                pcall(function()
                    local addr = a:GetAddress()
                    if mp.made[addr] then
                        return                  -- (one made here for the other's: theirs, not told back)
                    end
                    local l = a:K2_GetActorLocation()
                    if api.distance(l, their) > fix.MPROP_NEAR_CM then
                        return
                    end
                    local id = mp.ids[addr]
                    if not id then
                        id = myTag() .. mp.nextId
                        mp.nextId = mp.nextId + 1
                        mp.ids[addr] = id
                        mp.byId[id] = a
                    end
                    seen[id] = true
                    local r = a:K2_GetActorRotation()
                    local t = mp.told[id]
                    if not t or math.abs(t.x - l.X) + math.abs(t.y - l.Y) + math.abs(t.z - l.Z) > 30 or now - t.at > 5 then
                        mp.told[id] = { x = l.X, y = l.Y, z = l.Z, at = now }
                        local path = game.classPathOf and game.classPathOf(a) or nil
                        if path then
                            batch[#batch + 1] = string.format("%s %s %.0f %.0f %.0f %.0f", id, path, l.X, l.Y, l.Z, r.Yaw or 0)
                        end
                    end
                end)
            end
        end
        for i = 1, #batch, 3 do         -- (3 to an event: a class path is long, events are kept under 600 characters)
            coop.sendEvent("MPROP", table.concat(batch, ";", i, math.min(#batch, i + 2)))
        end
        for id in pairs(mp.told) do
            if not seen[id] then
                mp.told[id] = nil
                coop.sendEvent("MPROPX", tostring(id))
                for addr, i in pairs(mp.ids) do
                    if i == id then
                        mp.ids[addr] = nil
                    end
                end
                mp.byId[id] = nil
            end
        end
    end
    coop.handlers.MPROP = function(rest)
        local now = os.clock()
        for item in tostring(rest or ""):gmatch("[^;]+") do
            local id, path, sx, sy, sz, syaw = item:match("^(%w+) (%S+) (%S+) (%S+) (%S+) (%S+)$")
            local x, y, z, yaw = tonumber(sx), tonumber(sy), tonumber(sz), tonumber(syaw)
            if id and id:sub(1, 1) == myTag() then
                id = nil                        -- (one of this PC's own, come back: never)
            end
            if id and path and x and y and z then
                mp.lastHeard[id] = now
                local m = mp.mine[id]
                if m then
                    m.x, m.y, m.z = x, y, z
                    if valid(m.actor) then
                        pcall(function()
                            m.actor:K2_SetActorLocationAndRotation({ X = x, Y = y, Z = z },
                                { Pitch = 0.0, Yaw = yaw or 0, Roll = 0.0 }, false, {}, true)
                        end)
                    end
                elseif game.spawnProp then
                    local a = game.spawnProp(path, x, y, z, yaw)
                    if valid(a) then
                        mp.made[a:GetAddress()] = true
                    end
                    mp.mine[id] = { actor = a, x = x, y = y, z = z, energy = path:find("Energy", 1, true) ~= nil }
                    once("mprop " .. path, "The host's " .. (path:match("%.([%w_]+)$") or path) .. " made here too"
                        .. (valid(a) and "." or " (couldn't be made)."))
                end
            end
        end
    end
    local function dropMine(id)
        if not id then
            return
        end
        local m = mp.mine[id]
        if m and valid(m.actor) then
            pcall(function()
                mp.made[m.actor:GetAddress()] = nil
                m.actor:K2_DestroyActor()
            end)
        end
        mp.mine[id], mp.lastHeard[id] = nil, nil
    end
    coop.handlers.MPROPX = function(rest)
        dropMine(tostring(rest or ""):match("^(%w+)$"))
    end
    coop.handlers.MPROPC = function(rest)
        local id = tostring(rest or ""):match("^(%w+)$")
        if not (id and id:sub(1, 1) == myTag()) then
            return                              -- (taken from a copy of this PC's own only)
        end
        local a = mp.byId[id]
        if valid(a) then
            local ok = pcall(function() a:PlayerCollide() end)
            once("mpropc", "The other player took MengHua's energy: taken here the game's way" .. (ok and "." or " (refused)."))
        end
    end
    local function mpropGuest(now)
        local _, pawn = api.getPlayer1()
        local here = valid(pawn) and pawn:K2_GetActorLocation() or nil
        for id, m in pairs(mp.mine) do
            if now - (mp.lastHeard[id] or 0) > 8 then
                dropMine(id)                                -- (no word of it for long: the host's is gone)
            elseif m.energy and here and not m.taken and api.distance(here, { X = m.x, Y = m.y, Z = m.z }) <= fix.MPROP_TAKE_CM then
                m.taken = true
                coop.sendEvent("MPROPC", id)
            end
        end
    end

    ------------------------------------------------------------------ 16. an enemy's state on its copy (EST)

    -- (1.9.16) The states a boss's own moves look at, to start or mid-move to pick their version (the enemies' ability files:
    -- YuBi.P2 in 54 of his moves, ChangHong.P1.ThunderState in 31, Environment.WeaponFlame in 30, HuoTongRen.Reinforced,
    -- Luanshi, LionDancer.Overheat, MengHua.ElementState.*, JiangJun.WuXuan.P2, YanQianSui.Buff.*, GuWanYue.Dizzy, shields...).
    -- They come from passives, AI and effects a copy never runs, so a copy played the plain or the other phase's version of
    -- the move the host's boss made. The host tells each enemy near the guest's own (EST name i,j,..), looked at only for its
    -- own (by its class name) and the shared ones; the guest keeps exactly those on its copy. No talk or subtitle states (a
    -- line said twice), no Dead.
    fix.ENEMY_STATE_TAGS = {
        "CharacterState.AbilityState.AHua.CannotTakeHead", "CharacterState.AbilityState.AHua.GrabHun",
        "CharacterState.AbilityState.AHua.HunDizzy", "CharacterState.AbilityState.AutoGolden.Golden",
        "CharacterState.AbilityState.AutoGolden.Iron", "CharacterState.AbilityState.BaiYing.BuffState.To02",
        "CharacterState.AbilityState.BiHai.HasShield",
        "CharacterState.AbilityState.BiYuan.Attack", "CharacterState.AbilityState.BiYuan.Defence",
        "CharacterState.AbilityState.BiYuan.GPAttack", "CharacterState.AbilityState.BombMan.Ice",
        "CharacterState.AbilityState.BombMan.Poison", "CharacterState.AbilityState.ChangHong.P1.SpearCancel",
        "CharacterState.AbilityState.ChangHong.P1.ThunderState", "CharacterState.AbilityState.ChangHong.P2.Synergy",
        "CharacterState.AbilityState.ChangHong.P2.UpHorse", "CharacterState.AbilityState.ChiLian",
        "CharacterState.AbilityState.ChiLianP2.AltSnake", "CharacterState.AbilityState.ChiLianP2.FastDeath",
        "CharacterState.AbilityState.ChiLianP2.Snake.Despawn", "CharacterState.AbilityState.ChiLianP2.Snake.Spawn",
        "CharacterState.AbilityState.ChiLianP2.ToggleWires",
        "CharacterState.AbilityState.ChiLianP2.XianZhe.Available",
        "CharacterState.AbilityState.ChiLianP2.XianZhe.Enter", "CharacterState.AbilityState.ChiLianP2.XianZhe.Exit",
        "CharacterState.AbilityState.ChiLianP2.XianZhe.InterruptCA.02",
        "CharacterState.AbilityState.ChiLianP2.XianZhe.InterruptCA.03", "CharacterState.AbilityState.Common.Hidden",
        "CharacterState.AbilityState.Common.InCriticalStrike", "CharacterState.AbilityState.Environment.WeaponFlame",
        "CharacterState.AbilityState.FengLeiJian.FengLeiState",
        "CharacterState.AbilityState.FengLeiJian.HasAnyEnergy", "CharacterState.AbilityState.FengXueDaoKe.Buff",
        "CharacterState.AbilityState.FengXueDaoKe.OnBuffAction", "CharacterState.AbilityState.FengXueDaoKe.P2",
        "CharacterState.AbilityState.GeNv.Ice",
        "CharacterState.AbilityState.GuiChai.Gun.Stay", "CharacterState.AbilityState.GuiChai.ShuangGou.IsHard",
        "CharacterState.AbilityState.GuiChai.ShuangGou.PlayerBreak",
        "CharacterState.AbilityState.GuiChai.ShuangGou.SpecialDeflect", "CharacterState.AbilityState.GuWanYue.Dizzy",
        "CharacterState.AbilityState.GuWanYue.P2", "CharacterState.AbilityState.HookMan.Disappear",
        "CharacterState.AbilityState.HookMan.LuanWu", "CharacterState.AbilityState.HorizontalCharge.Ready",
        "CharacterState.AbilityState.HorseCart.HookMan", "CharacterState.AbilityState.HorseCart.HookMan.Disappear",
        "CharacterState.AbilityState.HorseCart.HookMan.StandOnCarriage",
        "CharacterState.AbilityState.HorseCart.HookMan.StandOnHorse",
        "CharacterState.AbilityState.HorseCart.Monster.InCombat", "CharacterState.AbilityState.HuaQianXiao.Drinking",
        "CharacterState.AbilityState.HuaQianXiao.NonDrinkShield", "CharacterState.AbilityState.HuaQianXiao.OnGround",
        "CharacterState.AbilityState.HuaQianXiao.SoftCollision.Attack",
        "CharacterState.AbilityState.HuaQianXiao.ZuiJian", "CharacterState.AbilityState.HuaShan.Rage",
        "CharacterState.AbilityState.HuaShan.Rage.RageTriggered", "CharacterState.AbilityState.HuaShan.Show",
        "CharacterState.AbilityState.HuoLiuXing.CanTriggerQTE",
        "CharacterState.AbilityState.HuoLiuXing.DeactivateChain",
        "CharacterState.AbilityState.HuoLiuXing.DeactivateHeadFlma", "CharacterState.AbilityState.HuoLiuXing.EndQTE",
        "CharacterState.AbilityState.HuoLiuXing.FinalExecution",
        "CharacterState.AbilityState.HuoLiuXing.Hardmode",
        "CharacterState.AbilityState.HuoLiuXing.StartQTE", "CharacterState.AbilityState.HuoLiuXing.ToggleChain",
        "CharacterState.AbilityState.HuoLiuXing.ToggleSpecialChain", "CharacterState.AbilityState.HuoTongRen",
        "CharacterState.AbilityState.HuoTongRen.Reinforced",
        "CharacterState.AbilityState.HuoTongRen.ToggleVisibility", "CharacterState.AbilityState.InSpecialPerform",
        "CharacterState.AbilityState.JiangJun.WuXuan.P2", "CharacterState.AbilityState.JiangJun.WuXuan.SeeZhuoBiDun",
        "CharacterState.AbilityState.JingYe.BloodSuck", "CharacterState.AbilityState.JingYe.GlowEyes",
        "CharacterState.AbilityState.JingYe.KeepAway", "CharacterState.AbilityState.JingYe.P2",
        "CharacterState.AbilityState.LeiDang.CAWarning", "CharacterState.AbilityState.LeiDang.DetectRock",
        "CharacterState.AbilityState.LengTu.LethalState",
        "CharacterState.AbilityState.LionDancer.OnPole", "CharacterState.AbilityState.LionDancer.OnPole.SecondTime",
        "CharacterState.AbilityState.LionDancer.Overheat", "CharacterState.AbilityState.LionDancer.PenHuo",
        "CharacterState.AbilityState.Luanshi", "CharacterState.AbilityState.Luanshi.DelayTrap",
        "CharacterState.AbilityState.MadDoctor.Sacrifice",
        "CharacterState.AbilityState.MaleThug.TwinAxe.BloodCharging",
        "CharacterState.AbilityState.MengHua.CanAutoDodge", "CharacterState.AbilityState.MengHua.ChargeState.Lethal",
        "CharacterState.AbilityState.MengHua.ChargeState.Normal",
        "CharacterState.AbilityState.MengHua.ChargeState.Strong",
        "CharacterState.AbilityState.MengHua.ChargeState.Weak",
        "CharacterState.AbilityState.MengHua.ElementState.Fire",
        "CharacterState.AbilityState.MengHua.ElementState.Ice",
        "CharacterState.AbilityState.MengHua.ElementState.Lightning",
        "CharacterState.AbilityState.MengHua.ForbidGrab", "CharacterState.AbilityState.MengHua.TrueDamage",
        "CharacterState.AbilityState.MoYuan.DespawnPillar", "CharacterState.AbilityState.MoYuan.InitCA",
        "CharacterState.AbilityState.MoYuan.SpawnPillar", "CharacterState.AbilityState.MuXiaoKui.Stand.Async",
        "CharacterState.AbilityState.PengMeng.FinalExecutionJudge",
        "CharacterState.AbilityState.PoJun.Enhanced",
        "CharacterState.AbilityState.PowerMan.Atk.CancelNow", "CharacterState.AbilityState.PowerMan.Atk.Far",
        "CharacterState.AbilityState.PowerMan.Atk.Left", "CharacterState.AbilityState.PowerMan.Atk.Right",
        "CharacterState.AbilityState.PowerMan.Atk.SFM", "CharacterState.AbilityState.PowerMan.Fire",
        "CharacterState.AbilityState.PowerMan.SmallLegWeakPoint", "CharacterState.AbilityState.QinNv.Ice",
        "CharacterState.AbilityState.QinNv.Jumping", "CharacterState.AbilityState.qishu.Du.HasPhantom",
        "CharacterState.AbilityState.qishu.Du.IsPhantom", "CharacterState.AbilityState.qishu.Du.PhantomCharging",
        "CharacterState.AbilityState.RenTuZi.Buff", "CharacterState.AbilityState.RenTuZi.Heal",
        "CharacterState.AbilityState.Scavenger.Ice", "CharacterState.AbilityState.Scavenger.Player.InCombat",
        "CharacterState.AbilityState.ShachiWeapon.RemoteExecutionWindow", "CharacterState.AbilityState.Shield.Broken",
        "CharacterState.AbilityState.Shield.DisableDeflect", "CharacterState.AbilityState.Shield.HasShield",
        "CharacterState.AbilityState.Shield.HasShield.Handle", "CharacterState.AbilityState.Spearman.Guandao.P2",
        "CharacterState.AbilityState.Taunt", "CharacterState.AbilityState.ThrownWeaponTrace",
        "CharacterState.AbilityState.Troop.Blue", "CharacterState.AbilityState.WuLengShuang.GP",
        "CharacterState.AbilityState.WuLengShuang.Success", "CharacterState.AbilityState.YanQianSui.Buff.Blue",
        "CharacterState.AbilityState.YanQianSui.Buff.Red", "CharacterState.AbilityState.YingMei.CantDamageSelf",
        "CharacterState.AbilityState.YingMei.FoolDraw", "CharacterState.AbilityState.YuBi",
        "CharacterState.AbilityState.YuBi.CA02Ready", "CharacterState.AbilityState.YuBi.InfiniteP2",
        "CharacterState.AbilityState.YuBi.P2", "CharacterState.AbilityState.YuBi.SharpenDisabled",
        "CharacterState.AbilityState.YuBi.Stand", "CharacterState.AbilityState.YuCong.Bing",
        "CharacterState.AbilityState.YuCong.HunDun",
        "CharacterState.AbilityState.YuCong.Wuli", "CharacterState.AbilityState.YuDing.CA.Focus",
        "CharacterState.AbilityState.YuDing.CA.MinTime", "CharacterState.AbilityState.YuDing.CA.TargetPreCutState",
        "CharacterState.AbilityState.YuDing.CA.TimeOut", "CharacterState.AbilityState.YuDing.Grab.Kill",
        "CharacterState.AbilityState.YuDing.P2", "CharacterState.AbilityState.ZhanMa.DrawBlood",
        "CharacterState.AbilityState.ZuoShang.Ending",
        "CharacterState.AbilityState.ZuoShang.SwordRise", "CharacterState.AbilityState.ZuoShang.ThrowHouse",
        "CharacterState.AbilityState.ZuoShang.UnlockHealth", "CharacterState.AbilityState.ZuoShangLongTi",
        "CharacterState.AbilityState.ZuoShangLongTi.GhostTrail",
        "CharacterState.AbilityState.ZuoShangLongTi.HasActivatedAnySummon",
        -- (1.9.28) Set by an enemy's behaviour tree itself, no effect behind them (BTService_AddLooseGameplayTags, 186 in the
        -- FModel exports; BTService_AbstractEndure's level, 130): its super armour while a branch runs (GoldMaskMan,
        -- IronMaskMan, HuaShan troops; YanYan, JingYe, MoTian, ZuoShang, GuiChai Yellow/Red, GuWanYue), its blows that
        -- can't be deflected or dodged (MBoss, HuaShan, SpearMan, ZuoShang, DuYan, MoTian), its own deflect stance, its
        -- special interrupt, and a few states its moves check. A copy runs no tree: it flinched where the real one
        -- didn't, and took deflects the real one refuses. Not AI-only tags (AI.*).
        "CharacterState.AbilityState.MBoss.UniqueSkill", "CharacterState.AbilityState.YuDing.CA.CanGrab",
        "CharacterState.AbilityState.Troop.AssignmentFlag", "CharacterState.AbilityState.Troop.ReadyForResurrection",
        "CharacterState.AIState.CanNotDeflect", "CharacterState.AIState.CanNoDodge",
        "CharacterState.AIState.Special.CanSpecialInterrupt", "CharacterState.ReadyToDeflect",
        "CharacterState.Stand.StrongEndure", "CharacterState.Stand.MidEndure", "CharacterState.Stand.FullEndure",
        "CharacterState.Stand.SpecialEndure",
        "CharacterState.Hitreact.Endure.Stand.Abstract.Skill.Heavy", "CharacterState.Hitreact.Endure.Stand.Abstract.Special",
        "CharacterState.Hitreact.Endure.Stand.Abstract.Ultimate",
        "CharacterState.Hitreact.Endure.Stand.Abstract.Ultimate.Heavy",
    }
    -- (Shared by many kinds: looked at on every enemy. The rest only on an enemy whose class name has the state's own name,
    -- or the name it goes by there.)
    fix.ENEMY_STATE_SHARED = { shield = true, common = true, environment = true, troop = true, autogolden = true,
        taunt = true, inspecialperform = true, thrownweapontrace = true, shachiweapon = true }
    fix.ENEMY_STATE_ALIAS = { moyuan = "motian", huoliuxing = "guichai", genv = "femaledoll", qinnv = "femaledoll",
        chilianp2 = "chilian", horsecart = "hookman", fengleijian = "guichai", bombman = "bombman" }
    fix.EST_LOOK_S, fix.EST_PER_LOOK, fix.EST_AGAIN_S, fix.EST_NEAR_CM = 0.25, 4, 5.0, 6000
    local est = { subset = {}, told = {}, queue = {}, qi = 0, listAt = 0, at = 0, want = {}, on = {}, keys = {} }
    local function estKey(i)
        local k = est.keys[i]
        if not k then
            k = { TagName = FName(fix.ENEMY_STATE_TAGS[i]) }
            est.keys[i] = k
        end
        return k
    end
    local function estSubset(actor)
        local addr = actor:GetAddress()
        local okN, fname = pcall(function() return actor:GetFName():ToString() end)
        local s = est.subset[addr]
        if s and s.fname == fname then
            return s.list
        end
        local okC, cn = pcall(function() return actor:GetClass():GetFName():ToString() end)
        local norm = ((okC and type(cn) == "string") and cn or ""):lower():gsub("_", "")
        local list = {}
        for i, t in ipairs(fix.ENEMY_STATE_TAGS) do
            local seg = (t:match("^CharacterState%.AbilityState%.([^%.]+)") or ""):lower()
            local alias = fix.ENEMY_STATE_ALIAS[seg]
            -- (1.9.28: one that isn't any enemy's own state (endure, no deflect, a deflect stance): every enemy's.)
            if seg == "" or fix.ENEMY_STATE_SHARED[seg] or (seg ~= "" and norm:find(seg, 1, true))
                or (alias and norm:find(alias, 1, true)) then
                list[#list + 1] = i
            end
        end
        est.subset[addr] = { fname = okN and fname or nil, list = list }
        return list
    end
    -- (1.9.17: by whichever game runs the enemy: a boss the guest's game runs (handover) told by the guest, its copy on the
    -- host kept so. Each PC tells its own and keeps the other's.)
    local function estHost(now)
        if now < (est.tellAt or 0) then
            return
        end
        est.tellAt = now + fix.EST_LOOK_S
        local p = coop.partners()[1]
        local their = p and p.target
        if not (their and their.X) then
            return
        end
        if now >= est.listAt then
            est.listAt, est.queue, est.qi = now + 1.0, {}, 0
            for name, a in pairs(coop.enemies() or {}) do
                pcall(function()
                    if valid(a) and not game.isDead(a) and runsHere(name, a:GetAddress())
                        and api.distance(a:K2_GetActorLocation(), their) <= fix.EST_NEAR_CM then
                        est.queue[#est.queue + 1] = { name = name, actor = a }
                    end
                end)
            end
        end
        for _ = 1, fix.EST_PER_LOOK do
            est.qi = est.qi + 1
            local e = est.queue[est.qi]
            if not e then
                break
            end
            local asc = valid(e.actor) and ascOf(e.actor) or nil
            if asc then
                local have = {}
                for _, i in ipairs(estSubset(e.actor)) do
                    local ok, n = pcall(function() return asc:GetGameplayTagCount(estKey(i)) end)
                    if ok and type(n) == "number" and n > 0 then
                        have[#have + 1] = tostring(i)
                    end
                end
                local text = #have > 0 and table.concat(have, ",") or "-"
                local t = est.told[e.name]
                if (not t and text ~= "-") or (t and (t.text ~= text or now - t.at >= fix.EST_AGAIN_S)) then
                    est.told[e.name] = { text = text, at = now }
                    coop.sendEvent("EST", e.name .. " " .. text)
                end
            end
        end
    end
    coop.handlers.EST = function(rest)
        local name, list = tostring(rest or ""):match("^(%S+) (%S+)$")
        if not name then
            return
        end
        local want = {}
        for i in list:gmatch("(%d+)") do
            local t = fix.ENEMY_STATE_TAGS[tonumber(i)]
            if t then
                want[t] = true
            end
        end
        est.want[name] = want
    end
    local function estGuest(now)
        if now < (est.keepAt or 0) then
            return
        end
        est.keepAt = now + fix.EST_LOOK_S
        tagLib = valid(tagLib) and tagLib or StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
        if not valid(tagLib) then
            return
        end
        for name, want in pairs(est.want) do
            local a = coop.enemyActor and coop.enemyActor(name) or coop.enemies()[name]
            if valid(a) and runsHere(name, a:GetAddress()) then
                want = {}                       -- (run here now: its own states are its own; ours come off)
            end
            if valid(a) and not game.isDead(a) then
                local addr = a:GetAddress()
                local on = est.on[addr] or {}
                est.on[addr] = on
                for t in pairs(want) do
                    if not on[t] and pcall(function() tagLib:AddLooseGameplayTags(a, container({ t }), false) end) then
                        on[t] = true
                        once("est " .. t, "Copies: " .. name .. "'s state " .. t:gsub("^CharacterState%.AbilityState%.", "")
                            .. " kept on its copy, as the host's has it.")
                    end
                end
                for t in pairs(on) do
                    if not want[t] then
                        pcall(function() tagLib:RemoveLooseGameplayTags(a, container({ t }), false) end)
                        on[t] = nil
                    end
                end
            elseif not valid(a) then
                est.want[name] = nil
            end
        end
    end

    ------------------------------------------------------------------ 17. statuses on copies, and boss passives logged

    -- (1.9.17) A status (game.STATUS_EFFECTS: frozen, electrified, burning, poisoned) on a copy that the game running the
    -- enemy hasn't told (GEON): this player's own blows built it on the copy alone, frozen here and free there. Taken off
    -- after STATUS_GRACE_S. One told is kept till its GEOFF.
    fix.STATUS_GRACE_S = 1.5
    local stat = { told = {}, since = {}, at = 0 }
    do
        local onGEON, onGEOFF = coop.handlers.GEON, coop.handlers.GEOFF
        coop.handlers.GEON = function(rest, ...)
            local name, ge = tostring(rest or ""):match("^(%S+) (%S+)$")
            if name and ge then
                stat.told[name] = stat.told[name] or {}
                stat.told[name][ge] = true
            end
            if onGEON then
                return onGEON(rest, ...)
            end
        end
        coop.handlers.GEOFF = function(rest, ...)
            local name, ge = tostring(rest or ""):match("^(%S+) (%S+)$")
            if name and ge and stat.told[name] then
                stat.told[name][ge] = nil
            end
            if onGEOFF then
                return onGEOFF(rest, ...)
            end
        end
    end
    local function dropCopyStatus(now)
        if now < stat.at or not (game.STATUS_EFFECTS and game.mirrorEffectsOf and game.removeEffectNamed) then
            return
        end
        stat.at = now + 1.0         -- (1.9.18: once a second, not twice)
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local here = pawn:K2_GetActorLocation()
        for name, a in pairs(coop.enemies() or {}) do
            if valid(a) and not game.isDead(a) and not runsHere(name, a:GetAddress()) then
                local near = false
                pcall(function() near = api.distance(a:K2_GetActorLocation(), here) <= 4000 end)
                if near then
                    local has = game.mirrorEffectsOf(a) or {}
                    local told = stat.told[name] or {}
                    for ge in pairs(game.STATUS_EFFECTS) do
                        local key = name .. "|" .. ge
                        if has[ge] and not told[ge] then
                            stat.since[key] = stat.since[key] or now
                            if now - stat.since[key] >= fix.STATUS_GRACE_S then
                                if game.removeEffectNamed(a, ge) > 0 then
                                    once("status " .. ge, "Copies: " .. ge .. " built on a copy here alone (not on the "
                                        .. "other's) taken off, so both screens agree.")
                                end
                                stat.since[key] = nil
                            end
                        else
                            stat.since[key] = nil
                        end
                    end
                end
            end
        end
    end

    -- (1.9.17) A boss's passive abilities that draw what only they draw (MengHua's ice shield, GA_MengHua_IceShield_Passive;
    -- WuWuWu's silk line, GA_WuWuWu_SilkLinkPassive; the afterimages, GA_PhantomPassive_*; shield breaks): whether a copy
    -- runs them by itself the files don't say. Once per boss per session, on both PCs, the ones it has and the ones running.
    local passivesLogged = {}
    local passivesTries = {}
    local passAt = 0
    local function logPassives(now)
        if now < passAt then
            return
        end
        passAt = now + 5.0
        for name, a in pairs(coop.enemies() or {}) do
            -- (1.9.18: a boss by any of the mod's own words for one: never logged on 11-27 though two bosses were fought, the
            -- copies of YouLong's harpooner and GuiChai White weren't bosses to bossfix's look alone.)
            local bossy = valid(a) and (isBoss(a, a:GetAddress()) or (net.hostBosses and net.hostBosses[name])
                or (net.partnerBosses and net.partnerBosses[name]))
            if not passivesLogged[name] and valid(a) and not game.isDead(a) and bossy then
                local asc = ascOf(a)
                if not asc then
                    passivesLogged[name] = true
                    log("Passives of " .. name .. ": its abilities can't be read here.")
                end
                if asc then
                    local has, running = {}, {}
                    pcall(function()
                        asc.ActivatableAbilities.Items:ForEach(function(_, spec)
                            pcall(function()
                                local s = spec:get()
                                local cn = s.Ability:GetClass():GetFName():ToString()
                                if cn:find("Passive", 1, true) then
                                    has[#has + 1] = cn:gsub("_C$", "")
                                    if (tonumber(s.ActiveCount) or 0) > 0 then
                                        running[#running + 1] = cn:gsub("_C$", "")
                                    end
                                end
                            end)
                        end)
                    end)
                    -- (1.9.20: none yet is a body just made (its abilities given a moment on): asked again, three times.)
                    passivesTries[name] = (passivesTries[name] or 0) + 1
                    if #has > 0 or passivesTries[name] >= 3 then
                        passivesLogged[name] = true
                        log(string.format("Passives of %s (%s here): has %d [%s]; running %d [%s].", name,
                            runsHere(name, a:GetAddress()) and "run" or "a copy", #has, table.concat(has, " "), #running,
                            table.concat(running, " ")))
                    end
                end
            end
        end
    end

    ------------------------------------------------------------------ 18. a copy's death, logged (1.9.18)

    -- (1.9.18) "Sometimes when they die I see a big staff, something glitchy out of their bodies" (11-27, marks at 17:47:00
    -- and 17:47:25, each a few seconds after the game's own death was run on a copy for the host's kill). The files can't say
    -- what it is. The first few such deaths each session: the copy's class, how it moved and collided, and the actors on
    -- it (weapons and such) where they are 2 s on, how big, shown or not. coop.lua calls it before the death runs.
    fix.DEATH_LOGS = 6
    fix.deathLogs = 0
    function net.onCopyDeath(actor, name)
        if fix.deathLogs >= fix.DEATH_LOGS or not valid(actor) then
            return
        end
        fix.deathLogs = fix.deathLogs + 1
        local items, list = {}, {}
        pcall(function() actor:GetAttachedActors(list, true, true) end)
        for i = 1, #list do
            pcall(function()
                local a = list[i]:get()
                local c = a:GetClass():GetFName():ToString()
                -- (1.9.20: only the enemy's own: not a player held in its finisher (BP_Renewal_Hun, their weapons), nor
                -- engine objects the list can hand back (WorldSettings, a bare Actor), 11-28.)
                if not (c:find("Hun", 1, true) or c:find("Player", 1, true) or c:find("ShaqiWeapon", 1, true)
                    or c == "WorldSettings" or c == "Actor") then
                    items[#items + 1] = { actor = a, cls = c }
                end
            end)
        end
        local body = actor:K2_GetActorLocation()
        local cn = select(2, pcall(function() return actor:GetClass():GetFName():ToString() end))
        local mode = select(2, pcall(function() return actor.CharacterMovement.MovementMode end))
        local coll = select(2, pcall(function() return actor:GetActorEnableCollision() end))
        local function report()
            local parts = {}
            for _, it in ipairs(items) do
                pcall(function()
                    local l = it.actor:K2_GetActorLocation()
                    local s = it.actor:GetActorScale3D()
                    local hidden = it.actor.bHidden == true
                    parts[#parts + 1] = string.format("%s %.1f m off, scale %.1f%s", it.cls, api.distance(l, body) / 100,
                        s.X or 1, hidden and ", hidden" or "")
                end)
            end
            log(string.format("Copy's death (%s, %s): movement mode %s, collision %s; on it 2 s on: %s.", name, tostring(cn),
                tostring(mode), tostring(coll), #parts > 0 and table.concat(parts, "; ") or "nothing"))
        end
        if game.after then
            game.after(2.0, function() pcall(report) end)
        else
            pcall(report)
        end
    end

    ------------------------------------------------------------------ the tick

    coop.extraTicks.bossfix = function()
        local now = os.clock()
        if now < nextLook then
            return
        end
        nextLook = now + fix.LOOK_S
        if not (fix.on and net.enabled and not net.pvp and not net.arena and coop.linked()) then
            return
        end
        wrapAim()
        local host = coop.isHost()
        local up = net.deadSince == nil
        local aggroNow = host and now >= nextAggro
        if aggroNow then
            nextAggro = now + fix.AGGRO_LOOK_S
        end
        for name, actor in pairs(coop.enemies()) do
            if valid(actor) and not game.isDead(actor) then
                local addr = actor:GetAddress()
                if isBoss(actor, addr) then
                    -- (A guest's copies too: its bar is the host's line, and a blow here that breaks it is told to the
                    -- host, whose boss breaks with it.)
                    if runsHere(name, addr) or not host then
                        watchBar(name, actor, addr, now)
                    end
                    if host and api.scaling and api.scaling.ensureScaled and runsHere(name, addr)
                        and (net.partnerFighting or net.toldFighting) then
                        api.scaling.ensureScaled(actor, addr, name)
                    end
                    if up and (net.partnerFighting or net.toldFighting) then
                        noteShares(name, actor, now)
                    end
                    if aggroNow and up and runsHere(name, addr) then
                        lookAggro(name, actor, now)
                    end
                end
            end
        end
        if next(carry) then
            holdCarry(now)
        end
        if host and now >= nextAggroLog then
            nextAggroLog = now + fix.AGGRO_LOG_S
            logAggro()
        end
        -- (1.9.6) Up again after a death of this player's own: its world's summons of that fight go.
        if fix.wasDown and up then
            clearSummonsSoon("You respawned")
        end
        fix.wasDown = not up
        pcall(watchMasks, now)
        pcall(watchTempWeapon, now)
        pcall(tellStates, now)
        pcall(keepStates, now)
        pcall(lookBreaks, now)
        -- (1.9.17: both PCs: each tells the props and enemy states of what it runs, and keeps the other's.)
        pcall(mpropHost, now)
        pcall(estHost, now)
        pcall(mpropGuest, now)
        pcall(estGuest, now)
        pcall(dropCopyStatus, now)
        pcall(logPassives, now)
        if host and game.bossFightActive and game.bossFightActive() then
            pcall(logTension, now)
        end
        if host then
            takeBack(now)
            tellHeldR(now)
            if now >= nextProp then
                nextProp = now + fix.PROP_LOOK_S
                propsHost(now)
            end
        end
    end

    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        stuck, aggro, shares, carry, takenBack, propTold, propMatch, propLists = {}, {}, {}, {}, {}, {}, {}, {}
        propGoal, maskWatch, hostProps = {}, {}, { at = -1e9, list = {} }
        for id in pairs(mp.mine) do
            dropMine(id)
        end
        mp.told, mp.byId, mp.ids = {}, {}, {}
        brk.seen, brk.quiet = {}, {}
        est.told, est.want, est.on, est.subset, est.queue = {}, {}, {}, {}, {}
        stat.told, stat.since = {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return fix
end
