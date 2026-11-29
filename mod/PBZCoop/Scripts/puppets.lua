-- The host's enemies, played on the guest's copies. Left to their own AI, each game fought its own enemies and only
-- their positions and health were pulled together, so two players never saw the same fight.
--
-- A copy the host lists has its AI stopped and follows the host's position here. Whatever the host's enemy starts
-- goes as "A <enemy> <ability class|-> <montage path|-> <position> <who it's aimed at>": host, guest or -, or with more than
-- two players a slot or -. An ability replays for real, so its hits land
-- on the guest and guard, parry and dodge work as usual; a montage alone (hit reactions) deals no damage. Montages
-- the game builds at run time (turns) have no path to send and are left out.
--
-- The same goes the other way for an enemy a guest's game runs (coop.lua's handover): the guest sends, and the host's copy
-- follows. "Host" and "guest" in an "A" always mean the same two players, whichever PC says it.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    -- (Looser values let a boss's copy end a dash attack -- the "red flash" lunges -- up to 5.5 m
    -- from where the host's boss was and glide there slowly after, its prediction cut to 35 ms. Back near the
    -- original's, made frame-rate independent: at 110 fps the original pulled about 9 per second, at 60 about 5.)
    local SNAP_CM = 1000          -- further than this (1200 for bosses) the copy slides there fast (CATCH_UP)
    local JUMP_CM = 3000          -- (1.9.1) and only further than this it jumps there
    local VERT_CM = 400           -- (1.9.2) this far above or below it should be,
    local VERT_S = 0.6            -- this long, it slides there too
    local CATCH_UP = 9.0          -- per second: the share of the way a copy far off slides each moment
    local NUDGE_CM = 200          -- further than this, gently blend position without fighting locomotion
    local NUDGE_SHARE = 7.0       -- exponential blend rate per second (dt-scaled)
    local LOCKED_CM = 250         -- a move's own root motion plays out (350 for bosses)
    local BUSY_CM = 40            -- during an attack (60 for bosses), leave root motion natural
    local BUSY_PULL = 7.0         -- exponential blend rate per second during attacks
    local BUSY_TURN = 8.0         -- during an attack, rate the copy turns to where the host's boss faces
    local PULL = 3.8              -- per second: speed added per cm off the host's position
    local STILL = 25              -- cm/s; asked to move slower than this, it stands
    local MAX_SPEED = 1450        -- cm/s
    local AHEAD_S = 0.15          -- the host's position carried forward at its speed, at most this (the original's 0.2)
    local TURN_SHARE = 12.0       -- smooth per-frame yaw convergence
    local TURN_EVERY_S = 0.0
    local BUSY_S = 0.8            -- after an attack starts, leave the copy's facing to the move
    local BUSY_MAX_S = 4.0        -- ... for as long as the move lasts, up to this
    local MOVE_LOOK_S = 0.1
    local RESTART_S = 0.05        -- the same montage at an earlier position = played again
    local AI_EVERY_S = 0.1        -- how often each copy's AI is stopped again: the game restarts it by itself
    local MOVE_CHECK_S = 0.3      -- a boss copy not in the host's move this long after it came is put in it
    local REACT_S = 2.5           -- a copy's own reaction to this player's hit plays out this long at most, before any move
    -- (1.9.1) A copy not a boss: this long, then the host's move it held back plays. (1.9.32: 0, none held. A move of the
    -- host's coming means its enemy wasn't stopped by this player's blow there, so its attack is real: it cuts the copy's own
    -- flinch at once, as a boss's does. Held, 101 of 564 moves on 11-28 22:45 came late, out of place or not at all, and
    -- since 1.9.31 the blows here are the copy's own: "small enemies glitchy, can't see their attack".)
    local SMALL_REACT_S = 0
    -- Abilities that stay on and aren't moves. (Bosses keep a "Subtitles" one up for their lines: taken for the move, the
    -- real attack was never replayed and only its animation reached the guest, which hurts no one.)
    local PASSIVE = { "Passive", "Locomotion", "SpaceState", "Stance", "Utilities", "HitMirror", "Subtitles" }

    local puppets = { attacks = 0, played = 0, failed = 0, noCopy = 0, jumps = 0, catchUps = 0, held = 0, noCopyWhy = {} }
    puppets.BOSS_FLINCH_FROM_HOST = true      -- (a boss copy flinches only when the host's boss does: armourCopy)
    puppets.ALOFT_CM = 150                    -- (1.9.9) a boss copy this far below the host's: it flies (steer)
    local byAddr = {}             -- guest: actor address -> { actor, name, target, busyUntil }
    local hostSeen = {}           -- host: enemy name -> { addr, pos } of the montage last sent
    local hostMoves = {}          -- host: enemy address -> { name, path, ability, start, montage } of the move last sent,
                                  -- for an armoured boss to take it up again after a flinch (resumeHost)
    local failedOnce = {}         -- guest: moves already logged as not replayed

    local function anyAnimOf(actor)
        local found = nil
        pcall(function()
            local list = actor:K2_GetComponentsByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"))
            for i = 1, #list do
                local comp = list[i]:get()
                if valid(comp) then
                    local ai = comp:GetAnimInstance()
                    if valid(ai) then
                        found = ai
                        return
                    end
                end
            end
        end)
        return found
    end

    local function bossAttached(p, now)
        if not p.boss then
            return false
        end
        if now >= (p.attachAt or 0) then
            p.attachAt = now + 0.25
            local ok, par = pcall(function() return p.actor:GetAttachParentActor() end)
            p.attached = ok and valid(par)
        end
        return p.attached == true
    end

    local function localPlayerGrabbedBy(p, now)
        if not p.boss then
            return false
        end
        if now < (p.grabAt or 0) then
            return p.grabbed == true
        end
        p.grabAt = now + 0.10
        p.grabbed = false
        local _, pawn = api.getPlayer1()
        if not (valid(pawn) and valid(p.actor)) then
            return false
        end
        local grabbed = false
        local pst = game.hitStateOf and game.hitStateOf(pawn)
        if pst and pst ~= "None" then
            local pl = pst:lower()
            if pl:find("grab", 1, true) or pl:find("catch", 1, true) or pl:find("caught", 1, true)
                or pl:find("execut", 1, true) or pl:find("throw", 1, true) or pl:find("control", 1, true)
                or pl:find("bex", 1, true) or pl:find("behit_special", 1, true) then
                grabbed = true
            end
        end
        if not grabbed and api.moves then
            local ai = api.moves.animOf(pawn)
            local m = ai and ai:GetCurrentActiveMontage()
            if valid(m) then
                local mn = (m:GetFName():ToString() or ""):lower()
                if mn:find("grab", 1, true) or mn:find("catch", 1, true) or mn:find("caught", 1, true)
                    or mn:find("beexec", 1, true) or mn:find("throw", 1, true) or mn:find("_ged_", 1, true)
                    or mn:find("_exe_", 1, true) or mn:find("_bex_", 1, true) then
                    grabbed = true
                end
            end
        end
        if grabbed then
            local okD, d = pcall(function()
                return api.distance(pawn:K2_GetActorLocation(), p.actor:K2_GetActorLocation())
            end)
            p.grabbed = okD and d ~= nil and d <= 600
        end
        return p.grabbed
    end

    local function passive(name)
        -- (1.9.25) Nor a player's weapon effect running on the enemy (/ActorData/Players/: YaoJu's erosion,
        -- GE_YaoJu_Erosion_C on YouLong 11-28): given after its own move, it was the last one running and went out as
        -- the boss's move. The guest's copy had nothing to run but it: 44 of YouLong's 61 moves refused there (03:38).
        if name:find("/ActorData/Players/", 1, true) then
            return true
        end
        for _, word in ipairs(PASSIVE) do
            if name:find(word, 1, true) then
                return true
            end
        end
        return false
    end

    -- Host, once a snapshot for every living enemy it shares.
    function puppets.watchHost(name, actor, addr)
        -- (An armoured boss's flinch is let go here first, so it never goes out as a move, and the move it cut is taken up
        -- again: scaling.lua's CoopBossArmor, resumeHost below.)
        local body = addr
        if net.partnerExec and net.partnerExec[name] then
            return
        end
        if api.scaling and api.scaling.letGo and api.scaling.letGo(actor, addr) then
            return
        end
        -- (Asked each time: kept by address, the list only grew, and a new enemy on a used address could be read through
        -- the old one's animation while that lingered.)
        local ai = api.moves.animOf(actor)
        if not ai then
            return
        end
        local m = ai:GetCurrentActiveMontage()
        local s = hostSeen[name]
        if not valid(m) then
            hostSeen[name], hostMoves[body] = nil, nil
            return
        end
        addr = m:GetAddress()
        local pos = ai:Montage_GetPosition(m) or 0
        if s == nil or addr ~= s.addr or pos < s.pos - RESTART_S then
            local ability = game.activeAbility(actor, passive)
            local path = api.moves.pathOf(m)
            local made = path:find("/Engine/Transient.", 1, true) == 1
            path = not made and api.moves.allowedPath(path) and path or nil
            -- (1.8: one the game made on the spot goes as its slot and animation, "~slot~path": moves.sequenceOf.)
            if made and api.moves.sequenceOf then
                local slot, seq = api.moves.sequenceOf(m)
                if slot and api.moves.allowedPath(seq) then
                    path = "~" .. slot .. "~" .. seq
                end
            end
            if ability or path then
                local after = net.party and game.enemyAfterSlot(actor, net.ghostSlots) or game.enemyAfter(actor, net.ghost)
                if not net.party and not coop.isHost() and after ~= "-" then
                    after = after == "guest" and "host" or "guest"      -- (a guest's ghost is the host)
                end
                coop.sendEvent("A", name, ability or "-", path or "-", string.format("%.2f", pos), after)
                puppets.attacks = puppets.attacks + 1
                -- (A move of its own, not a reaction, kept to take up again after a flinch an armoured boss lets go.)
                local state = game.hitStateOf and game.hitStateOf(actor)
                hostMoves[body] = (path and path:sub(1, 1) ~= "~" and (not state or state == "None"))
                    and { name = name, path = path, ability = ability or "-", start = os.clock() - pos, montage = addr } or nil
            end
        end
        hostSeen[name] = { addr = addr, pos = pos }
    end

    -- Host: the move last sent for the enemy at this address, while it may still be playing, or nil.
    function puppets.hostMoveOf(body)
        return hostMoves[body]
    end

    -- Host: an armoured boss's move that a hit cut (scaling.lua's letGo), taken up again where it had got to: its ability
    -- again, for its hits to land, and its animation at that place, as resumeMove does on a guest's copy. The guest's
    -- copy never stopped it, so nothing goes out. True if there was one; if not, the next move goes out as new.
    function puppets.resumeHost(actor, body)
        local move = hostMoves[body]
        local m = move and api.moves.montage(move.path)
        local ai = m and api.moves.animOf(actor)
        local at, len = move and os.clock() - move.start or 0, 0
        pcall(function() len = m:GetPlayLength() end)
        if not (ai and at < len - 0.1) then
            hostMoves[body] = nil
            if move then
                hostSeen[move.name] = nil
            end
            return false
        end
        if move.ability ~= "-" then
            game.playAbility(actor, move.ability)
        end
        if not pcall(function() ai:Montage_Play(m, 1.0, 0, at, true) end) then
            hostSeen[move.name] = nil
            return false
        end
        move.montage = m:GetAddress()
        hostSeen[move.name] = { addr = move.montage, pos = at }
        puppets.resumedHost = (puppets.resumedHost or 0) + 1
        return true
    end

    -- Host: this enemy was in one of its moves at its last turn (a montage playing: an attack, a flinch). A turn to another
    -- player waits for it to end, so no move is turned halfway through.
    function puppets.inMove(name)
        return hostSeen[name] ~= nil
    end

    -- Guest, for every copy of a host enemy, each snapshot.
    function puppets.follow(name, actor, target)
        local addr = actor:GetAddress()
        local p = byAddr[addr]
        -- (Another enemy at that address, the last one streamed out and collected: its brain, walk speed and target picker
        -- were the old one's, so its own AI ran on against the host's lines.)
        local fname = nil
        pcall(function() fname = actor:GetFName():ToString() end)
        if p and (p.name ~= name or p.fname ~= fname) then
            -- (1.9.35) The same body told as another of the host's enemies: counted, for the log (two of the host's on one
            -- body here would pull it between their two spots, slide after slide).
            if p.fname == fname then
                puppets.retold = (puppets.retold or 0) + 1
                puppets.retoldLast = tostring(p.name) .. " -> " .. tostring(name)
            end
            game.freeCopy(addr, true)
            p = nil
        end
        if p == nil then
            p = { actor = actor, name = name, fname = fname, busyUntil = 0, aiAt = 0 }
            pcall(function() p.walkSpeed = actor.CharacterMovement.MaxWalkSpeed end)
            p.boss = (game.isBoss and game.isBoss(actor, addr)) or (game.bossTwin and game.bossTwin(actor, addr)) or false
            byAddr[addr] = p
        elseif not p.boss then
            p.boss = (game.isBoss and game.isBoss(actor, addr)) or (game.bossTwin and game.bossTwin(actor, addr)) or false
        end
        p.target = target
    end

    -- A boss copy's share of poise damage: none to speak of while it plays a move of the host's, the boss's own (CoopBossPoise)
    -- between them. A guest's blow broke the copy's attack on the guest's PC while the host's boss went on and finished it on
    -- a shielded figure, so a guest who hit into each attack was never hit by one ("the guest is almost completely safe",
    -- 1.6.6). Its posture still falls (a break and an execution go to the host as ever), and between moves it flinches as
    -- before, for the host to judge. (0.01, not 0: whether the game divides by it isn't known.)
    local function poiseFor(p)
        if not p.boss then
            return
        end
        local want = os.clock() < p.busyUntil and 0.01 or 1 / ((api.scaling and api.scaling.bossPoise) or 1)
        pcall(function()
            local a = p.actor.AttributeSetBase.TakenReductionMultiplier_Poise
            if math.abs(a.CurrentValue - want) > 0.001 then
                a.BaseValue, a.CurrentValue = want, want
            end
        end)
    end

    -- (scaling.lua leaves the ones followed here to poiseFor.)
    function puppets.follows(addr)
        return byAddr[addr] ~= nil
    end

    function puppets.abilityRecent(name, sec)
        local actor = coop.enemyActor and coop.enemyActor(name)
        local p = valid(actor) and byAddr[actor:GetAddress()]
        return p ~= nil and p.abilityAt ~= nil and (os.clock() - p.abilityAt) <= (sec or 2.0)
    end

    -- A hit of this player's on a copy here, which the game answered with a reaction (a flinch, a break, a knockdown, the far end
    -- of an execution): its montage, where it is in it, and the hit state, to go with the hit to whoever runs the enemy, or nil.
    -- Without it the enemy itself only lost health there: it never flinched, and threw a molotov while it was being executed.
    function puppets.reactionOf(actor)
        local tag = game.hitStateOf and game.hitStateOf(actor)
        if not (tag and tag:lower():find("hitreact", 1, true)) then
            return nil
        end
        local ai = api.moves.animOf(actor)
        local path, pos = "-", 0
        pcall(function()
            local m = ai:GetCurrentActiveMontage()
            if valid(m) and api.moves.allowedPath(api.moves.pathOf(m)) then
                path, pos = api.moves.pathOf(m), ai:Montage_GetPosition(m) or 0
            end
        end)
        return path, pos, tag
    end

    -- Whoever runs the enemy: the reaction the partner's copy played to their hit, on the enemy itself, from where theirs was.
    -- Not sent back to them as a move of its own: their copy plays it already.
    function puppets.react(name, actor, path, pos, tag)
        local m = path ~= "-" and api.moves.allowedPath(path) and api.moves.montage(path)
        local ai = m and api.moves.animOf(actor)
        local hold = 0.9
        if ai and pcall(function() ai:Montage_Play(m, 1.0, 0, pos + net.moveAge(), true) end) then
            pcall(function() hold = math.max(0.3, math.min(REACT_S, m:GetPlayLength() - pos)) end)
            hostSeen[name] = { addr = m:GetAddress(), pos = pos }
        end
        if tag ~= "-" and game.setHitState then
            game.setHitState(actor, tag, hold)
        end
    end

    -- It died: nothing steers it through its death.
    function puppets.drop(actor)
        byAddr[actor:GetAddress()] = nil
        game.freeCopy(actor:GetAddress(), true)     -- (its target picker too: kept, the next enemy at the address used it)
    end

    function puppets.release(addr)
        local p = byAddr[addr]
        if p then
            byAddr[addr] = nil
            if not (valid(p.actor) and not game.isDead(p.actor)) then
                game.freeCopy(addr, true)           -- (dead or gone: forgotten, its picker untouched)
            end
            if valid(p.actor) and not game.isDead(p.actor) then
                pcall(function()
                    -- (One with no movement part at that moment, a boss as a scene began (the bench, 11-17): nothing to
                    -- put back. Set all the same, each field was an error line in the game's log.)
                    local cmc = p.actor.CharacterMovement
                    if not valid(cmc) then
                        return
                    end
                    cmc.bOrientRotationToMovement = true
                    if p.walkSpeed then
                        cmc.MaxWalkSpeed = p.walkSpeed      -- (else it keeps the last speed it was steered at)
                    end
                end)
                p.busyUntil = 0
                poiseFor(p)                     -- (its own boss poise again, as its own AI takes over)
                game.startAI(p.actor)
                game.freeCopy(addr, false, p.actor)
            end
        end
    end

    function puppets.releaseExcept(keep)
        for addr in pairs(byAddr) do
            if not keep[addr] then
                puppets.release(addr)
            end
        end
    end

    function puppets.releaseAll()
        for addr in pairs(byAddr) do
            puppets.release(addr)
        end
    end

    coop.handlers.A = function(rest, from)
        -- (In a party only the host runs enemies: another guest's, passed on, played moves on every copy here.)
        if net.party and from ~= nil then
            return
        end
        local name, ability, path, pos, after = (rest or ""):match("^(%S+) (%S+) (%S+) (%S+) (%S+)$")
        pos = tonumber(pos)
        if not (name and pos and pos == pos and pos >= 0 and pos < 600) then
            return
        end
        -- (1.9.25) A player's weapon effect told as its move (a host on an older version) is no move of the enemy's: as
        -- none, so the move its animation belongs to (movemap) is run. Taken for a talking line, nothing was run at all.
        if ability:find("/ActorData/Players/", 1, true) then
            ability = "-"
        end
        local actor = coop.enemyActor(name)
        local p = valid(actor) and byAddr[actor:GetAddress()]
        if not p or game.isDead(actor) then
            puppets.noCopy = puppets.noCopy + 1
            -- (1.9.32) Whose, and why, for the log: 336 of ~900 moves on 11-28 22:45 had no copy here, none named.
            local why = not valid(actor) and "no body of it here"
                or (game.isDead(actor) and "dead here")
                or ((net.mine and net.mine[name]) and "this game runs it")
                or "its copy not followed yet"
            local w = puppets.noCopyWhy[name] or { n = 0 }
            w.n, w.why = w.n + 1, why
            puppets.noCopyWhy[name] = w
            return
        end
        -- Its own reaction to this player's hit plays out first (the enemy itself is told, and does the same): a move from the
        -- other side, sent before that arrived there, cut it short, an execution too.
        local state = game.hitStateOf and game.hitStateOf(actor)
        if state ~= p.reactState then
            p.reactState, p.reactSince = state, os.clock()
        end
        if p.boss and localPlayerGrabbedBy(p, os.clock()) then
            return
        end
        -- (1.9.15) A copy flying to follow the host's boss up on its poles (steer's aloft) isn't on the ground, and 400 of the
        -- enemies' moves need CharacterState.Space.Ground to start (their ActivationRequiredTags): one the host's boss began
        -- as it landed failed here till the copy walked again a second later. The host's boss back near the ground the copy
        -- left: it walks at once, before the move.
        if p.aloft and p.target and p.groundZ and p.target.Z and p.target.Z <= p.groundZ + 120 then
            p.aloft, p.lowSince = nil, nil
            pcall(function() actor.CharacterMovement:SetMovementMode(1, 0) end)
            puppets.landedForMove = (puppets.landedForMove or 0) + 1
        end
        -- (1.9.18) Not a boss up on poles, only a copy left falling or flying for a moment by a snap into place: on the
        -- ground again when the host's enemy is (within 1.5 m of its height) before the move. 400 enemy moves need
        -- CharacterState.Space.Ground (GA_GuiChai_Black_Gun_DodgeAttack_L_01/R_01 refused so, 11-27 17:49).
        if not p.aloft and p.target and p.target.Z then
            pcall(function()
                local cmc = actor.CharacterMovement
                local mode = cmc.MovementMode
                if mode ~= 1 and mode ~= 0 then
                    local z = actor:K2_GetActorLocation().Z
                    if math.abs(p.target.Z - z) <= 150 then
                        cmc:SetMovementMode(1, 0)
                        puppets.grounded = (puppets.grounded or 0) + 1
                    end
                end
            end)
        end
        local executing = (state and state:find("Executing", 1, true) ~= nil)
            or (net.ownExec and net.ownExec[name] ~= nil)
            or (net.partnerExec and net.partnerExec[name] ~= nil)
        local boss = game.isBoss and game.isBoss(actor)
        local reacting = state and state ~= "None"
        if executing and not boss then
            return
        end
        -- (1.9.1) Not a boss: its own flinch plays out a moment only (SMALL_REACT_S), the host's move held back meanwhile and
        -- played then, where the host is in it (puppets' frame tick, deferA). Still attacking there that long after this
        -- player's blow, the host's enemy wasn't stopped by it (its poise, or the blow's number came after the move began),
        -- and its blows land on this player. Dropped for 2.5 s after each flinch as before, a small enemy this player kept
        -- hitting never attacked them here at all, while it went on attacking their figure on the host's screen (11-25:
        -- five of them, 22 s, this player's health never touched).
        if reacting and not boss and os.clock() - p.reactSince < SMALL_REACT_S then
            -- (A move held already and held again, a new flinch on it: still timed from its first hold, so it's given up
            -- 1.5 s from then, not held over and over.)
            p.deferA = { rest = rest, from = from, at = p.replayingSince or os.clock() }
            puppets.held = puppets.held + 1
            return
        end
        if (reacting and (not boss or os.clock() - p.reactSince < REACT_S)) or executing then
            -- A boss's moves are the host's to say: when it flinches is decided there now (coop.lua's bossMayReact), so its
            -- copy's own flinch, a guess, gives way. (Dropped for 2.5 s after every flinch of the copy, the host's attacks never
            -- came here while both players hit it, and the guest was never hit back: Nexus reports on 1.6.6.) And now any
            -- enemy's, past its moment.
            if game.clearHitState then
                game.clearHitState(actor)
            end
            p.reactState, p.reactSince = nil, 0
        end
        p.deferA = nil
        local target = p.target
        if target and not bossAttached(p, os.clock()) then
            pcall(function() actor:K2_SetActorRotation({ Pitch = 0.0, Yaw = target.Yaw, Roll = 0.0 }, false) end)
        end
        if after ~= "-" then
            local _, pawn = api.getPlayer1()
            local me = after == (coop.isHost() and "host" or "guest")
            local aim = me and pawn or net.ghost
            if net.party then
                me = tonumber(after) == (net.slot or 1)
                aim = coop.playerBody(tonumber(after))
            end
            if valid(aim) then
                game.aimCopy(actor, actor:GetAddress(), aim)
            end
            -- (1.9.21) Host: who an enemy the guest's game runs is going for, by its moves (coop.lua's handover.byTarget:
            -- an enemy runs in the game of the player it fights).
            if coop.isHost() then
                net.copyAim = net.copyAim or {}
                net.copyAim[name] = { host = me, at = os.clock() }
            end
            -- (A partner's boss going for this player has them in its fight, a blow of their own landed or not. Their word of
            -- that fight is what holds the partner's respawn: with none, a host who died as the boss swung at the guest
            -- was back at once, the boss at full health again in both worlds. The bench, 11-16.)
            if me and net.partnerBosses[name] then
                net.struck[name] = true
            end
            if me then
                net.aimedAt = os.clock()        -- (something of the host's is going for this player: lesson.lua)
            end
        end
        -- (1.8: a move the host's game made on the spot: its slot and animation, played here the same way below.)
        local slot, seqPath = nil, nil
        if path:sub(1, 1) == "~" then
            slot, seqPath = path:match("^~([%w_]+)~(/.+)$")
            path = "-"
        end
        local seq = seqPath and api.moves.allowedPath(seqPath) and api.moves.sequence and api.moves.sequence(seqPath) or nil
        local m = path ~= "-" and api.moves.allowedPath(path) and api.moves.montage(path)
        local left = BUSY_S
        if m then
            pcall(function() left = math.min(BUSY_MAX_S, math.max(BUSY_S, m:GetPlayLength() - pos)) end)
        elseif seq then
            pcall(function() left = math.min(BUSY_MAX_S, math.max(BUSY_S, seq:GetPlayLength() - pos)) end)
        end
        p.busySince = os.clock()
        p.busyUntil = p.busySince + left
        -- (Kept for a boss copy to take the move up again after a flinch of its own at this player's hit: resumeMove.)
        p.move = m and { ability = ability, path = path, start = p.busySince - pos - net.moveAge() } or nil
        p.checkMoveAt = m and p.boss and (p.busySince + MOVE_CHECK_S) or nil
        local ai = m and api.moves.animOf(actor)
        if m and not ai then
            ai = anyAnimOf(actor)
        end
        p.abilityAt = nil
        -- (1.9.5) Not a boss's talking line (GA_BiYuan_FirstTalk, _Subtitles): no move, nothing to start on a copy, and
        -- it was counted as a refused attack.
        -- (1.9.6) Nor a player's weapon effect running on the enemy (GA_YaoJu_MonsterErosion_BP, under /Players/): its hit
        -- reaction's animation plays, the effect is the striking player's game's.
        local talk = ability ~= "-" and (ability:find("Talk", 1, true) or ability:find("Subtitle", 1, true)) ~= nil
        -- (1.9.20) The ability this animation belongs to (movemap.lua, from the game's ability files), when the host sent
        -- none or another: an animation alone has no blows and no sounds, they're in its ability's timeline. 11-28, the
        -- ShuangGou fight: the host's boss swung at the guest on the guest's screen, nothing landed, nothing was heard, and
        -- only once the guest's game ran it (the host down) did it hit. Not for being finished, hit or broken (GEd, Hit...).
        local mapped = nil
        if api.movemap and path ~= "-" then
            local mn = path:match("%.([%w_]+)$")
            mapped = mn and api.movemap[mn] or nil
            -- (1.9.22) An animation more than one enemy's moves play (movemap_shared.lua): the one of this copy's own kind,
            -- by its folder. 11-28 02:32: YanQianSui's dodge attacks back, left and right share theirs with FemaleDoll
            -- QinNv's, and were left out of movemap: played as animations alone, harmless.
            if not mapped and mn and puppets.sharedMove then
                mapped = puppets.sharedMove(p, actor, mn)
            end
            if mapped and (mn:find("GEd", 1, true) or mn:find("Dead", 1, true) or mn:find("Death", 1, true)
                or mn:find("Hit", 1, true) or mn:find("Break", 1, true) or mn:find("GEx", 1, true)
                or mn:find("Execut", 1, true) or mapped:find("Talk", 1, true) or mapped:find("Subtitle", 1, true)
                or mapped == ability) then
                mapped = nil
            end
        end
        -- (1.9.35) A scene: no blows. 11-29 02:01:33, WanJun's intro (Seq074) on both PCs: the host's game sent the animations
        -- the scene plays on WanJun, the copy here ran the attacks they belong to (movemap: "found by their animation", 7 run
        -- for real in the scene), and the guest, watching, went 2563 -> 1297 -> 32 -> down at 02:02:05 with WanJun 5 m off in
        -- WanJun_Light_Attack_01; then up while the scene still played and out of the world (02:02:14). So while this player
        -- watches a scene, a copy plays animations alone; while the partner does, only a move their game really ran (its
        -- ability sent) runs here, never one made up from a scene's animation.
        local sceneHere = (game.inCutscene and game.inCutscene()) == true
        local sceneThere = not sceneHere and not net.party and net.target ~= nil and net.target.Cine == true
        if (sceneHere or sceneThere) and (mapped or (sceneHere and ability ~= "-")) then
            puppets.sceneAnim = (puppets.sceneAnim or 0) + 1
            mapped = nil
        end
        local started = false
        if mapped and not talk then
            started = game.playAbility(actor, mapped) == true
            if started then
                puppets.mapped = (puppets.mapped or 0) + 1
            end
        end
        if not started then
            started = ability ~= "-" and not talk and not sceneHere and game.playAbility(actor, ability)
        end
        -- (1.9.20) For each boss copy: its moves run for real, as an animation alone, or refused. Logged (puppetsLog).
        if p.boss then
            local bs = puppets.bossMoves[name] or { real = 0, anim = 0, refused = 0, react = 0 }
            puppets.bossMoves[name] = bs
            bs.react = bs.react or 0
            if started then
                bs.real = bs.real + 1
            elseif ((ability ~= "-" and not talk) or mapped) and not sceneHere then
                bs.refused = bs.refused + 1
            elseif not talk then
                -- (1.9.29) A flinch, fall, getting up or death (its hit reactions: no ability in the game's files, 51 of
                -- YouLong's animations not in movemap are all such) is counted apart: "animation alone" is for moves.
                local mn = path ~= "-" and path:match("%.([%w_]+)$") or ""
                if mn:find("Hit", 1, true) or mn:find("Dead", 1, true) or mn:find("Death", 1, true)
                    or mn:find("Getup", 1, true) or mn:find("GetUp", 1, true) or mn:find("Knock", 1, true)
                    or mn:find("Launch", 1, true) or mn:find("Down", 1, true) or mn:find("Break", 1, true)
                    or mn:find("GEd", 1, true) or mn:find("GEx", 1, true) or mn:find("Execut", 1, true) then
                    bs.react = bs.react + 1
                else
                    bs.anim = bs.anim + 1
                end
            end
        end
        -- (1.9.22) What this copy's move was, for figurehits.lua: a blow of the real enemy on this player's figure in the
        -- other world comes here only for a move that didn't run for real on the copy (one that did lands by this game).
        puppets.lastMove = puppets.lastMove or {}
        -- (1.9.35: and its animation and ability, so stalefx tells a fight's move from a scene's or a formation's pose.)
        puppets.lastMove[name] = { real = started == true, at = os.clock(), left = left,
            anim = (path ~= "-" and (path:match("%.([%w_]+)$") or path) or "") .. " " .. ability }
        -- (1.9.1) Told once a move: one that plays as its animation alone hurts no one here.
        -- (1.9.22: and why, with the copy's state; and a move found by its animation (movemap) too: 10 of YanQianSui's
        -- refused on 11-28 with no name in the log.)
        local refusedGA = (not started and not talk and not sceneHere) and ((ability ~= "-" and ability) or mapped) or nil
        if refusedGA and not failedOnce["ab" .. refusedGA] and (failedOnce.n or 0) < 200 then
            failedOnce["ab" .. refusedGA] = true
            failedOnce.n = (failedOnce.n or 0) + 1
            local okM, mode = pcall(function() return actor.CharacterMovement.MovementMode end)
            log("Enemy attack's ability refused on its copy here, its animation alone played (no blows from it): " .. refusedGA
                .. (refusedGA == mapped and (" (found by its animation " .. tostring(path:match("%.([%w_]+)$")) .. ")") or "")
                .. " -- " .. tostring(game.playWhy or "?") .. "; the copy: movement mode " .. tostring(okM and mode or "?")
                .. ", hit state " .. tostring(game.hitStateOf and game.hitStateOf(actor) or "?") .. ".")
        end
        if started then
            puppets.played = puppets.played + 1
            p.abilityAt = os.clock()
            local shown = ai and ai:GetCurrentActiveMontage()
            if not ai or not valid(shown) or shown:GetAddress() == m:GetAddress() or p.boss then
                return
            end
        end
        if not m and seq then
            local sai = api.moves.animOf(actor) or anyAnimOf(actor)
            if sai and pcall(function()
                sai:PlaySlotAnimationAsDynamicMontage(seq, FName(slot), 0.15, 0.15, 1.0, 1, -1.0, pos + net.moveAge())
            end) then
                puppets.played = puppets.played + 1
            else
                puppets.failed = puppets.failed + 1
                if not failedOnce[seqPath] and (failedOnce.n or 0) < 200 then
                    failedOnce[seqPath] = true
                    failedOnce.n = (failedOnce.n or 0) + 1
                    log("Enemy move made on the spot not replayed: " .. slot .. " " .. seqPath)
                end
            end
            return
        end
        if ai and pcall(function() ai:Montage_Play(m, 1.0, 0, pos + net.moveAge(), true) end) then
            puppets.played = puppets.played + 1
        else
            -- (1.9.6) Tried once more a moment on: a copy just handed over, or just made by a refresh, had no animation to
            -- play it on yet, and stood still through the move (11-26, GuiChai's twin blades, HuWei, LionDancer).
            local function failed()
                puppets.failed = puppets.failed + 1
                if not failedOnce[ability .. path] and (failedOnce.n or 0) < 200 then    -- (keyed off the wire: capped)
                    failedOnce[ability .. path] = true
                    failedOnce.n = (failedOnce.n or 0) + 1
                    log("Enemy move not replayed: " .. ability .. " " .. path)
                end
            end
            local startedAt = os.clock()
            if game.after then
                game.after(0.3, function()
                    local ai2 = valid(actor) and not game.isDead(actor) and (api.moves.animOf(actor) or anyAnimOf(actor))
                    if ai2 and pcall(function()
                        ai2:Montage_Play(m, 1.0, 0, pos + net.moveAge() + (os.clock() - startedAt), true)
                    end) then
                        puppets.played = puppets.played + 1
                        puppets.retried = (puppets.retried or 0) + 1
                    else
                        failed()
                    end
                end)
            else
                failed()
            end
        end
    end

    local function moving(p)
        if not valid(p.anim) then
            p.anim = api.moves.animOf(p.actor)
        end
        return p.anim ~= nil and valid(p.anim:GetCurrentActiveMontage())
    end

    -- A boss copy's own flinch at this player's hit, while the host's move goes on: that move again, where the host is in it.
    -- (When the boss reacts is the host's to say: coop.lua's bossMayReact. Flinching here at every swing, the copy dropped the
    -- host's attacks and the guest was never hit back; on the bench, 11-09, the guest alone saw it reacting 16 s of 20 while
    -- the host's boss attacked.) Its ability again, for its hits to land here, then its animation where the host's is, as
    -- the "A" handler plays it. A break stays: the copy's bar is its own. The montage found by its path each time.
    local RESUME_LOOK_S = 0.1
    -- The host's move taken up again on this copy where the host is in it: true if it was.
    local function takeUp(p, actor, clock)
        local m = api.moves.montage(p.move.path)
        local ai = m and api.moves.animOf(actor)
        local at, len = clock - p.move.start, 0
        pcall(function() len = m:GetPlayLength() end)
        if not ai or at >= len - 0.1 then
            return false
        end
        game.clearHitState(actor)
        if p.move.ability ~= "-" then
            game.playAbility(actor, p.move.ability)
        end
        if pcall(function() ai:Montage_Play(m, 1.0, 0, at, true) end) then
            puppets.resumed = (puppets.resumed or 0) + 1
            return true
        end
        return false
    end
    local function resumeMove(p, actor, addr, clock)
        if not (p.move and clock >= (p.resumeLookAt or 0)) then
            return
        end
        p.resumeLookAt = clock + RESUME_LOOK_S
        if not (game.isBoss and game.isBoss(actor, addr)) then
            return
        end
        local state = game.hitStateOf and game.hitStateOf(actor)
        if not state or state == "None" or state:find("State.Break", 1, true) then
            return              -- (a posture break's own tag: the poise levels are Hitreact.Break.LvN)
        end
        takeUp(p, actor, clock)
    end

    -- CoopBossArmor on a guest (scaling.copiesArmoured): a boss copy's own reaction to this player's hit gives way at once,
    -- its hit state gone by itself or not. In one of the host's moves to that move where the host is in it, between them
    -- to nothing, as the host's armoured boss had none. (Bench, 11-10: with super armour on the host the guest still saw
    -- its copy reacting 15% of the fight, mostly a knockback playing on after its hit state was over.) The host's own move
    -- stays, a flinch a host without super armour sends among them; so do a break, an execution and death.
    local REACTION_WORDS = { "hit", "knock", "launch", "poise", "stagger", "react" }
    local function armourCopy(p, actor, addr, clock, busy)
        if not (game.isBoss(actor, addr) or (game.bossTwin and game.bossTwin(actor, addr))) then
            return
        end
        local state = game.hitStateOf and game.hitStateOf(actor)
        if state and (state:find("Break", 1, true) and not state:find("Break.Lv", 1, true)
            or state:find("Executing", 1, true) or state:find("Dead", 1, true)) then
            return
        end
        local ai = api.moves.animOf(actor)
        local m = ai and ai:GetCurrentActiveMontage()
        if not valid(m) then
            return
        end
        local path = api.moves.pathOf(m)
        if p.move and path == p.move.path then
            return
        end
        local words = (m:GetFName():ToString() .. " " .. tostring(path)):lower()
        -- (A break's own animation can start a moment before its hit state says so: stopped as a flinch, the copy never
        -- broke here and its break never went to the host.)
        if words:find("break", 1, true) or words:find("broken", 1, true) then
            return
        end
        local reaction = false
        for _, word in ipairs(REACTION_WORDS) do
            reaction = reaction or words:find(word, 1, true) ~= nil
        end
        if not reaction then
            return
        end
        if busy and p.move and takeUp(p, actor, clock) then
            return
        end
        if state and state ~= "None" then
            game.clearHitState(actor)
        end
        pcall(function() ai:Montage_Stop(0.1, m) end)
        puppets.armoured = (puppets.armoured or 0) + 1
    end

    -- (1.8.1) A boss copy that isn't in the host's move MOVE_CHECK_S after it came: the move played here, where the host is in
    -- it. Its ability was asked, but an ability can start and show nothing (its cooldown, a state of the copy's), or pick
    -- another animation than the host's: the boss stood still on the guest's screen, or swung another way, while it
    -- attacked on the host's. Not in a break, an execution, a grab or its death.
    local syncLogged = {}
    local function syncMove(p, actor, clock)
        if localPlayerGrabbedBy(p, clock) then
            return
        end
        if (net.ownExec and net.ownExec[p.name]) or (net.partnerExec and net.partnerExec[p.name]) then
            return
        end
        local state = game.hitStateOf and game.hitStateOf(actor)
        if state and (state:find("State.Break", 1, true) or state:find("Executing", 1, true) or state:find("Dead", 1, true)) then
            return
        end
        local ai = api.moves.animOf(actor)
        local m = ai and ai:GetCurrentActiveMontage()
        if valid(m) and api.moves.pathOf(m) == p.move.path then
            return
        end
        if takeUp(p, actor, clock) then
            puppets.synced = (puppets.synced or 0) + 1
            if not syncLogged[p.name] then
                syncLogged[p.name] = true
                log(p.name .. ": its copy here wasn't in the host's move; put in it (told once).")
            end
        end
    end

    -- The host's enemy is carried forward along its own speed from the last update, and the copy moves at that speed
    -- plus a pull onto it, so a walking enemy glides without waiting for the next update.
    -- (1.8) Where the copy heads: the host's enemy as it was SMOOTH_S ago, between the last two of its lines, not the newest
    -- line carried forward on its speed. Carried forward, each line that came in a little off from that guess pulled the copy
    -- another way, small jerks all along a walk. Past the newest line (one late, or one line only): on from it at its speed,
    -- as long as AHEAD_S at most, so the goal never jumps when a line comes. A tenth of a second behind is out of sight at
    -- the ping co-op is played on. puppets.SMOOTH_MOVE = false: the newest line carried forward, as before.
    local SMOOTH_S = 0.1
    puppets.SMOOTH_MOVE = true
    -- (1.9.12) A blink: the host's enemy covered more than BLINK_CM between two of its lines, faster than BLINK_CMS (no run
    -- or dash goes that fast). The game's teleports (GA_LengTu_Dodge_B_Teleport, GA_MengHua_Teleport_F/B/L, LuanShi, YuBi,
    -- YuCong, FemaleDoll, ZuoShang P2, Yuu, the phase snap points) moved its copy by sliding up to 30 m (JUMP_CM), so on the
    -- guest's screen the boss glided while the host's had already landed its attack. Now the copy jumps there too.
    puppets.BLINK_CM = 400
    puppets.BLINK_CMS = 4000
    puppets.blinks = 0
    -- (1.9.35) Each copy's slides, for the log (11-29 02:18-02:19: 837 slides of 10-30 m in a minute, no fight on, none
    -- named; a slide of that size in a fifth of a second is the "small enemies teleport"). And one that slides up again and
    -- again for its height alone, below the host's (the floor it stands on there missing here, or lower), is held in the air
    -- as a boss copy is (steer's aloft: it flies where the host's is, and walks again once that's back down to its floor
    -- here), not pulled up and dropped over and over.
    puppets.HOLD_AIR_SLIDES, puppets.HOLD_AIR_WINDOW_S = 3, 10
    puppets.slideStats, puppets.heldAir = {}, 0
    function puppets.noteSlide(p, dist, dz, heightOnly, clock)
        local s = puppets.slideStats[p.name] or { n = 0, height = 0, far = 0, dz = 0 }
        puppets.slideStats[p.name] = s
        s.n = s.n + 1
        if heightOnly then
            s.height = s.height + 1
        end
        s.far = math.max(s.far, dist)
        if math.abs(dz) > math.abs(s.dz) then
            s.dz = dz
        end
        pcall(function() s.mode = p.actor.CharacterMovement.MovementMode end)
        if heightOnly and not p.boss and not p.holdAir and dz > 0 then
            local keep = {}
            for _, at in ipairs(p.heightAt or {}) do
                if clock - at < puppets.HOLD_AIR_WINDOW_S then
                    keep[#keep + 1] = at
                end
            end
            keep[#keep + 1] = clock
            p.heightAt = keep
            if #keep >= puppets.HOLD_AIR_SLIDES then
                p.holdAir = true
                puppets.heldAir = puppets.heldAir + 1
                s.held = true
            end
        end
    end
    puppets.AHEAD_GAP_S = 0.5           -- (1.9.18) carried on this long when no line comes
    puppets.SOFT_AFTER_GAP_S = 1.0      -- (1.9.18) eased back this long after a gap
    puppets.PLACE_FIRST_CM = 300        -- (1.9.18) a copy first followed further off than this is put there at once
    puppets.placed = 0
    puppets.placedAt = {}               -- (1.9.20) body address -> when it was put in place: once in 10 s at most
    puppets.bossMoves = {}              -- (1.9.20) boss copy name -> { real, anim, refused }
    -- (1.9.22) An animation several enemies' moves play: the move of this copy's own kind, by the folder its class and the
    -- move share (/PBZCombatAsset/ActorData/Mobs/073_YanQianSui/...). Of more than one there, the plainest (no Story, the
    -- shortest name). Nil when none is of its folder.
    function puppets.sharedMove(p, actor, montageName)
        local list = api.movemapShared and api.movemapShared[montageName]
        if type(list) ~= "table" then
            return nil
        end
        if p.classPath == nil then
            p.classPath = (game.classPathOf and game.classPathOf(actor)) or false
        end
        local cp = p.classPath
        if not cp then
            return nil
        end
        -- (Of a folder several kinds share, FemaleDoll's QinNv, GeNv...: the one whose name has most of the class's words.)
        if p.classWords == nil then
            p.classWords = {}
            local cn = cp:match("%.([%w_]+)$") or ""
            for w in cn:gsub("^BP_", ""):gsub("_C$", ""):gmatch("[^_]+") do
                if #w >= 3 and w ~= "Monster" and w ~= "Boss" then
                    p.classWords[#p.classWords + 1] = w
                end
            end
        end
        local best, bestDepth, bestLen = nil, 4, math.huge     -- (at least /PBZCombatAsset/ActorData/<kind>/<enemy>/)
        for _, ga in ipairs(list) do
            local depth, i = 0, 1
            while true do
                local a = cp:find("/", i + 1, true)
                local b = ga:find("/", i + 1, true)
                if not a or a ~= b or cp:sub(i, a) ~= ga:sub(i, b) then
                    break
                end
                depth, i = depth + 1, a
            end
            local story = ga:find("Story", 1, true) ~= nil
            local words = 0
            for _, w in ipairs(p.classWords) do
                if ga:find(w, 1, true) then
                    words = words + 1
                end
            end
            local len = #ga + (story and 1000 or 0) - words * 10000
            if depth > bestDepth or (depth == bestDepth and best ~= nil and len < bestLen) or (depth == bestDepth and best == nil) then
                best, bestDepth, bestLen = ga, depth, len
            end
        end
        return best
    end
    local function goalOf(p, t, now)
        if t.at ~= (p.s2 and p.s2.at) then
            local prev = p.s2
            p.s1 = p.s2
            p.s2 = { X = t.X, Y = t.Y, Z = t.Z, at = t.at }
            -- (1.9.18) A line after a gap in the link (44 in the play log of 11-27, 13 of 1-3 s): the copy eases back over
            -- puppets.SOFT_AFTER_GAP_S instead of rushing there.
            if prev and t.at - prev.at > 0.5 then
                p.softUntil = os.clock() + puppets.SOFT_AFTER_GAP_S
            end
            if prev and t.at > prev.at then
                local bx, by, bz = t.X - prev.X, t.Y - prev.Y, t.Z - prev.Z
                local moved = math.sqrt(bx * bx + by * by + bz * bz)
                if moved > puppets.BLINK_CM and moved / math.max(0.05, t.at - prev.at) > puppets.BLINK_CMS then
                    p.blinkAt = os.clock()   -- (steer's clock; `now` here is the link's)
                    p.s1 = nil         -- (no in-between: the newest line is where it is)
                end
            end
        end
        if puppets.SMOOTH_MOVE == false then
            local ahead = math.min(now - t.at, AHEAD_S)
            return t.X + t.VX * ahead, t.Y + t.VY * ahead, t.Z
        end
        local s1, s2 = p.s1, p.s2
        local at = now - SMOOTH_S
        if s1 and s2.at > s1.at and s2.at - s1.at < 0.5 and at <= s2.at then
            local f = math.max(0, (at - s1.at) / (s2.at - s1.at))
            return s1.X + (s2.X - s1.X) * f, s1.Y + (s2.Y - s1.Y) * f, s1.Z + (s2.Z - s1.Z) * f
        end
        -- (1.9.18: no line for a while (a gap in the link): on along its own speed a little longer, AHEAD_GAP_S, before it
        -- stands: it stood still at once and then rushed on, "glitchy small enemies", 11-27.)
        local late = at - t.at
        local ahead = math.max(0, math.min(late, late > 0.3 and puppets.AHEAD_GAP_S or AHEAD_S))
        return t.X + t.VX * ahead, t.Y + t.VY * ahead, t.Z
    end

    local function steer(p, now, addr)
        local actor, t = p.actor, p.target
        if net.ownExec and net.ownExec[p.name] then
            return
        end
        if net.partnerExec and net.partnerExec[p.name] then
            local x, y, z = game.where(actor, addr)
            if x ~= nil then
                local clock = os.clock()
                local dt = math.min(0.05, math.max(0.001, clock - (p.steerAt or (clock - 0.016))))
                p.steerAt = clock
                local a = 1 - math.exp(-12.0 * dt)
                pcall(function()
                    actor:K2_SetActorLocationAndRotation(
                        { X = x + (t.X - x) * a, Y = y + (t.Y - y) * a, Z = z + (t.Z - z) * a },
                        { Pitch = 0.0, Yaw = t.Yaw, Roll = 0.0 }, false, {}, false)
                end)
            end
            return
        end
        local clock = os.clock()
        local dt = math.min(0.05, math.max(0.001, clock - (p.steerAt or (clock - 0.016))))
        p.steerAt = clock
        if p.boss and localPlayerGrabbedBy(p, clock) then
            return
        end
        local attached = bossAttached(p, clock)
        local x, y, z = game.where(actor, addr)
        if x == nil then
            return
        end
        local cur = { X = x, Y = y, Z = z }
        local gx, gy, gz = goalOf(p, t, now)
        local dx, dy, dz = gx - cur.X, gy - cur.Y, gz - cur.Z
        local dist = math.sqrt(dx * dx + dy * dy)
        local snapCm = p.boss and 1200 or SNAP_CM
        -- (1.9.1) Far off it still jumps there; nearer, it slides there fast (most of the way in a fifth of a second), not
        -- the instant pop that read as enemies teleporting (11-25). Counted, for the play log.
        if not attached and (dist > JUMP_CM or math.abs(dz) > JUMP_CM) then
            actor:K2_SetActorLocationAndRotation({ X = t.X, Y = t.Y, Z = t.Z },
                { Pitch = 0.0, Yaw = t.Yaw, Roll = 0.0 }, false, {}, true)
            puppets.jumps = puppets.jumps + 1
            return
        end
        -- (1.9.18) A copy just begun to follow (one brought back at its spawner's spot, a new one): put where the host's is at
        -- once, not slid there. 11-27 17:44, five brought back, 40 slides of 10-30 m in half a minute.
        -- (1.9.20: once in 10 s a body, and never one this PC's game runs: 395 times in half a minute on 11-28 01:36, the
        -- boss copy put back at the host's last spot over and over while the guest's game ran it, the host down.)
        local runHere = net.mine ~= nil and net.mine[p.name] == true
        if not p.placed and not runHere and clock - (puppets.placedAt[addr] or -1e9) < 10 then
            p.placed = true
        end
        if not p.placed then
            p.placed = true
            puppets.placedAt[addr] = clock
            if not runHere and not attached and (dist > puppets.PLACE_FIRST_CM or math.abs(dz) > puppets.PLACE_FIRST_CM) then
                pcall(function()
                    actor:K2_SetActorLocationAndRotation({ X = gx, Y = gy, Z = gz },
                        { Pitch = 0.0, Yaw = t.Yaw, Roll = 0.0 }, false, {}, true)
                end)
                puppets.placed = puppets.placed + 1
                return
            end
        end
        -- (1.9.12) The host's enemy blinked (goalOf): its copy blinks with it instead of sliding over.
        if not attached and p.blinkAt then
            local blinkFresh = clock - p.blinkAt < 0.6
            p.blinkAt = nil
            if blinkFresh and (dist > 120 or math.abs(dz) > 120) then
                pcall(function()
                    actor:K2_SetActorLocationAndRotation({ X = gx, Y = gy, Z = gz },
                        { Pitch = 0.0, Yaw = t.Yaw, Roll = 0.0 }, false, {}, true)
                end)
                puppets.blinks = puppets.blinks + 1
                return
            end
        end
        -- (1.9.9) A boss up on something its copy has no floor for (LionDancer P2 on his poles): the copy fell back to the
        -- ground and was lifted again, and stood "in the middle of it" on the guest's screen (11-26 22:22). Above the
        -- ground it was on by ALOFT_CM, the copy flies where the host's is, and walks again once that's back down for 1 s.
        if (p.boss or p.holdAir) and not attached then
            local cmc = actor.CharacterMovement
            if not p.aloft and dz > puppets.ALOFT_CM and valid(cmc) then
                p.aloft, p.groundZ, p.lowSince = true, cur.Z, nil
                pcall(function() cmc:SetMovementMode(5, 0) end)        -- (flying: no gravity on it)
                puppets.aloftCount = (puppets.aloftCount or 0) + 1
            end
            if p.aloft then
                if gz <= (p.groundZ or gz) + 80 then
                    p.lowSince = p.lowSince or clock
                else
                    p.lowSince = nil
                end
                if p.lowSince and clock - p.lowSince >= 1.0 then
                    p.aloft, p.lowSince = nil, nil
                    pcall(function() cmc:SetMovementMode(1, 0) end)    -- (walking again)
                else
                    local a = 1 - math.exp(-14.0 * dt)
                    pcall(function()
                        actor:K2_SetActorLocationAndRotation({ X = cur.X + dx * a, Y = cur.Y + dy * a, Z = cur.Z + dz * a },
                            { Pitch = 0.0, Yaw = t.Yaw, Roll = 0.0 }, false, {}, true)
                    end)
                    return
                end
            end
        end
        -- (1.9.2) Or above or below where it should be for a while (a boss come up out of the water stayed under it here:
        -- walking can't climb back up, 11-26).
        if math.abs(dz) > VERT_CM then
            p.vertSince = p.vertSince or clock
        else
            p.vertSince = nil
        end
        local offHeight = p.vertSince ~= nil and clock - p.vertSince >= VERT_S
        local soft = p.softUntil ~= nil and clock < p.softUntil      -- (1.9.18: just after a gap: eased, not rushed)
        if not attached and (dist > snapCm or math.abs(dz) > snapCm or offHeight) then
            local a = 1 - math.exp(-CATCH_UP * (soft and 0.5 or 1) * dt)
            actor:K2_SetActorLocationAndRotation({ X = cur.X + (gx - cur.X) * a, Y = cur.Y + (gy - cur.Y) * a,
                Z = cur.Z + (gz - cur.Z) * a }, { Pitch = 0.0, Yaw = t.Yaw, Roll = 0.0 }, false, {}, true)
            if not p.catching then
                p.catching = true
                puppets.catchUps = puppets.catchUps + 1
                puppets.noteSlide(p, dist, dz, dist <= snapCm, clock)
            end
            return
        end
        p.catching = nil
        local busy = clock < p.busyUntil
        if busy and clock >= (p.moveLookAt or 0) then
            p.moveLookAt = clock + MOVE_LOOK_S
            if clock > p.busySince + BUSY_S and not moving(p) then
                p.busyUntil = 0
                busy = false
            end
        end
        if busy then
            resumeMove(p, actor, addr, clock)
        end
        if busy and p.move and p.checkMoveAt and clock >= p.checkMoveAt then
            p.checkMoveAt = nil
            syncMove(p, actor, clock)
        end
        -- (Whatever CoopBossArmor says: a boss copy's own flinch at this player's hit always gives way to the host's boss,
        -- whose game decides when it flinches (its poise, its armour) and sends that flinch as a move. With the armour off
        -- the copy flinched at every blow of this player's, standing there while the host's boss attacked on, its blows
        -- landing with no swing to see (11-24, poise 300, armour off). puppets.BOSS_FLINCH_FROM_HOST = false: as before.)
        local armoured = api.scaling and api.scaling.copiesArmoured and api.scaling.copiesArmoured()
        if (armoured or puppets.BOSS_FLINCH_FROM_HOST ~= false) and clock >= (p.armourLookAt or 0) then
            p.armourLookAt = clock + RESUME_LOOK_S / 2
            armourCopy(p, actor, addr, clock, busy)
        end
        if attached then
            return
        end
        local lockedCm = p.boss and 350 or LOCKED_CM
        local busyCm = p.boss and 60 or BUSY_CM
        if busy then
            -- (The host's boss turns to its target through an attack's wind-up; its copy kept the way it
            -- faced when the move began, and lunged off the wrong way on this screen.)
            local yaw = actor:K2_GetActorRotation().Yaw
            local turn = (t.Yaw - yaw + 180) % 360 - 180
            if math.abs(turn) > 5.0 then
                local ta = 1 - math.exp(-BUSY_TURN * dt)
                actor:K2_SetActorRotation({ Pitch = 0.0, Yaw = yaw + turn * ta, Roll = 0.0 }, false)
            end
        end
        if busy and dist < lockedCm then
            if dist > busyCm then
                local a = 1 - math.exp(-BUSY_PULL * dt)
                actor:K2_SetActorLocation({ X = cur.X + dx * a, Y = cur.Y + dy * a, Z = cur.Z }, false, {}, true)
            end
            return
        end
        if not busy then
            local yaw = actor:K2_GetActorRotation().Yaw
            local turn = (t.Yaw - yaw + 180) % 360 - 180
            if math.abs(turn) > 1.0 then
                local ta = 1 - math.exp(-TURN_SHARE * dt)
                actor:K2_SetActorRotation({ Pitch = 0.0, Yaw = yaw + turn * ta, Roll = 0.0 }, false)
            end
        end
        local vx, vy = t.VX + dx * PULL, t.VY + dy * PULL
        local speed = math.sqrt(vx * vx + vy * vy)
        if speed > STILL then
            local cmc = actor.CharacterMovement
            if valid(cmc) then
                cmc.bOrientRotationToMovement = false
                cmc.MaxWalkSpeed = math.min(MAX_SPEED, speed)
            end
            actor:AddMovementInput({ X = vx / speed, Y = vy / speed, Z = 0.0 }, 1.0, false)
            if dist > NUDGE_CM then
                local na = 1 - math.exp(-NUDGE_SHARE * (soft and 0.5 or 1) * dt)
                actor:K2_SetActorLocation({ X = cur.X + dx * na, Y = cur.Y + dy * na,
                    Z = cur.Z + dz * na }, false, {}, true)
            end
        end
    end

    coop.frameTicks.puppets = function()
        local now = api.link.now()
        for addr, p in pairs(byAddr) do
            if not valid(p.actor) or game.isDead(p.actor) then
                byAddr[addr] = nil
                game.freeCopy(addr, true)
            else
                -- (1.9.1) A move of the host's held back while this copy flinched (handlers.A): played now, where the host
                -- is in it, its flinch's moment over.
                local d = p.deferA
                if d and os.clock() - (p.reactSince or 0) >= SMALL_REACT_S then
                    p.deferA = nil
                    local late = os.clock() - d.at
                    local n, ab, pa, po, af = d.rest:match("^(%S+) (%S+) (%S+) (%S+) (%S+)$")
                    po = tonumber(po)
                    -- (1.9.2) From where it began, not partway on: started partway, its lunge's root motion jerked the copy
                    -- forward ("small enemies teleport ... walking like Michael Jackson", 11-26).
                    if n and po and late < 1.5 then
                        p.replayingSince = d.at
                        pcall(coop.handlers.A, string.format("%s %s %s %.3f %s", n, ab, pa, po, af), d.from)
                        p.replayingSince = nil
                    end
                end
                if now >= p.aiAt then
                    p.aiAt = now + AI_EVERY_S
                    -- (1.9.1) Its flinches seen as they begin, not only as a move of the host's comes: a second flinch in the
                    -- same state as one long over read as old, and the host's move cut it at once.
                    local st = game.hitStateOf and game.hitStateOf(p.actor)
                    if st ~= p.reactState then
                        p.reactState, p.reactSince = st, os.clock()
                    end
                    p.brain = game.stopAI(p.actor, p.brain)
                    poiseFor(p)
                end
                if p.target then
                    steer(p, now, addr)
                end
            end
        end
    end

    -- (1.9.1) Every half minute, when anything moved: how the copies went, for the play log.
    local saidAt, said = 0, ""
    coop.extraTicks.puppetsLog = function()
        local now = os.clock()
        if now < saidAt then
            return
        end
        saidAt = now + 30
        if coop.isHost() then
            return
        end
        local line = string.format("Copies: %d enemy moves played here, %d not, %d held a moment for a flinch, %d with no copy;"
            .. " %d slid back into place (10-30 m off), %d jumped (further), %d blinked with a teleport, %d put in place as"
            .. " they began, %d stood on the ground for a move.", puppets.played, puppets.failed, puppets.held, puppets.noCopy,
            puppets.catchUps, puppets.jumps, puppets.blinks, puppets.placed, puppets.grounded or 0)
        if line ~= said then
            said = line
            log(line)
            -- (1.9.32) The ones with no copy here since the last line, most first.
            local list = {}
            for name, w in pairs(puppets.noCopyWhy) do
                list[#list + 1] = { name = name, n = w.n, why = w.why }
            end
            if #list > 0 then
                table.sort(list, function(a, b) return a.n > b.n end)
                local parts = {}
                for i = 1, math.min(6, #list) do
                    parts[i] = string.format("%s x%d (%s)", list[i].name, list[i].n, list[i].why)
                end
                log("Copies: moves with no copy here: " .. table.concat(parts, "; ") .. (#list > 6 and ("; " .. (#list - 6) .. " more") or "") .. ".")
                puppets.noCopyWhy = {}
            end
        end
        -- (1.9.35) Whose slides since the last line, most first: how far off, how far above or below, how many for height
        -- alone, its movement mode, and whether it is held in the air now.
        local sl = {}
        for name, s in pairs(puppets.slideStats) do
            sl[#sl + 1] = { name = name, s = s }
        end
        if #sl > 0 then
            table.sort(sl, function(a, b) return a.s.n > b.s.n end)
            local parts = {}
            for i = 1, math.min(6, #sl) do
                local s = sl[i].s
                parts[i] = string.format("%s x%d (up to %.0f m off, %+.0f m in height, %d for height alone, movement mode %s%s)",
                    sl[i].name, s.n, s.far / 100, s.dz / 100, s.height, tostring(s.mode), s.held and ", held in the air now" or "")
            end
            log("Copies: slid back into place since the last line: " .. table.concat(parts, "; ")
                .. (#sl > 6 and ("; " .. (#sl - 6) .. " more") or "") .. ".")
            puppets.slideStats = {}
        end
        if (puppets.retold or 0) ~= (puppets.retoldSaid or 0) then
            puppets.retoldSaid = puppets.retold
            log(string.format("Copies: %d times a body here was told as another of the host's enemies (the last %s).",
                puppets.retold, tostring(puppets.retoldLast)))
        end
        if (puppets.sceneAnim or 0) ~= (puppets.sceneAnimSaid or 0) then
            puppets.sceneAnimSaid = puppets.sceneAnim
            log(string.format("Copies: %d moves played as animations alone while a scene played (you or your partner"
                .. " watching: no blows from them).", puppets.sceneAnim))
        end
        -- (1.9.20) Each boss copy's moves: how many ran for real (blows and sounds), as an animation alone, refused.
        puppets.bossSaid = puppets.bossSaid or {}
        for name, bs in pairs(puppets.bossMoves) do
            local key = bs.real .. "/" .. bs.anim .. "/" .. bs.refused .. "/" .. (bs.react or 0)
            if puppets.bossSaid[name] ~= key then
                puppets.bossSaid[name] = key
                log(string.format("Boss copy %s: %d of its moves ran for real here (blows, sounds), %d as an animation alone"
                    .. " (no ability), %d refused; %d found by their animation; %d hit reactions, falls and deaths (played as"
                    .. " animations, as the game does).", name, bs.real, bs.anim, bs.refused, puppets.mapped or 0,
                    bs.react or 0))
            end
        end
    end

    function puppets.command()
        local n = 0
        for _ in pairs(byAddr) do
            n = n + 1
        end
        log(string.format("Puppets: %d following %s, attacks sent %d, played %d, failed %d, no copy here %d",
            n, coop.isHost() and "the guest's game" or "the host", puppets.attacks, puppets.played, puppets.failed, puppets.noCopy))
    end

    -- Someone started sync anew: the moves under way are news to them, so the next look sends them again.
    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        hostSeen = {}
        return syncStarted(...)
    end

    return puppets
end
