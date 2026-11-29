-- Host: no heal for an enemy the partner is fighting (1.8.3). The host's game runs the enemies; one the guest fights far
-- from the host has nobody in its fight in the host's world, and the game heals it as one out of combat, and the guest's
-- copy follows ("healed on the host": 43 times in one guest's log, 11-25, eight enemies, the blue HuaShan swordsman 14
-- times). The handover to the guest's game, made for that, never takes one with no spawner's id, and took the others
-- back too soon. So for HOLD_S after a partner's blow on it, with the partner by it, its health doesn't go back up here.
-- Not a boss's (a phase can heal it by its script), not one the guest's game runs (its health is that game's), and a
-- new body under the same id (a respawn) starts afresh.
--
-- And, host and guest, a line in the play log every LOG_S on a boss in a fight near this player: its health, its posture,
-- its hit state and the effects that keep blows off it, for a fight whose openings don't come (Gu Wanyue, 11-25).

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local HOLD_S = 15           -- after the partner's last blow on it
    local NEAR_CM = 3000        -- with the partner this near it
    local LOOK_S = 0.25
    local LOG_S = 5
    local MAX_LOGS = 30

    local heals = { on = true, held = 0 }
    local hitAt, last, told = {}, {}, {}
    local logs, nextLook, nextBossLog = 0, 0, 0

    -- (1.9.1) A partner's blow that landed here for real, its number let go (realhits.lua): a blow all the same.
    function heals.noteHit(name)
        if name then
            hitAt[name] = os.clock()
        end
    end

    local function note(text)
        if logs < MAX_LOGS then
            logs = logs + 1
            log(text)
        end
    end

    local function isBoss(actor)
        local addr = actor:GetAddress()
        return (game.isBoss and game.isBoss(actor, addr)) or (game.bossTwin and game.bossTwin(actor, addr))
    end

    -- (A partner's blow, told: D <enemy> <health> ...)
    -- (1.8.4) And a boss no blow gets through here (Gu Wanyue till her stamina breaks, any boss's invulnerable effect): a
    -- partner's blow takes no health from it either. The guest's copy didn't always have that effect, and the guest's
    -- blows were taken here all the same: she lost health to the guest with her guard full, where alone she takes none.
    -- Its posture still counts, as the game's own counters wear it down; and a finisher is the game's own opening.
    local onD = coop.handlers.D
    local guardTold = {}
    coop.handlers.D = function(rest, from, ...)
        if heals.on and coop.isHost() and type(rest) == "string" then
            local name, amount, posture, lethal, more = rest:match("^(%S+) (%S+)%s*(%S*)%s*(%S*)(.*)$")
            if name and (tonumber(amount) or 0) > 0 then
                hitAt[name] = os.clock()
                local actor = coop.enemies()[name]
                -- (1.9: not in its stagger. Gu Wanyue keeps her invulnerability through hers, and the host's own blows land
                -- then: without this the guest's never did, 11-25.)
                local st = valid(actor) and game.hitStateOf and game.hitStateOf(actor) or ""
                local open = st:find("Break", 1, true) or st:find("Executing", 1, true)
                -- (1.9: off. Her invulnerability effect didn't keep the host's own blows off her outside her staggers either
                -- (each look of the fight: health falling, the effect on): no effect's name says when a boss can be hurt.
                -- Real hits (realhits.lua) let the game say; a number told for a move the figure couldn't play counts.)
                -- (1.9.13) Except one effect that says plainly no damage at all, any enemy (the silk link of DaTouWaWa
                -- WuWuWu: GE_WuWuWu_IgnoreAllDamage). The game lets none of the host's own through then; a number told by
                -- the guest took health all the same. Its posture as told, as above.
                local ignoreAll = lethal ~= "X" and not open and valid(actor) and game.ignoresAllDamage
                    and game.ignoresAllDamage(actor)
                if ignoreAll then
                    heals.guarded = (heals.guarded or 0) + 1
                    if not guardTold[name] then
                        guardTold[name] = true
                        note(name .. ": the other player's blow on it while it has " .. ignoreAll
                            .. " takes no health, as here (told once).")
                    end
                    rest = name .. " 0.0 " .. (posture ~= "" and posture or "0.0") .. " -" .. (more or "")
                elseif heals.blockInvulnerable and lethal ~= "X" and not open and valid(actor) and isBoss(actor)
                    and game.invulnerableNow then
                    local guard = game.invulnerableNow(actor)
                    if guard then
                        heals.guarded = (heals.guarded or 0) + 1
                        if not guardTold[name] then
                            guardTold[name] = true
                            note(name .. ": the other player's blow on it while it has " .. guard
                                .. " takes no health, as here (told once).")
                        end
                        rest = name .. " 0.0 " .. (posture ~= "" and posture or "0.0") .. " -" .. (more or "")
                    end
                end
                -- (1.9.13) YingMei's red shadow (BP_Monster_YingMei_RedSummonSelf): the game moves what it takes onto her
                -- (GE_YingMei_RedShadow_DamageTransfer, SetByCaller.Damage on Health). Whether a partner's blow told as a
                -- number goes that way too, the files don't say: her health before and after the first few, for the log.
                -- (1.9.17) PowerMan's first phase: his guard locked (GE_PowerMan_LockShachi) and opened through his legs
                -- (GA_PowerMan_Phase1_WeaknessPassive, GE_PowerMan_Phase1_BreakHitRedirect/PoiseHitRedirect). What a
                -- partner's blow told as a number does to his guard here, the files can't say: every 10 s, for the log.
                if valid(actor) and os.clock() - (heals.powerLogAt or -1e9) >= 10 then
                    local okC, cn = pcall(function() return actor:GetClass():GetFName():ToString() end)
                    if okC and type(cn) == "string" and cn:find("PowerMan", 1, true) then
                        heals.powerLogAt = os.clock()
                        local before = game.getPosture and game.getPosture(actor)
                        local locked = game.hasEffect and game.hasEffect(actor, "GE_PowerMan_LockShachi") == true
                        local told = posture
                        if game.after then
                            game.after(1.0, function()
                                local after = valid(actor) and game.getPosture and game.getPosture(actor) or nil
                                log(string.format("PowerMan: the other player's blow (guard %s told), his guard here %s -> %s,"
                                    .. " locked: %s.", tostring(told), before and string.format("%.0f", before) or "?",
                                    after and string.format("%.0f", after) or "?", locked and "yes" or "no"))
                            end)
                        end
                    end
                end
                if valid(actor) and (heals.shadowLogs or 0) < 3 then
                    local okC, cn = pcall(function() return actor:GetClass():GetFName():ToString() end)
                    if okC and type(cn) == "string" and cn:find("RedSummonSelf", 1, true) then
                        heals.shadowLogs = (heals.shadowLogs or 0) + 1
                        local function herHealth()
                            for _, e in pairs(coop.enemies()) do
                                local okE, en = pcall(function() return e:GetClass():GetFName():ToString() end)
                                if okE and type(en) == "string" and en:find("YingMei", 1, true)
                                    and not en:find("RedSummonSelf", 1, true) and not game.isDead(e) then
                                    return (game.getHealth(e))
                                end
                            end
                            return nil
                        end
                        local before = herHealth()
                        local amt = amount
                        if game.after then
                            game.after(1.5, function()
                                local after = herHealth()
                                log(string.format("YingMei's red shadow took the other player's blow (%s): YingMei %s -> %s"
                                    .. " (her health should drop if the game passed it on).", tostring(amt),
                                    before and string.format("%.0f", before) or "?", after and string.format("%.0f", after) or "?"))
                            end)
                        end
                    end
                end
            end
        end
        return onD(rest, from, ...)
    end

    local function holdHeals(now)
        local enemies = coop.enemies()
        local t = net.target
        for name, at in pairs(hitAt) do
            local actor = enemies[name]
            if now - at > HOLD_S or not valid(actor) or game.isDead(actor) then
                hitAt[name], last[name] = nil, nil
            elseif not net.guestRuns[name] and not isBoss(actor) then
                local hp, max = game.getHealth(actor)
                local addr = actor:GetAddress()
                local rec = last[name]
                local near = false
                if t and t.X then
                    local ok, d = pcall(function() return api.distance(actor:K2_GetActorLocation(), t) end)
                    near = ok and d ~= nil and d <= NEAR_CM
                end
                if hp and max and max > 0 then
                    if rec and rec.addr == addr and math.abs(rec.max - max) < 1 and hp > rec.hp + 1 and near then
                        game.setHealth(actor, rec.hp)
                        heals.held = heals.held + 1
                        if not told[name] then
                            told[name] = true
                            note(string.format("%s healing (%.0f -> %.0f) while the other player fights it: kept at %.0f.",
                                name, rec.hp, hp, rec.hp))
                        end
                    else
                        last[name] = { addr = addr, hp = hp, max = max }
                    end
                end
            end
        end
    end

    local function bossLog()
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local here = pawn:K2_GetActorLocation()
        for name, actor in pairs(coop.enemies()) do
            if valid(actor) and not game.isDead(actor) and isBoss(actor) then
                local ok, d = pcall(function() return api.distance(actor:K2_GetActorLocation(), here) end)
                if ok and d and d <= 4000 then
                    local hp, max = game.getHealth(actor)
                    local p = game.getPosture and game.getPosture(actor)
                    local pm = game.postureMax and game.postureMax(actor)
                    local st = game.hitStateOf and game.hitStateOf(actor) or "-"
                    local guards = {}
                    for ge in pairs(game.mirrorEffectsOf and game.mirrorEffectsOf(actor) or {}) do
                        guards[#guards + 1] = ge
                    end
                    table.sort(guards)
                    log(string.format("Boss now %s: health %.0f of %.0f, posture %s of %s, state %s, guards %s.", name,
                        hp or -1, max or -1, p and string.format("%.0f", p) or "?", pm and string.format("%.0f", pm) or "?",
                        tostring(st):gsub("CharacterState%.Hitreact%.", ""), #guards > 0 and table.concat(guards, " ") or "none"))
                end
            end
        end
    end

    coop.extraTicks.heals = function()
        local now = os.clock()
        if now < nextLook then
            return
        end
        nextLook = now + LOOK_S
        if not (heals.on and net.enabled and not net.pvp and not net.arena and coop.linked()) then
            return
        end
        if coop.isHost() then
            holdHeals(now)
        end
        if now >= nextBossLog and (net.partnerFighting or net.toldFighting) then
            nextBossLog = now + LOG_S
            bossLog()
        end
    end

    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        hitAt, last, told = {}, {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return heals
end
