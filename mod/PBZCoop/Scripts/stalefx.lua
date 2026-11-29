-- (1.9.30) A boss's effect left on past its time, on the PC that runs it.
--
-- 1. A dive held for good. YouLong's dive (GE_Dive: CharacterState.Invisible, Unselectable.Combat.Underwater,
--    Stand.Invulnerable.Underwater, IgnoreAllHits) is put on by his fight logic alone (BTService_GameplayEffect in
--    BT_YouLong_AutoCombo_Drive_KeepAway and _Jump_02) and taken off only by his moves out of the water
--    (GA_YouLong_Skill_02_JumpOut, SpecialAttack_01_Front, SpecialAttack_03, AquaKiller Skill_04_01/_02) or by that
--    branch's end. The branch under water is a few seconds (MoveAwayFromTarget 1.5-2 s, MoveCircularStrafe 3-6 s, the way
--    to its target) and then one of those moves: dives of 5-10 s on 11-28. Across a change of hands his AI was stopped and
--    started again mid-dive, and the dive stayed: 30 s at 18:08, 72 s at 18:11 (his health frozen, the guest killed from
--    under water), then kept by his body through the respawns. Held DIVE_MAX_S: he comes out by his own JumpOut (it takes
--    the dive off and shows him, as the game does); if that won't start or the dive is still on SURFACE_WAIT_S later, the
--    dive comes off and his body is shown.
-- 2. A low-health finisher window copied from the other world on a boss back at full health (GE_CanLowHealthExecute_XueDiZi
--    on YouLong at 195840 of 195840, 18:20 on): taken off once it stands at WINDOW_FULL of its health. Only one the mirror
--    put on (pbz game.copiedOn): one of this game's own is its game's.
-- 3. (1.9.33) A move's super armour kept with no move running (lookEndure).
-- 4. (1.9.34) The game's before-the-fight protection on a boss in a fight, on a copy too (lookBefore): no lock-on.
-- What it takes off is told to the other PC by the usual GEOFF. stalefx.on = false turns it off.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local fx = { on = true, LOOK_S = 0.5, DIVE_MAX_S = 25.0, SURFACE_WAIT_S = 3.0, WINDOW_FULL = 0.95,
        surfaced = 0, cleared = 0, windows = 0 }
    fx.SURFACE = {
        YouLong = "/PBZCombatAsset/ActorData/Mobs/056_YouLong/Ability/Abilities/GA_YouLong_Skill_02_JumpOut.GA_YouLong_Skill_02_JumpOut_C",
    }
    fx.LOW_WINDOWS = { "GE_CanLowHealthExecute", "GE_CanLowHealthExecute_XueDiZi", "GE_CanWeakExecuteUnderHealthPercent" }

    local lookAt = 0
    local dive = {}             -- enemy name -> { addr, since, tried, nextAt }

    local function active()
        return fx.on and net.enabled and coop.linked() and not net.pvp and not net.arena
    end

    local function runsHere(name)
        if coop.isHost() then
            return not net.guestRuns[name]
        end
        return net.mine ~= nil and net.mine[name] == true
    end

    local function classOf(actor)
        local ok, n = pcall(function() return actor:GetClass():GetFName():ToString() end)
        return ok and n or ""
    end

    local function surfaceMove(actor)
        local cn = classOf(actor)
        for word, path in pairs(fx.SURFACE) do
            if cn:find(word, 1, true) then
                return path
            end
        end
        return nil
    end

    local function show(actor)
        pcall(function() actor:SetActorHiddenInGame(false) end)
        pcall(function()
            local mesh = actor.Mesh
            if mesh and mesh:IsValid() then
                mesh:SetVisibility(true, false)
                mesh:SetHiddenInGame(false, false)
            end
        end)
    end

    local function lookDive(name, actor, has, now)
        local addr = actor:GetAddress()
        if not has.GE_Dive then
            dive[name] = nil
            return
        end
        local d = dive[name]
        if not d or d.addr ~= addr then
            d = { addr = addr, since = now, tried = false, nextAt = 0 }
            dive[name] = d
        end
        local held = now - d.since
        if held < fx.DIVE_MAX_S or now < d.nextAt then
            return
        end
        local path = not d.tried and surfaceMove(actor) or nil
        if path then
            d.tried, d.nextAt = true, now + fx.SURFACE_WAIT_S
            if game.playAbility(actor, path) then
                fx.surfaced = fx.surfaced + 1
                log(string.format("%s held its dive %.0f s (its own turn under water is a few seconds): brought up by its own %s.",
                    name, held, path:match("%.([%w_]+)_C$") or path))
                return
            end
            log(string.format("%s held its dive %.0f s: its move out of the water wouldn't start (%s).", name, held,
                tostring(game.playWhy)))
        end
        -- (No move of its own for it, refused, or the dive still on after it: the dive off by hand, its body shown.)
        if (game.removeEffectNamed(actor, "GE_Dive") or 0) > 0 then
            show(actor)
            fx.cleared = fx.cleared + 1
            log(string.format("%s held its dive %.0f s: the dive taken off and its body shown here.", name, held))
        end
        d.since, d.tried, d.nextAt = now, false, now + 10
    end

    -- (1.9.33) A move's super armour left on with no move running. GE_Endure_Ultimate_Temporary(_CanBreak)
    -- (Prototypes/GameplayEffects/Endure): Shachi_Min overridden to 1 (the guard bar can't reach 0, so no break and no weak
    -- state), physical damage taken x0.2, Hitreact.Endure.Stand.Ultimate. A boss's moves put it on for their run: DuYan's by
    -- their LGAAction_AbstractEndure (Abstract.Skill.Heavy, Abstract.Ultimate.Heavy... in every attack of his), others by
    -- their timelines (77 enemy moves). 11-28 23:53-00:00, DuYan (the arrow man): once it came on it never went until he
    -- reset, minutes at a time, his yellow bar emptied to 66 and never broke, "no weak state". So on the PC that runs a
    -- boss: on it ENDURE_IDLE_S with no move of its own running, it comes off (its next move puts it back as the game does).
    fx.ENDURE = { GE_Endure_Ultimate_Temporary = true, GE_Endure_Ultimate_Temporary_CanBreak = true }
    fx.ENDURE_IDLE_S = 2.0
    local idleSince = {}        -- enemy name -> when it was first seen with the armour and no move
    local function notMove(path)
        return path:find("Passive", 1, true) ~= nil or path:find("/ActorData/Players/", 1, true) ~= nil
    end
    local function lookEndure(name, actor, has, now)
        local on = nil
        for ge in pairs(fx.ENDURE) do
            if has[ge] then
                on = ge
            end
        end
        if not on then
            idleSince[name] = nil
            return
        end
        local moving = game.activeAbility and game.activeAbility(actor, notMove) ~= nil
        if moving then
            idleSince[name] = nil
            return
        end
        idleSince[name] = idleSince[name] or now
        if now - idleSince[name] < fx.ENDURE_IDLE_S then
            return
        end
        idleSince[name] = nil
        local n = 0
        for ge in pairs(fx.ENDURE) do
            n = n + ((has[ge] and game.removeEffectNamed(actor, ge)) or 0)
        end
        if n > 0 then
            fx.endureCleared = (fx.endureCleared or 0) + 1
            if fx.endureCleared <= 3 or fx.endureCleared % 20 == 0 then
                log(string.format("%s kept a move's super armour (%s: guard bar held at 1, blows at a fifth) with no move"
                    .. " running for %.0f s: taken off (%d so far).", name, on, fx.ENDURE_IDLE_S, fx.endureCleared))
            end
        end
    end

    -- (1.9.34) The game's before-the-fight protection on a boss whose fight is on: on either PC, the real one or a copy.
    -- GE_BossInvulnerableBeforeCombat (Prototypes/GameplayEffects/AI, Infinite, no ongoing requirement) grants
    -- CharacterState.Unselectable.Force.Protection and the AI.Perception.Ignore* senses; the lock-on
    -- (PBZ_TargetingHandler_CombatLock, PBZ_LockTargetValidator_CombatDefault) takes no target with CharacterState.Unselectable.
    -- In the game it is put on and taken off by AIScript_BossInvulnerableBeforeCombat, which 36 AI configs hold (normal
    -- enemies, MBoss); a boss without it (DuYan's AIConfig_DuYan_Boss has none) has nothing in its own game to take it off.
    -- 11-29 00:25-00:31 DuYan's copy on the guest carried it through every fight after a death and respawn (00:25:02-00:26:34,
    -- 00:28:35-00:29:46, and the guest's own fight 00:31:21): no lock-on there; the host's figure hits came all along, so his
    -- real boss had it off. So: on a boss with a fight on here (game.bossAt: this game's own or the one shown for the
    -- partner's) for BEFORE_HELD_S, it comes off; the mirror never puts it back while the fight is on (pbz addEffectNamed).
    -- Before a fight it is left as the game has it (a reset boss can't be touched).
    -- (1.9.35) 1.9.34's look never took it off once (11-29 00:49 and 02:03, both 1.9.34: no line in either), while it stood
    -- through whole fights: ShuangYue 01:23-01:26 and NvJianKe 02:15-02:16 (fights of the guest's own), JianOu 02:23, and on
    -- normal enemies (YiZhe1, the HuaShan troops of JianOu's arena, EMei troops: 60 copied on, "0 taken off"). It asked for a
    -- boss with a fight bar the mod tracks (game.bossAt) only. The script that gives it is in 36 AI configs, bosses' and
    -- elite troops' (HuaShan JianOu/CaoOu/troops, EMei, WanJun JinGua, MBoss, dolls, thugs): every enemy can carry it. So now
    -- any enemy near this player (and every boss body with a bar here), the real one or a copy, loses it once it is plainly in
    -- a fight (game.beforeFightOn: a bar here, the partner's fight with it, its health down, a move of its own running, or a
    -- move of the other game's for it in the last MOVE_RECENT_S), never while either player watches a scene, never for a
    -- story pose (a scene's or a formation's loop: INTRO_WORDS). And never put back on one in a fight (pbz addEffectNamed).
    fx.BEFORE = "GE_BossInvulnerableBeforeCombat"
    fx.BEFORE_HELD_S = 1.0
    fx.BEFORE_NEAR_CM = 5000
    fx.MOVE_RECENT_S = 4.0
    fx.LEFT_SAY_S, fx.LEFT_SAY_MAX, fx.LEFT_NEAR_CM = 10.0, 8, 2000
    fx.INTRO_WORDS = { "Story", "Intro", "Appear", "Talk", "Subtitle", "Sequence", "Debut", "Enter", "Born", "Spawn", "Idle",
        "Loop", "Control", "Show" }
    local beforeSince = {}      -- body address -> { name, at }
    local beforeSaid = {}       -- body address .. name .. run/copy -> true (told once a body, run here or copied)
    local leftSince, leftSaid = {}, {}
    local function storyStep(s)
        for _, w in ipairs(fx.INTRO_WORDS) do
            if s:find(w, 1, true) then
                return true
            end
        end
        return false
    end
    local function notAttack(path)
        return notMove(path) or storyStep(path)
    end
    function fx.scene()
        return (game.inCutscene and game.inCutscene()) or (net.target ~= nil and net.target.Cine == true)
    end
    -- Why this enemy is in a fight now, or nil (then it is left as the game has it).
    function game.beforeFightOn(actor, name)
        if not valid(actor) or fx.scene() then
            return nil
        end
        local addr = actor:GetAddress()
        if game.bossAt and game.bossAt(addr, actor) then
            return "a fight bar for it here"
        end
        if name and net.partnerBosses and net.partnerBosses[name] then
            return "the partner's fight with it"
        end
        local hp, most = nil, nil
        if game.getHealth then
            hp, most = game.getHealth(actor)
        end
        if hp and most and most > 0 and hp > 0 and hp < most * 0.98 then
            return "its health down"
        end
        if game.activeAbility and game.activeAbility(actor, notAttack) ~= nil then
            return "a move of its own running"
        end
        local lm = name and api.puppets and api.puppets.lastMove and api.puppets.lastMove[name]
        if lm and lm.at and os.clock() - lm.at < fx.MOVE_RECENT_S and not storyStep(lm.anim or "") then
            return "a move of the other game's for it"
        end
        return nil
    end
    local function lookBefore(name, actor, has, now, runs, near)
        local addr = actor:GetAddress()
        if not has[fx.BEFORE] then
            beforeSince[addr], leftSince[addr] = nil, nil
            return
        end
        local why = game.beforeFightOn(actor, name)
        if not why then
            beforeSince[addr] = nil
            -- (Left on, near this player, for LEFT_SAY_S: said, a few times a session, so a log says why it stood.)
            if near and near <= fx.LEFT_NEAR_CM and not fx.scene() then
                leftSince[addr] = leftSince[addr] or now
                if now - leftSince[addr] >= fx.LEFT_SAY_S and not leftSaid[name] and (fx.leftSaid or 0) < fx.LEFT_SAY_MAX then
                    leftSaid[name] = true
                    fx.leftSaid = (fx.leftSaid or 0) + 1
                    log(string.format("%s (%s, %s, %.0f m from you) keeps the game's before-the-fight protection (unselectable):"
                        .. " no fight seen for it here (no bar, health full, no move), left as the game has it.", name,
                        classOf(actor), runs and "run here" or "a copy here", near / 100))
                end
            else
                leftSince[addr] = nil
            end
            return
        end
        leftSince[addr] = nil
        local s = beforeSince[addr]
        if not s or s.name ~= name then
            s = { name = name, at = now }
            beforeSince[addr] = s
        end
        if now - s.at < fx.BEFORE_HELD_S then
            return
        end
        local copied = game.copiedOn and game.copiedOn(actor)
        local wasCopied = copied ~= nil and copied[fx.BEFORE] == true
        beforeSince[addr] = nil
        if (game.removeEffectNamed(actor, fx.BEFORE) or 0) > 0 then
            fx.beforeCleared = (fx.beforeCleared or 0) + 1
            local key = tostring(addr) .. name .. (runs and "|run" or "|copy")
            if not beforeSaid[key] or fx.beforeCleared % 20 == 0 then
                beforeSaid[key] = true
                log(string.format("%s had the game's before-the-fight protection (%s: unselectable, no lock-on) in a fight"
                    .. " here (%s; %s, %s): taken off (%d so far).", name, fx.BEFORE, why, runs and "run here" or "a copy here",
                    wasCopied and "copied from the other game" or "not copied: its own body's", fx.beforeCleared))
            end
        end
    end
    local nextLook = {}         -- body address -> when it's looked at again (bosses each LOOK_S, others each 1 s)
    local function myLoc()
        local loc = nil
        pcall(function()
            local _, pawn = api.getPlayer1()
            if valid(pawn) then
                loc = pawn:K2_GetActorLocation()
            end
        end)
        return loc
    end
    local function gap(a, actor)
        local d = nil
        pcall(function()
            local b = actor:K2_GetActorLocation()
            d = math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
        end)
        return d
    end

    local function lookWindows(name, actor, has)
        local copied = game.copiedOn and game.copiedOn(actor)
        if not copied then
            return
        end
        local hp, most = game.getHealth(actor)
        if not (hp and most and most > 0 and hp >= most * fx.WINDOW_FULL) then
            return
        end
        for _, ge in ipairs(fx.LOW_WINDOWS) do
            if has[ge] and copied[ge] and (game.removeEffectNamed(actor, ge) or 0) > 0 then
                fx.windows = fx.windows + 1
                log(string.format("%s: a low-health finisher window copied from the other game (%s) taken off, the boss at"
                    .. " %.0f of %.0f.", name, ge, hp, most))
            end
        end
    end

    coop.extraTicks.stalefx = function()
        if not active() then
            return
        end
        local now = os.clock()
        if now < lookAt then
            return
        end
        lookAt = now + fx.LOOK_S
        local here = myLoc()
        local seen, looked = {}, 0
        local function one(name, actor, boss)
            local addr = actor:GetAddress()
            if seen[addr] then
                return
            end
            seen[addr] = true
            local runs = runsHere(name)
            local near = here and gap(here, actor) or nil
            local ok, err = pcall(function()
                local has = nil
                if boss and runs then
                    has = game.mirrorEffectsOf(actor) or {}
                    lookDive(name, actor, has, now)
                    lookWindows(name, actor, has)
                    lookEndure(name, actor, has, now)
                end
                -- (1.9.35: any enemy near this player, a boss with a bar here wherever it is; the real one or a copy.)
                if (near and near <= fx.BEFORE_NEAR_CM) or (game.bossAt and game.bossAt(addr, actor)) then
                    if boss or now >= (nextLook[addr] or 0) then
                        nextLook[addr] = now + 1.0
                        looked = looked + 1
                        lookBefore(name, actor, has or game.mirrorEffectsOf(actor) or {}, now, runs, near)
                    end
                end
            end)
            if not ok and not fx.said then
                fx.said = true
                log("Stale effects: a look failed (" .. tostring(err) .. ").")
            end
        end
        for name, actor in pairs(coop.enemies() or {}) do
            if valid(actor) and not (game.isDead and game.isDead(actor)) then
                one(name, actor, game.isBoss and game.isBoss(actor))
            end
        end
        -- (A body with a fight bar here that the mod doesn't follow by name: the one the game fights, all the same.)
        for _, actor in ipairs(game.bossActors and game.bossActors() or {}) do
            if valid(actor) and not (game.isDead and game.isDead(actor)) then
                local ok, n = pcall(function() return actor:GetFName():ToString() end)
                one(ok and n or "?", actor, true)
            end
        end
        -- (1.9.35) Said once a session, so a log shows this look runs at all: 1.9.30-1.9.34's never said a word.
        if looked > 0 and not fx.watchSaid then
            fx.watchSaid = true
            log(string.format("Stale effects: watching %d enemies near you (the before-the-fight protection on any in a fight;"
                .. " dives, finisher windows and super armour on bosses this game runs).", looked))
        end
    end

    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        dive, idleSince, beforeSince, leftSince, nextLook = {}, {}, {}, {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return fx
end
