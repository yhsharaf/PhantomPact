-- Real hits (1.9). A partner's blow on an enemy was a number: the guest's game measured what its blow took from its copy
-- and the host's game wrote that into its own enemy's health and posture. A number written skips every rule the game
-- weighs a blow by: a boss's invulnerability till its stagger (Gu Wanyue), its stagger itself when the bar runs out, its
-- shield, its phases. Each boss with a rule of its own came out wrong in a way of its own.
--
-- So on the host the partner's figure swings for real, as it already does in PvP (pvp.lua): their attack, sent as the
-- ability it is (M), is played on their figure here, and its blade lands through the game's own combat, by the partner's
-- own attack numbers (ST, below). The number their game sends for the same blow (D, SD) is let go only once the real blade
-- is seen to have landed here: the enemy losing about that much as the figure swings by it (lookSwings, pair). A swing
-- that met nothing here (the figure a step off) lands nothing, and its number counts as before; so does a killing blow and
-- a finishing move, which keep their own careful ways. The look of the figure's moves stays the montages' (moves.lua),
-- which play every move the right way: a montage already playing there by the swing isn't started over.
--
-- (1.9.1) The guest's game tells its swings in co-op too (frameTicks.realhitsMoves): in 1.9 only a PvP match did, and
-- no swing was ever played for real ("0 swings" all of the session of 11-25).
--
-- Not in PvP or a match (pvp.lua has its own). realhits.on = false (or "realhits off" in cmd.txt) goes back to the
-- numbers alone.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local WINDOW_S = 0.8        -- a number told this soon after their figure's real swing is that swing's
    local LOOK_S = 0.05         -- their figure's running moves looked at this often
    local STAT_S = 3.0          -- this player's attack numbers looked at, and told when they moved, this often
    local SUMMARY_S = 30
    -- Not swings: what moves a figure, guards or uses a thing. A figure that dodged or drank for real here would go where
    -- its steering doesn't put it, or use up what isn't the partner's.
    local NOT_SWINGS = { "Dodge", "Dash", "Defence", "Stance", "Jump", "Climb", "Execution", "Medicine", "Drink", "Interact",
        "Revive", "Sit", "SwitchWeapon", "Equip", "Sprint", "Roll", "HitReact", "Hitreact", "Dead", "Death", "Respawn",
        "Gourd", "Lock", "Item", "Mount", "Ladder", "Swim", "Rest" }
    -- The attack numbers a figure's blows are weighed by: the partner's own.
    -- (1.9.16: and their Phantom Edge charges, SpiritShadow and its most (talents raise it: GE_Talent_IncreaseShachiWeapon-
    -- MaxCount). Every edge move costs one (Bullet Instant Cost 1) and plays its failed version without (BP_ShachiAbility_Base:
    -- Bullet Enough, Failed_R/L): their figure had this player's own count from when it was made, and ran dry. Exactly theirs.)
    local STAT_EXACT = { Attack = true, ShachiAttack = true, SpiritShadow = true, SpiritShadow_Max = true,
        -- (1.9.17: and their fighting energy and ultimate charge: 423 of their moves cost Shachi (Shachi Cost, Min, Mul in
        -- the moves' files), one the ultimate charge. Their figure here never had theirs: the first copy skips Shachi.)
        Shachi = true, Shachi_Max = true, UltimateCharge = true, UltimateCharge_Max = true,
        UltimateChargeCount = true, UltimateChargeCount_Max = true,
        -- (1.9.22: and their most health: a boss's blow on their figure is cut at the figure's health (its floor is 1),
        -- and a blow by a share of the most is a share of theirs. figurehits.lua.)
        Health_Max = true }
    -- (1.9.17: their status build-up, Frost_/Ignite_/Bleed_/Electrified_/Water_/Thunder_Accumulation, what accessories change
    -- (GE_Accessory_Frost_Lv2 ...): their figure's real blows build an enemy's status as theirs do, not as this player's.)
    local STAT_SUFFIX = { "_Accumulation" }
    -- (1.9.15: and DealtReductionMultiplier_*, 22 of them, what accessories, curses and their modifier effects change
    -- (GE_MA_DealtReductionMultiplier_*): their figure's real blows here weighed as their own build weighs them.)
    -- (1.9.22: and their defence, Resistance_* and the Taken*Multiplier_* of each kind (CharacterBasics' attribute set):
    -- a boss's real blow on their figure is weighed by the game as on them, and that is what reaches them (figurehits.lua).
    -- Their figure had this player's own from its first block.)
    local STAT_PREFIX = { "Amplification_", "DealtVulnerabilityMultiplier_", "DealtReductionMultiplier_",
        "Resistance_", "TakenAdditiveMultiplier_", "TakenVulnerabilityMultiplier_", "TakenReductionMultiplier_" }

    local REACH_CM = 900        -- an enemy this near their swinging figure is watched for the real blows it takes
    local MATCH = 0.3           -- a drop within this share of the number told is that blow
    local PAIR_S = 0.6          -- a drop and a number this far apart in time are not one blow
    local HOLD_S = 0.35         -- a number told before their figure's blade got there waits this long for it
    local TAIL_S = 0.3          -- (1.9.2) their figure's swing watched this long after it ends
    local LOOSE_S = 0.35        -- (1.9.2) a drop not the told amount is theirs only this near in time

    local rh = { on = true, dropped = 0, kept = 0, swings = 0, topped = 0, waited = 0 }
    local watched = {}          -- host: enemy address -> { name, actor, hp, po, sh, drops = { { at, hp, po, sh, mine } } }
    local held = {}             -- host: numbers of theirs waiting a moment for the real blow they were
    local nextLook, nextStat, nextSummary, saidSummary = 0, 0, 0, ""
    local statSig = nil
    local statSentAt = -1e9
    local statted = {}          -- host: figure address -> true once given a stat block

    local function active()
        return rh.on and net.enabled and not net.pvp and not net.arena and coop.linked()
    end

    function rh.isSwing(pathOrName)
        local name = tostring(pathOrName):match("([^.]+)$") or ""
        if not (game.isMoveName and game.isMoveName(name)) then
            return false
        end
        for _, w in ipairs(NOT_SWINGS) do
            if name:find(w, 1, true) then
                return false
            end
        end
        return true
    end

    local function notSwing(path)
        return not rh.isSwing(path)
    end

    -- moves.lua: an ability of the partner's (M) the host's figure should play for real here.
    function rh.wants(rest)
        if not (active() and coop.isHost()) then
            return false
        end
        local path = (rest or ""):match("^(%S+)")
        return path ~= nil and rh.isSwing(path)
    end

    local function isStat(name)
        if STAT_EXACT[name] then
            return true
        end
        for _, p in ipairs(STAT_PREFIX) do
            if name:sub(1, #p) == p then
                return true
            end
        end
        for _, s in ipairs(STAT_SUFFIX) do
            if #name > #s and name:sub(-#s) == s then
                return true
            end
        end
        return false
    end

    -- Guest (and host alike, for a party's figures): this player's attack numbers, told when they move.
    local function tellStats(now)
        if now < nextStat then
            return
        end
        nextStat = now + STAT_S
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local parts = {}
        pcall(function()
            local set = pawn.AttributeSetBase
            set:GetClass():ForEachProperty(function(prop)
                local name = prop:GetFName():ToString()
                if isStat(name) then
                    pcall(function()
                        local v = set[name].CurrentValue
                        if type(v) == "number" and v == v and math.abs(v) < 1e7 then
                            parts[#parts + 1] = name .. "=" .. string.format("%.3f", v)
                        end
                    end)
                end
            end)
        end)
        if #parts == 0 then
            return
        end
        table.sort(parts)
        local sig = table.concat(parts, ",")
        if sig ~= statSig or now - statSentAt >= 30 then     -- (and again now and then, for a host just come)
            statSig, statSentAt = sig, now
            -- (1.9.15: in pieces of at most 560 characters, as the bag and flow events are kept (600): with the 22
            -- reduction numbers the whole block came to about 3000. Each piece is taken on its own, merged there.)
            local piece = {}
            local size = 0
            for _, p in ipairs(parts) do
                if size + #p + 1 > 560 and #piece > 0 then
                    coop.sendEvent("ST", table.concat(piece, ","))
                    piece, size = {}, 0
                end
                piece[#piece + 1] = p
                size = size + #p + 1
            end
            if #piece > 0 then
                coop.sendEvent("ST", table.concat(piece, ","))
            end
        end
    end

    -- Host: a figure's stat block. First this player's whole block (a figure is made an empty shell: its blows weighed by
    -- nothing), then the partner's attack numbers over it.
    local function giveStats(ghost, stats)
        local addr = ghost:GetAddress()
        local _, pawn = api.getPlayer1()
        if not statted[addr] and valid(pawn) then
            statted[addr] = true
            pcall(function()
                local src, dst = pawn.AttributeSetBase, ghost.AttributeSetBase
                src:GetClass():ForEachProperty(function(prop)
                    local name = prop:GetFName():ToString()
                    pcall(function()
                        local a = src[name]
                        if type(a) == "userdata" and a.BaseValue ~= nil and name ~= "Health" and name ~= "Shachi" then
                            dst[name].BaseValue = a.BaseValue
                            dst[name].CurrentValue = a.CurrentValue
                        end
                    end)
                end)
                dst.Health_Min.BaseValue, dst.Health_Min.CurrentValue = 1, 1
            end)
        end
        if stats then
            pcall(function()
                local dst = ghost.AttributeSetBase
                for name, v in pairs(stats) do
                    pcall(function()
                        dst[name].BaseValue = v
                        dst[name].CurrentValue = v
                    end)
                end
            end)
        end
    end

    coop.handlers.ST = function(rest, from)
        if not coop.isHost() or net.pvp or net.arena then
            return
        end
        local got = {}
        for name, v in (rest or ""):gmatch("([%w_]+)=([%-%d%.e]+)") do
            v = tonumber(v)
            if isStat(name) and v and v == v and math.abs(v) < 1e7 then
                got[name] = v
            end
        end
        if next(got) == nil then
            return
        end
        local p = coop.peerOf and coop.peerOf(from) or net
        if not p then
            return
        end
        local first = p.realStats == nil
        p.realStats = p.realStats or {}         -- (1.9.15: merged, the block comes in pieces)
        for name, v in pairs(got) do
            p.realStats[name] = v
        end
        if valid(p.ghost) then
            giveStats(p.ghost, got)
        end
        if first then
            log(string.format("Real hits: the partner's attack numbers on their figure (attack %.0f).", got.Attack or -1))
        end
    end

    -- Host: their figure's running swing, looked at often: the enemies near it while it runs are watched for what they
    -- lose, look by look (each look's drop is mostly one blow), so a number of theirs (D, SD) can be paired with the real
    -- blow it was. (1.9 let go every number told within a moment of a swing, landed or not: had it run, a swing that met
    -- nothing here, their figure a step off, threw their blow away. It never ran: their game sent no moves in co-op.)
    -- A drop paired: the number is let go, or what the real blow fell short of it by is still taken (their figure's
    -- blow weighed by the game can come out under what their game weighed). Unpaired: the number counts as told.
    -- (Not a fixed swing window: a drop while this player swung at the same enemy is this player's as likely, and is only
    -- taken for theirs when it is the told amount near enough.)
    local function sampleEnemy(w, now, mine)
        local hp = game.getHealth(w.actor)
        local po = game.getPosture and game.getPosture(w.actor) or nil
        local cur, max = nil, nil
        if game.getShield and now >= (w.shieldAskAt or 0) then
            cur, max = game.getShield(w.actor)
            if not (max and max > 0) then
                w.shieldAskAt = now + 3.0             -- (one with none asked again only now and then: a phase can bring one)
            end
        end
        local sh = (cur and max and max > 0) and cur / max or nil
        local d = { at = now, mine = mine, hp = 0, po = 0, sh = 0 }
        if w.hp and hp and hp < w.hp - 0.5 then
            d.hp = w.hp - hp
        end
        if w.po and po and po < w.po - 0.5 then
            d.po = w.po - po
        end
        if w.sh and sh and sh < w.sh - 0.0005 then
            d.sh = w.sh - sh
        end
        w.hp, w.po, w.sh = hp, po, sh
        if d.hp > 0 or d.po > 0 or d.sh > 0 then
            if #w.drops >= 12 then
                table.remove(w.drops, 1)
            end
            w.drops[#w.drops + 1] = d
        end
        while w.drops[1] and now - w.drops[1].at > 2.0 do
            table.remove(w.drops, 1)
        end
    end

    local function lookSwings(now)
        local spots = {}
        for _, p in ipairs(coop.partners()) do
            local ghost = p.ghost
            if valid(ghost) and not p.ghostHidden then
                if not statted[ghost:GetAddress()] then
                    giveStats(ghost, p.realStats)
                end
                local path = game.activeAbility and game.activeAbility(ghost, notSwing)
                if path then
                    if now - (p.realSwingAt or -1e9) > WINDOW_S then
                        rh.swings = rh.swings + 1
                    end
                    p.realSwingAt = now
                end
                -- (1.9.2) Watched while the swing runs and a moment after, not the whole 0.8 s: a drop of this player's
                -- own in that tail was taken for the partner's real blow.
                if now - (p.realSwingAt or -1e9) <= TAIL_S then
                    local at = nil
                    pcall(function() at = ghost:K2_GetActorLocation() end)
                    if at then
                        spots[#spots + 1] = at
                    end
                end
            end
        end
        local _, pawn = api.getPlayer1()
        local me = nil
        -- (1.9.2) This player's own move as long as its blows can land (a combo's hits come a second and more after it
        -- starts): within 0.5 s only, this player's own later hits read as the partner's, the partner's number let go for
        -- them, and the enemy's health came out above the guest's ("healed on the host" 8 times, 11-26).
        if valid(pawn) and game.localMoveRecent and game.localMoveRecent(1.5) then
            pcall(function() me = pawn:K2_GetActorLocation() end)
        end
        local seen = {}
        -- (1.9.2) The enemies near enough to matter listed twice a second, not walked whole each look: the walk, with a
        -- shield read on each, was 70 ms stalls on the host (11-26).
        if #spots > 0 and now >= (rh.nearAt or 0) then
            rh.nearAt = now + 0.5
            rh.nearList = {}
            for name, actor in pairs(coop.enemies()) do
                if valid(actor) then
                    local x, y, z = game.where(actor, actor:GetAddress())
                    if x then
                        for _, s in ipairs(spots) do
                            local dx, dy, dz = x - s.X, y - s.Y, z - s.Z
                            if dx * dx + dy * dy + dz * dz <= (REACH_CM + 1500) ^ 2 then
                                rh.nearList[name] = actor
                                break
                            end
                        end
                    end
                end
            end
        end
        if #spots > 0 then
            for name, actor in pairs(rh.nearList or {}) do
                if valid(actor) and not game.isDead(actor) then
                    local addr = actor:GetAddress()
                    local x, y, z = game.where(actor, addr)
                    if x then
                        for _, s in ipairs(spots) do
                            local dx, dy, dz = x - s.X, y - s.Y, z - s.Z
                            if dx * dx + dy * dy + dz * dz <= REACH_CM * REACH_CM then
                                local w = watched[addr]
                                if not w or w.name ~= name then
                                    w = { name = name, actor = actor, drops = {} }
                                    watched[addr] = w
                                end
                                local mine = false
                                if me then
                                    local mx, my = x - me.X, y - me.Y
                                    mine = mx * mx + my * my <= REACH_CM * REACH_CM
                                end
                                sampleEnemy(w, now, mine)
                                seen[addr] = true
                                break
                            end
                        end
                    end
                end
            end
        end
        -- (One out of reach or its swing over: its looks start again from nothing, so a drop meanwhile is no one's. Its
        -- drops are kept a little, for a number on its way.)
        for addr, w in pairs(watched) do
            if not seen[addr] then
                w.hp, w.po, w.sh = nil, nil, nil
                if not w.drops[1] or now - w.drops[#w.drops].at > 2.0 then
                    watched[addr] = nil
                end
            end
        end
    end

    -- The drop a number of theirs was: the nearest in time and amount, not used yet. kind: "hp", "po" or "sh". A drop
    -- with this player in a move by it is taken only when it is the amount near enough (it may be this player's own).
    local function pair(name, kind, n, at)
        local actor = coop.enemies()[name]
        local w = valid(actor) and watched[actor:GetAddress()] or nil
        if not w or not (n and n > 0) then
            return nil
        end
        local used = "used_" .. kind
        local tol = math.max(MATCH * n, kind == "sh" and 0.005 or 2)
        local best, bestScore = nil, nil
        for _, d in ipairs(w.drops) do
            local dn = d[kind]
            if not d[used] and dn > 0 and math.abs(d.at - at) <= PAIR_S then
                local close = math.abs(dn - n) <= tol
                -- (Not the told amount: taken only when no move of this player's was by it, and close in time.)
                if close or (not d.mine and math.abs(d.at - at) <= LOOSE_S) then
                    local score = math.abs(dn - n) / n + math.abs(d.at - at) + (d.mine and 1 or 0) + (close and 0 or 2)
                    if not best or score < bestScore then
                        best, bestScore = d, score
                    end
                end
            end
        end
        if best then
            best[used] = true
            return best
        end
        return nil
    end

    -- Whether a number of theirs on this enemy can still meet its real blow: their figure swinging by it now.
    local function mayCome(name, from, now)
        local p = coop.peerOf and coop.peerOf(from) or net
        local actor = coop.enemies()[name]
        return p ~= nil and now - (p.realSwingAt or -1e9) <= WINDOW_S and valid(actor) and watched[actor:GetAddress()] ~= nil
    end

    local function fmt(v)
        return string.format("%.1f", math.max(0, v))
    end

    local onD = coop.handlers.D
    -- (1.9.2c) What a number of theirs just took here, written by hand, is no real blow: the looks start again from
    -- where it left the enemy. Left in, the next number of theirs, the same blow's worth, was paired with it and let go,
    -- every other blow of theirs lost when their figure's swings met nothing here.
    local function absorb(name)
        local actor = coop.enemies()[name]
        local w = valid(actor) and watched[actor:GetAddress()] or nil
        if w then
            w.hp = game.getHealth(actor)
            w.po = game.getPosture and game.getPosture(actor) or nil
            if w.sh ~= nil and game.getShield then
                local cur, max = game.getShield(actor)
                w.sh = (cur and max and max > 0) and cur / max or nil
            end
        end
    end

    local function forwardD(rest, from, extra, name)
        onD(rest, from, table.unpack(extra))
        absorb(name)
    end

    -- A number of theirs (D) against the real blow: true when it was the blow (let go), or the rest as a number still owed.
    local function settleD(h, now, final)
        local d = pair(h.name, h.amount > 0 and "hp" or "po", h.amount > 0 and h.amount or h.posture, h.at)
        if not d then
            if not final then
                return false
            end
            rh.kept = rh.kept + 1
            forwardD(h.rest, h.from, h.extra, h.name)
            return true
        end
        local realHp, realPo = d.hp, d.po
        -- (1.9.2) What the real blow took is theirs, for whom the enemy fights (game.partnerHit, as coop.lua's D does): let
        -- go without it, every enemy weighed the guest as doing nothing and went for the host alone, the boss too (11-26:
        -- the guest 90 s by the boss untouched, the host dragged down to 91 health).
        local actor = coop.enemies()[h.name]
        if valid(actor) and game.partnerHit and realHp > 0 then
            game.partnerHit(actor:GetAddress(), h.from, realHp)
        end
        local leftHp = h.amount - realHp
        local leftPo = h.posture - realPo
        if leftHp <= math.max(1, h.amount * MATCH) and leftPo <= math.max(1, h.posture * MATCH) then
            rh.dropped = rh.dropped + 1
            if api.heals and api.heals.noteHit then
                api.heals.noteHit(h.name)
            end
            return true
        end
        -- (Short of it: the rest, as their game weighed the blow.)
        rh.topped = rh.topped + 1
        local rest = h.name .. " " .. fmt(leftHp) .. " " .. fmt(leftPo) .. " " .. (h.lethal ~= "" and h.lethal or "-") .. h.more
        forwardD(rest, h.from, h.extra, h.name)
        return true
    end

    coop.handlers.D = function(rest, from, ...)
        -- (1.9.2c) When the partner last struck each enemy, kept for whom it fights and who runs it (coop.lua's
        -- handover keeps one with the guest's game while they're at it), whatever becomes of the number here.
        if coop.isHost() and type(rest) == "string" then
            local struck = rest:match("^(%S+)")
            if struck then
                net.partnerHitAt = net.partnerHitAt or {}
                net.partnerHitAt[struck] = os.clock()
            end
        end
        if active() and coop.isHost() and type(rest) == "string" then
            local name, amount, posture, lethal, more = rest:match("^(%S+) (%S+)%s*(%S*)%s*(%S*)(.*)$")
            amount, posture = tonumber(amount), tonumber(posture) or 0
            -- (1.9.2c) A blow that broke their copy (its break tag) goes as told, whole: let go, its break never came here.
            if name and amount and lethal ~= "L" and lethal ~= "X" and (amount > 0 or posture > 0)
                and amount == amount and posture == posture and not rest:find("Break", 1, true) then
                local now = os.clock()
                local h = { name = name, amount = amount, posture = posture, lethal = lethal or "", more = more or "",
                    rest = rest, from = from, extra = { ... }, at = now }
                if settleD(h, now, false) then
                    return
                end
                if mayCome(name, from, now) and #held < 64 then
                    h.untilAt = now + HOLD_S
                    held[#held + 1] = h
                    rh.waited = rh.waited + 1
                    return
                end
                rh.kept = rh.kept + 1
                forwardD(rest, from, { ... }, name)
                return
            end
            rh.kept = rh.kept + 1
            local r = onD(rest, from, ...)
            absorb(name or rest:match("^(%S+)") or "")
            return r
        end
        return onD(rest, from, ...)
    end

    -- A blow of theirs on a shield (SD, shields.lua) against the real one the same way: let go when the figure's blade
    -- took as much off this one's shield, the rest taken when it took less.
    local onSD = coop.handlers.SD
    if onSD then
        coop.handlers.SD = function(rest, from, ...)
            if active() and coop.isHost() and type(rest) == "string" then
                local name, part = rest:match("^(%S+) (%S+)$")
                part = tonumber(part)
                if name and part and part == part and part > 0 then
                    local now = os.clock()
                    local d = pair(name, "sh", part, now)
                    if d then
                        local left = part - d.sh
                        if left <= math.max(0.005, part * MATCH) then
                            rh.dropped = rh.dropped + 1
                            return
                        end
                        local r = onSD(name .. " " .. string.format("%.4f", left), from, ...)
                        absorb(name)
                        return r
                    end
                    local r = onSD(rest, from, ...)
                    absorb(name)
                    return r
                end
            end
            return onSD(rest, from, ...)
        end
    end

    -- Numbers waiting for their blade: paired as it lands, or counted as told once it's clearly not coming.
    local function settleHeld(now)
        local i = 1
        while i <= #held do
            local h = held[i]
            if settleD(h, now, now >= h.untilAt or not active()) then
                table.remove(held, i)
            else
                i = i + 1
            end
        end
    end

    -- Guest: this player's swings as the moves they are (M), every frame, for their figure on the host to swing for real.
    -- Only the swings: the rest of what the watcher would tell (a guard's timing, an item's look) is PvP's, and co-op has
    -- its own ways for those.
    local function sendSwing(kind, path, ...)
        if kind == "M" and rh.isSwing(path) then
            coop.sendEvent(kind, path, ...)
        end
    end

    -- (1.9.2) Not every frame: the watcher walks all of this player's abilities, and every frame it was most of the mod's
    -- time and 40-60 ms stalls (11-26: the mod's time a second doubled, 30 hitches). A swing starts a montage: looked at
    -- as this player's montage changes, and a few frames after, and twice a second besides; not just after a respawn.
    local lastMontage, lookFrames, nextIdleLook, upAt = nil, 0, 0, 0
    coop.frameTicks.realhitsMoves = function()
        if not active() or coop.isHost() then
            return
        end
        local pawn = coop.localPawn and coop.localPawn()
        if not (valid(pawn) and game.watchLocalPlayer) or game.isDead(pawn) then
            upAt = os.clock() + 3.0
            return
        end
        local now = os.clock()
        if now < upAt then
            return
        end
        local m = nil
        pcall(function()
            local anim = api.moves and api.moves.animOf(pawn)
            local cur = anim and anim:GetCurrentActiveMontage()
            m = (cur and cur:IsValid()) and cur:GetAddress() or false
        end)
        if m ~= lastMontage then
            lastMontage, lookFrames = m, 4
        end
        if lookFrames > 0 or now >= nextIdleLook then
            lookFrames = math.max(0, lookFrames - 1)
            nextIdleLook = now + 0.5
            game.watchLocalPlayer(pawn, sendSwing)
        end
    end

    coop.extraTicks.realhits = function()
        local now = os.clock()
        if #held > 0 then
            settleHeld(now)
        end
        if now < nextLook then
            return
        end
        nextLook = now + LOOK_S
        if not active() then
            return
        end
        if not coop.isHost() then
            tellStats(now)
        else
            lookSwings(now)
            if now >= nextSummary then
                nextSummary = now + SUMMARY_S
                local said = string.format("Real hits: %d swings of the partner's figure; %d of their blows landed here for real"
                    .. " (their numbers let go), %d landed short (the rest taken), %d counted as told (no real blow met them),"
                    .. " %d waited for the blade.", rh.swings, rh.dropped, rh.topped, rh.kept, rh.waited)
                if said ~= saidSummary then
                    saidSummary = said
                    log(said)
                end
            end
        end
    end

    -- "realhits on|off" in cmd.txt.
    function rh.command(args)
        local word = tostring(args or ""):lower():match("%S+")
        if word == "off" then
            rh.on = false
        elseif word == "on" then
            rh.on = true
        end
        log(string.format("Real hits %s: %d swings landed through the game, %d numbers let go, %d counted.",
            rh.on and "on" or "off", rh.swings, rh.dropped, rh.kept))
    end

    -- A new world or partner: their numbers told again, every figure given its block again.
    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        statSig, statted, watched, held = nil, {}, {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return rh
end
