-- (1.9.22) A boss's real blows on the partner's figure reach the partner.
--
-- The host's game runs the boss; the guest fights a copy of it, whose blows are only as good as the moves it can run
-- (11-28 02:32, YanQianSui: 8 of 32 for real on the guest's copy, the rest animations alone that hurt no one). In the
-- host's world the real boss swings at the guest's figure all the same, but that figure is kept out of every blow
-- (GE_PBZLieInvulnerable: CharacterState.Stand.Invulnerable.Lie), so the host's game had no blow on the guest to give.
--
-- So while a boss this game runs fights by the partner's figure, the figure takes the game's blows: its shield off, its
-- health floored (Health_Min) and filled again after each blow. Each blow it takes (its health's drop, weighed by the
-- game with the partner's own defence: realhits.lua's ST carries their Resistance_* and Taken*Multiplier_*) goes to
-- the partner with the hit state it gave the figure:
--     FH <enemy> <health> <hit state|-> <its move here|->
-- The partner's game takes it unless this game's copy of that enemy ran that move for real (its own blows land there,
-- by the game), a real blow has just landed there anyway, or the partner is out of its reach right then: dodging or
-- otherwise invulnerable (CharacterState.Stand.Invulnerable.*), or deflecting (CharacterState.ReadyToDeflect). Taken: the
-- health off, the same hit state on them (game.staggerSelf), and a killing blow is the game's own kill (GE_Kill).
-- Host to guest, two players; not in PvP, a match or a party. figurehits.on = false turns it off.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local fh = { on = true, LOOK_S = 0.5, FIGHT_CM = 2500, FROM_CM = 1200, NEAR_CM = 3000, REAL_HIT_S = 0.35,
        SUMMARY_S = 30, HOLD_S = 0.3, REAL_BEFORE_S = 0.6, LATE_S = 1.5, queue = {}, recent = {} }
    fh.sent, fh.came, fh.landed, fh.dodged, fh.parried, fh.copyRan, fh.justHit, fh.far = 0, 0, 0, 0, 0, 0, 0, 0
    local open = { on = false, ghost = nil, boss = nil, hp = nil, lookAt = 0 }
    local said = {}
    local summaryAt, summarySig = 0, ""
    local INVULN = { TagName = nil }
    local DEFLECT = { TagName = nil }
    local own = { state = nil, hitAt = -1e9, mineAt = -1e9 }

    local function once(key, text)
        if not said[key] then
            said[key] = true
            log(text)
        end
    end

    local function active()
        return fh.on and net.enabled and coop.linked() and not net.pvp and not net.arena and not net.party
    end

    local function ascOf(actor)
        local asc = nil
        pcall(function()
            asc = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
                :GetAbilitySystemComponent(actor)
        end)
        return valid(asc) and asc or nil
    end

    local function hasTag(actor, key, name)
        if key.TagName == nil then
            key.TagName = FName(name)
        end
        local asc = ascOf(actor)
        if not asc then
            return false
        end
        local ok, n = pcall(function() return asc:GetGameplayTagCount(key) end)
        return ok and type(n) == "number" and n > 0
    end

    local function where(actor)
        local ok, l = pcall(function() return actor:K2_GetActorLocation() end)
        return ok and l or nil
    end

    local function gap(a, b)
        return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
    end

    ------------------------------------------------------------------ host: the figure in the boss's reach

    local function theFigure()
        for _, p in ipairs(coop.partners()) do
            if valid(p.ghost) and not p.ghostHidden then
                return p.ghost
            end
            return nil
        end
        return nil
    end

    -- (1.9.29) Its fight on: a bar up for it here (this game's fight, or the one shown for the partner's), and not still in
    -- its before-the-fight state (GE_BossInvulnerableBeforeCombat: CharacterState.Unselectable.Force.Protection, perception
    -- off). 11-28 17:14: the figure opened by YouLong before any fight, standing 24 m off by the bell, and he came out to it
    -- and hit both players there.
    local function inFight(actor)
        if not (game.bossAt and game.bossAt(actor:GetAddress(), actor)) then
            return false
        end
        local has = game.mirrorEffectsOf and game.mirrorEffectsOf(actor) or {}
        return not has.GE_BossInvulnerableBeforeCombat
    end

    -- A boss this game runs, alive, in its fight, by the figure: its name, or nil.
    local function bossBy(figureAt)
        local best, bestD = nil, fh.FIGHT_CM
        for name, actor in pairs(coop.enemies() or {}) do
            if not net.guestRuns[name] and valid(actor) and game.isBoss and game.isBoss(actor)
                and not (game.isDead and game.isDead(actor)) and inFight(actor) then
                local l = where(actor)
                local d = l and gap(l, figureAt)
                if d and d < bestD then
                    best, bestD = name, d
                end
            end
        end
        return best
    end

    -- (1.9.30) Why no boss opens the figure, the nearest boss within FIGHT_CM of it being there: said once a minute (11-28
    -- 17:47-18:34, no blow came to the guest in 47 minutes of fights and the host's log wasn't at hand).
    local whyAt, whySaid = 0, nil
    local function sayWhyShut(figureAt, now)
        if now < whyAt then
            return
        end
        local best, bestD, why = nil, fh.FIGHT_CM, nil
        for name, actor in pairs(coop.enemies() or {}) do
            if valid(actor) and game.isBoss and game.isBoss(actor) and not (game.isDead and game.isDead(actor)) then
                local l = where(actor)
                local d = l and gap(l, figureAt)
                if d and d < bestD then
                    best, bestD = name, d
                    if net.guestRuns[name] then
                        why = "the other game runs it (its own blows land there)"
                    elseif not (game.bossAt and game.bossAt(actor:GetAddress(), actor)) then
                        why = "no fight bar up for it here"
                    else
                        why = "still before its fight (GE_BossInvulnerableBeforeCombat)"
                    end
                end
            end
        end
        if best and (why ~= whySaid or now >= whyAt) then
            whySaid, whyAt = why, now + 60
            log(string.format("Your partner's figure stays out of %s's blows here (%.0f m off): %s.", best, bestD / 100, why))
        end
    end

    -- The enemy this game runs nearest the figure, within FROM_CM: whose blow it was.
    local function blowFrom(figureAt)
        local best, bestD = nil, fh.FROM_CM
        for name, actor in pairs(coop.enemies() or {}) do
            if not net.guestRuns[name] and valid(actor) and not (game.isDead and game.isDead(actor)) then
                local l = where(actor)
                local d = l and gap(l, figureAt)
                if d and d < bestD then
                    best, bestD = name, d
                end
            end
        end
        return best
    end

    local function shut(why)
        if open.on and valid(open.ghost) then
            game.shieldGhost(open.ghost, true)
            log("Your partner's figure is out of the blows here again (" .. why .. ").")
        end
        open.on, open.ghost, open.boss, open.hp = false, nil, nil, nil
    end

    local function hostTick(now)
        local ghost = theFigure()
        if not valid(ghost) then
            if open.on then
                open.on, open.ghost, open.hp = false, nil, nil      -- (gone or hidden: a new one comes shielded)
            end
            return
        end
        if open.on and open.ghost ~= ghost then
            open.on, open.hp = false, nil
        end
        if now >= open.lookAt then
            open.lookAt = now + fh.LOOK_S
            local at = where(ghost)
            local boss = at and bossBy(at) or nil
            if boss and not open.on then
                game.shieldGhost(ghost, false)
                game.setMinHealth(ghost, 1)
                local hp, max = game.getHealth(ghost)
                if max and max > 0 then
                    game.setHealth(ghost, max)
                end
                open.on, open.ghost, open.boss, open.hp = true, ghost, boss, max
                log("Your partner's figure takes " .. boss .. "'s real blows here now: each goes to them.")
            elseif not boss and open.on then
                shut("no boss of this game's by it")
            elseif boss then
                open.boss = boss
            elseif at then
                sayWhyShut(at, now)
            end
        end
        if not open.on then
            return
        end
        local hp, max = game.getHealth(ghost)
        if not (hp and max and max > 0) then
            return
        end
        if open.hp and hp < open.hp - 0.5 then
            local drop = open.hp - hp
            local at = where(ghost)
            local from = at and blowFrom(at) or nil
            -- (Not one this player may have dealt: swinging lately, nearer the figure than that enemy. Whether a player's
            -- blow can touch the figure at all, nothing here says; never sent as the boss's.)
            local _, me = api.getPlayer1()
            local mine = false
            if from and game.localMoveRecent and game.localMoveRecent(0.6) and valid(me) then
                local ml, el = where(me), where(coop.enemyActor(from))
                mine = ml ~= nil and el ~= nil and gap(ml, at) < gap(el, at)
            end
            if from and not mine then
                local tag = game.hitStateOf and game.hitStateOf(ghost) or nil
                if not (tag and tag:lower():find("hitreact", 1, true)) then
                    tag = "-"
                end
                coop.sendEvent("FH", from, string.format("%.0f", drop), tag, "-")
                fh.sent = fh.sent + 1
                fh.lastFrom, fh.lastAmount = from, drop
            elseif mine then
                fh.mineSkipped = (fh.mineSkipped or 0) + 1
                once("mine", "A drop on your partner's figure as you swung by it: not sent as an enemy's blow (told once).")
            end
            game.setHealth(ghost, max)          -- (filled again at once: its floor is 1, and a blow after needs room)
            hp = max
        end
        open.hp = hp
    end

    ------------------------------------------------------------------ guest: the blow comes here

    -- A real blow landed on this player here (its hit state turned to a reaction): not one of ours.
    -- The blow taken here: its health off, its hit state on this player, a killing one the game's own death.
    local function takeBlow(pawn, b, now)
        local hp, max = game.getHealth(pawn)
        if not (hp and hp > 0) or (game.isDead and game.isDead(pawn)) then
            return
        end
        local amount = b.amount
        if max and max > 0 then
            amount = math.min(amount, max)
        end
        fh.landed = fh.landed + 1
        own.mineAt = now
        if amount >= hp then
            log(string.format("The host's %s's blow on your figure there (%.0f) was a killing one: the game's own death here.", b.name, amount))
            if not (game.applyKill and game.applyKill(pawn)) then
                game.setHealth(pawn, 0)
            end
            return
        end
        game.setHealth(pawn, hp - amount)
        if b.tag and b.tag ~= "-" and b.tag:match("^[%w%.]+$") and game.staggerSelf then
            game.staggerSelf(pawn, b.tag)
        end
        once("landed", string.format("The host's %s's real blow on your figure there landed here: %.0f health%s (told once).",
            b.name, amount, (b.tag and b.tag ~= "-") and (", " .. b.tag) or ""))
    end

    local function guestTick(now)
        local _, pawn = api.getPlayer1()
        if not valid(pawn) or not game.hitStateOf then
            return
        end
        local st = game.hitStateOf(pawn)
        local reacting = st ~= nil and st:lower():find("hitreact", 1, true) ~= nil
        if st ~= own.state then
            if reacting and now - own.mineAt > 0.15 then
                own.hitAt = now
            end
            own.state = st
        end
        -- (1.9.30) Or its health dropped here while in a hit reaction, by a blow of this game's own (not one taken from the
        -- host's line, own.mineAt): in a combo the reaction stays the same from the first blow on, so only that first one
        -- counted, and the host's word of blows 2-5 of YouLong's critical art (GA_YouLong_CA_01, four sweeps and a water
        -- bolt) would have been taken on top of the copy's own.
        local hpNow = game.getHealth(pawn)
        if hpNow and own.hp and hpNow < own.hp - 0.5 and reacting and now - own.mineAt > 0.15 then
            own.hitAt = now
            fh.ownDrops = (fh.ownDrops or 0) + 1
        end
        -- (1.9.31) A blow of its own landing here within LATE_S after a host's word of a blow was dropped: that word was
        -- the same blow, seen later here (counted, so the log says how far behind the copy runs; once each).
        if own.hitAt == now and #fh.recent > 0 then
            for _, r in ipairs(fh.recent) do
                if now - r.at <= fh.LATE_S then
                    fh.ownLate = (fh.ownLate or 0) + 1
                    fh.lateSum = (fh.lateSum or 0) + (now - r.at)
                end
            end
            fh.recent = {}
        end
        -- (1.9.25) Each blow held HOLD_S, then taken unless a real one landed here meanwhile (or just before it came).
        local i = 1
        while i <= #fh.queue do
            local b = fh.queue[i]
            if now >= b.takeAt then
                table.remove(fh.queue, i)
                if own.hitAt >= b.at - fh.REAL_BEFORE_S then
                    fh.justHit = fh.justHit + 1
                    if b.copyRan then
                        fh.copyHit = (fh.copyHit or 0) + 1
                    end
                else
                    if b.copyRan then
                        fh.copyMissed = (fh.copyMissed or 0) + 1
                        once("missed", "A blow of the host's " .. b.name .. " on your figure there: its copy here ran that move,"
                            .. " but no blow of it landed on you, so the host's came (told once).")
                    end
                    takeBlow(pawn, b, now)
                end
            else
                i = i + 1
            end
        end
        own.hp = game.getHealth(pawn)      -- (after the blows taken here: their drop isn't one of this game's own)
    end

    coop.handlers.FH = function(rest)
        if coop.isHost() or not active() then
            return
        end
        local name, amount, tag = tostring(rest or ""):match("^(%S+) (%S+) (%S+)")
        amount = tonumber(amount)
        if not (name and amount and amount == amount and amount > 0 and amount < 1e7) then
            return
        end
        fh.came = fh.came + 1
        local _, pawn = api.getPlayer1()
        if not valid(pawn) or (game.isDead and game.isDead(pawn)) or (game.inCutscene and game.inCutscene()) then
            return
        end
        if net.mine and net.mine[name] then
            return                              -- (this game runs it now: its blows are this game's)
        end
        local now = os.clock()
        local copy = coop.enemyActor(name)
        local me, it = where(pawn), valid(copy) and where(copy) or nil
        if not (me and it) or gap(me, it) > fh.NEAR_CM then
            fh.far = fh.far + 1
            once("far", "A blow of the host's " .. name .. " on your figure there: its copy isn't by you here, not taken (told once).")
            return
        end
        -- (1.9.31) This player's own screen decides. A move its copy here runs for real has its own blows here (the game's,
        -- in the move's timeline): they land or miss as this player sees them, and the host's word of the same blow on the
        -- figure there is dropped. 1.9.25 took that word when the copy's swing missed (37 of 43 lost 11-28 04:16), and so
        -- the guest died to blows they never saw land: 11-28 22:32, four of four from moves the copy ran, 0 of its swings
        -- touching them, a 1822 killing blow while they stood with no hit on them, the copy 1 m off in its critical art.
        -- The figure there is where this player was a moment before (one way of the link, more through Steam's relay), so
        -- a step or a dodge made in time here was hit there. Taken only for a move the copy here plays as its animation
        -- alone (seen, with no blows of its own); dropped as well when the copy here is in no move at all (nothing seen).
        local rec = api.puppets and api.puppets.lastMove and api.puppets.lastMove[name]
        local seen = rec ~= nil and now - rec.at <= (rec.left or 1) + 0.5
        local copyRan = seen and rec.real == true
        if copyRan then
            fh.copyRan = fh.copyRan + 1
            fh.ownScreen = (fh.ownScreen or 0) + 1
            local d = gap(me, it)
            fh.ownDist = (fh.ownDist or 0) + d
            fh.recent[#fh.recent + 1] = { at = now }
            if #fh.recent > 16 then
                table.remove(fh.recent, 1)
            end
            once("own", string.format("A blow of the host's %s on your figure there: its copy here ran that move (%.1f s into it,"
                .. " %.0f m from you), so your own screen decides, not taken (told once).", name, now - rec.at, d / 100))
            return
        end
        if not seen then
            fh.unseen = (fh.unseen or 0) + 1
            once("unseen", "A blow of the host's " .. name .. " on your figure there: its copy here was in no move at all"
                .. " (nothing to see), not taken (told once).")
            return
        end
        if hasTag(pawn, INVULN, "CharacterState.Stand.Invulnerable") then
            fh.dodged = fh.dodged + 1
            once("dodged", "A blow of the host's " .. name .. " on your figure there: you were out of reach here"
                .. " (dodging, or otherwise invulnerable), not taken (told once).")
            return
        end
        if hasTag(pawn, DEFLECT, "CharacterState.ReadyToDeflect") then
            fh.parried = fh.parried + 1
            once("parried", "A blow of the host's " .. name .. " on your figure there: you were deflecting here, not taken (told once).")
            return
        end
        if #fh.queue < 16 then
            fh.queue[#fh.queue + 1] = { name = name, amount = amount, tag = tag, at = now, takeAt = now + fh.HOLD_S,
                copyRan = copyRan }
        end
    end

    ------------------------------------------------------------------ the tick

    coop.extraTicks.figurehits = function()
        if not active() then
            if open.on then
                shut("co-op paused")
            end
            return
        end
        local now = os.clock()
        if coop.isHost() then
            pcall(hostTick, now)
        else
            pcall(guestTick, now)
        end
        if now >= summaryAt then
            summaryAt = now + fh.SUMMARY_S
            local sig = fh.sent .. "/" .. fh.came .. "/" .. fh.landed
            if sig ~= summarySig and (fh.sent > 0 or fh.came > 0) then
                summarySig = sig
                if coop.isHost() then
                    log(string.format("Blows on your partner's figure sent to them: %d (the last from %s, %.0f).",
                        fh.sent, tostring(fh.lastFrom), fh.lastAmount or 0))
                else
                    -- (1.9.31) And the ones your own screen decided: how far your copy was, how many of its own swings
                    -- landed after the word came, and how long after.
                    local own_ = fh.ownScreen or 0
                    log(string.format("Blows of the host's enemies on your figure there: %d came, %d landed here (moves your copy"
                        .. " played as animations), %d dodged here, %d deflected here, %d with a real blow here at the time, %d"
                        .. " with no copy by you, %d with your copy in no move; %d your own screen decided (your copy ran that"
                        .. " move, on average %.0f m from you; %d of its own swings landed on you after the word, %.2f s after"
                        .. " on average).", fh.came, fh.landed, fh.dodged, fh.parried, fh.justHit, fh.far, fh.unseen or 0,
                        own_, own_ > 0 and (fh.ownDist or 0) / own_ / 100 or 0, fh.ownLate or 0,
                        (fh.ownLate or 0) > 0 and (fh.lateSum or 0) / fh.ownLate or 0))
                end
            end
        end
    end

    return fh
end
