-- Boss shields, shared (1.8.1). A boss's blue shield bar is its own number (the Shield attribute, beside health and the
-- yellow posture bar), and the enemy lines never carried it: each world's shield fell only to that world's own player's
-- blows. One player broke it and the boss went down on their screen while the other's stood behind a full shield, and the
-- other's blows only wore down a shield that was never there for the first.
--
-- So the game that runs the enemy is the one whose shield counts. It tells its shield as it moves ("SH <enemy> <part
-- left>"), and the other world's copy follows it: down, up again as it comes back, and broken the game's own way (its
-- shield ability's OnShieldBroken) when the runner's breaks. A blow of this player's on a copy's shield is told to the
-- runner ("SD <enemy> <part taken>"), which takes it off its own: it can break the shield there, as a blow of its own
-- player's does. Parts of the shield's most, not points, so co-op's scaling of either world doesn't matter. Older versions
-- drop both events (unknown events are), so with one of those it stays as it was. Not in PvP or a match.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local LOOK_S = 0.1          -- shields looked at this often
    local MAX_LOOK_S = 4.0      -- an enemy with no shield looked at again this often (a shield can come with a phase)
    local SEND_GAP_S = 0.15     -- runner: a moving shield told at most this often
    local SEND_KEEP_S = 5.0     -- runner: and once in this long while it has one, for a partner just come
    local OWN_S = 0.6           -- follower: the runner's word this soon after a blow of this player's is from before it
    local OWN_HIT_S = 3.0       -- a drop is this player's blow if they moved this lately ...
    local OWN_HIT_CM = 6000     -- ... and stand this near
    local GHOST_S = 1.5         -- not if only the partner's figure swung lately (its swings replay here)
    local EPS = 0.002           -- a part of the most this small is no change
    local MAX_LOGS = 40

    local shields = { on = true, sent = 0, told = 0, taken = 0, followed = 0, broken = 0 }
    local maxSeen = {}          -- enemy address -> { max, at }: its shield's most when last looked at (0: none)
    local runner = {}           -- enemy name -> { part, at }: what this game last told of it
    local follow = {}           -- enemy name -> { last, ownAt, host, hostAt, breakDue }
    local logs = 0
    local nextLook = 0

    local function note(text)
        if logs < MAX_LOGS then
            logs = logs + 1
            log(text)
        end
    end

    local function active()
        return shields.on and net.enabled and not net.pvp and not net.arena and coop.linked()
    end

    -- Whether this game runs that enemy: the host all but those the guest's game runs (handover), a guest only those.
    local function runsHere(name)
        if coop.isHost() then
            return not net.guestRuns[name]
        end
        return net.mine[name] ~= nil and net.mine[name] ~= false
    end

    local function ownBlow(actor)
        if not game.localMoveRecent(OWN_HIT_S) then
            return false
        end
        if game.ghostMoveRecent and game.ghostMoveRecent(GHOST_S) and not game.localMoveRecent(GHOST_S) then
            return false
        end
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return false
        end
        local ok, d = pcall(function() return api.distance(actor:K2_GetActorLocation(), pawn:K2_GetActorLocation()) end)
        return ok and d ~= nil and d <= OWN_HIT_CM
    end

    -- Its shield as a part of its most, and its most; nil if it has none.
    local function partOf(actor)
        local cur, max = game.getShield(actor)
        if not (cur and max and max > 0) then
            return nil, nil
        end
        return math.max(0, math.min(1, cur / max)), max
    end

    local function breakHere(name, actor, why)
        local by = net.ghost
        if not valid(by) then
            local _, pawn = api.getPlayer1()
            by = pawn
        end
        game.setShield(actor, 0)
        local how = game.breakShieldAsGame(actor, valid(by) and by or nil)
        shields.broken = shields.broken + 1
        note(string.format("Shield of %s broken here: %s (%s).", name, why, how or "its bar only: no shield ability"))
    end

    local function lookRunner(name, actor, part, now)
        local r = runner[name]
        local was = r and r.part
        local changed = was == nil or math.abs(part - was) > EPS
        local broke = was ~= nil and was > EPS and part <= EPS
        if r == nil or broke or (changed and now - r.at >= SEND_GAP_S) or now - r.at >= SEND_KEEP_S then
            coop.sendEvent("SH", name, string.format("%.4f", part))
            shields.sent = shields.sent + 1
            runner[name] = { part = part, at = now }
            if broke then
                note("Shield of " .. name .. " broke in this world: told the other player.")
            end
        end
    end

    local function lookFollower(name, actor, part, max, now)
        local f = follow[name]
        if f == nil then
            f = { last = part }
            follow[name] = f
        end
        -- This player's blow on it: told to the runner, whose shield is the one that counts.
        local drop = f.last - part
        if drop > EPS and f.max == max then
            if ownBlow(actor) then
                coop.sendEvent("SD", name, string.format("%.4f", drop))
                shields.told = shields.told + 1
                f.ownAt = now
            end
        end
        f.max = max
        if f.host ~= nil then
            if f.breakDue then
                f.breakDue = nil
                if part > EPS then
                    breakHere(name, actor, "the other world's broke")
                    part = 0
                end
            elseif math.abs(part - f.host) > EPS and now - (f.ownAt or -1e9) > OWN_S then
                -- (Down to it, or up to it as it comes back. Broken here by this player's own blow with the runner's still
                -- up: left to the runner's break, told by that blow, unless the runner's is near full again.)
                if not (part <= EPS and f.host > EPS and f.host < 0.9 and now - (f.ownAt or -1e9) < 3.0) then
                    game.setShield(actor, f.host * max)
                    part = f.host
                    shields.followed = shields.followed + 1
                end
            end
        end
        f.last = part
    end

    -- (1.8.2) What became of the posture of blows on a partner's boss, every 30 s while it moves: the play log's word on
    -- whether a guest's blows wear the host's yellow bar down.
    local postureSaid, postureAt = "", 0
    local function notePosture(now)
        if now < postureAt then
            return
        end
        postureAt = now + 30
        local st = net.stats or {}
        local said = coop.isHost()
            and string.format("Boss posture from the partner's blows: %d taken, %d refused (its break or recovery).",
                st.partnerPostureTaken or 0, st.partnerPostureRefused or 0)
            or string.format("Boss posture of this player's blows: %d told to the host, %d held back (its break or recovery).",
                st.postureTold or 0, st.postureHeld or 0)
        if said ~= postureSaid then
            postureSaid = said
            log(said)
        end
    end

    coop.extraTicks.shields = function()
        local now = os.clock()
        if now < nextLook then
            return
        end
        nextLook = now + LOOK_S
        if net.enabled then
            notePosture(now)
        end
        if not active() then
            return
        end
        for name, actor in pairs(coop.enemies()) do
            if valid(actor) and not game.isDead(actor) then
                local addr = actor:GetAddress()
                local seen = maxSeen[addr]
                if seen == nil or (seen.max <= 0 and now - seen.at >= MAX_LOOK_S) then
                    local _, max = game.getShield(actor)
                    seen = { max = max or 0, at = now }
                    maxSeen[addr] = seen
                end
                if seen.max > 0 then
                    local part, max = partOf(actor)
                    if part == nil then
                        seen.max, seen.at = 0, now
                    elseif runsHere(name) then
                        follow[name] = nil
                        lookRunner(name, actor, part, now)
                    else
                        runner[name] = nil
                        lookFollower(name, actor, part, max, now)
                    end
                end
            end
        end
    end

    -- Follower: the runner's shield, as a part of its most.
    coop.handlers.SH = function(rest, from)
        if net.party and not coop.isHost() and from ~= nil then
            return      -- (in a party only the host's word: another guest's, passed on, is not)
        end
        local name, part = (rest or ""):match("^(%S+) (%S+)$")
        part = tonumber(part)
        if not (name and part and part == part and part >= 0 and part <= 1) or not active() or runsHere(name) then
            return
        end
        local f = follow[name]
        if f == nil then
            f = {}
            follow[name] = f
            local actor = coop.enemies()[name]
            f.last = valid(actor) and partOf(actor) or part
        end
        if part <= EPS and (f.host == nil or f.host > EPS) then
            f.breakDue = true
        end
        f.host, f.hostAt = part, os.clock()
    end

    -- Runner: a partner's blow on its copy's shield, taken off this one's.
    coop.handlers.SD = function(rest, from)
        local name, part = (rest or ""):match("^(%S+) (%S+)$")
        part = tonumber(part)
        if not (name and part and part == part and part > 0 and part <= 1) or not active() or not runsHere(name) then
            return
        end
        local actor = coop.enemies()[name]
        if not (valid(actor) and not game.isDead(actor)) then
            return
        end
        local now_, max = partOf(actor)
        if not now_ or now_ <= EPS then
            return      -- (none, or broken already)
        end
        local left = math.max(0, now_ - part)
        shields.taken = shields.taken + 1
        if left <= EPS then
            breakHere(name, actor, "the other player's blow")
        else
            game.setShield(actor, left * max)
        end
    end

    -- A new world: what was told of the old one's enemies is nothing now.
    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        maxSeen, runner, follow = {}, {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return shields
end
