-- Seen or hidden (1.9.2). A boss that hides itself (the fish brothers' dive into the water) hides by its own move; its
-- copy on a guest's screen plays the dive, but what shows it again isn't always a move the copy plays, and it stayed
-- hidden there for the rest of the fight (11-26: "boss when goes under water and comes doesnt appear to me").
--
-- Host: a boss's hidden state (the actor's, or its body's) told as it changes, and again now and then: VIS <name> <0|1>.
-- Guest: its copy kept so: shown when the host's is, hidden when it is.
--
-- And (1.9.2b) the partner's figure crouches as they do (CR).
--
-- visible.on = false turns it off.

return function(api)
    local valid, game = api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local LOOK_S = 0.25
    local AGAIN_S = 3.0

    local vis = { on = true, shown = 0, hid = 0, said = {} }
    local told = {}             -- host: name -> { hidden, at }
    local wanted = {}           -- guest: name -> hidden (true/false), as the host's is
    local lookAt = 0

    local function active()
        return vis.on and net.enabled and not net.pvp and not net.arena and coop.linked()
    end

    local function hiddenNow(actor)
        local hidden = false
        pcall(function()
            if actor.bHidden == true then
                hidden = true
            end
        end)
        if not hidden then
            pcall(function()
                local mesh = actor.Mesh
                if mesh and mesh:IsValid() and mesh:IsVisible() == false then
                    hidden = true
                end
            end)
        end
        return hidden
    end

    -- (1.9.25) Its body and the actors held on it (its weapon) shown, each part as the game set it: never passed down to
    -- the parts the game keeps hidden. Passed down (SetVisibility(.., true)), the hidden collision and trace boxes on its
    -- weapon came on too: the red "dev" square in its hand, after a dive and as a guest joined with E (11-28).
    local function setHidden(actor, hidden)
        pcall(function() actor:SetActorHiddenInGame(hidden) end)
        pcall(function()
            local mesh = actor.Mesh
            if mesh and mesh:IsValid() then
                mesh:SetVisibility(not hidden, false)
                mesh:SetHiddenInGame(hidden, false)
            end
        end)
        pcall(function()
            local held = {}
            local got = actor:GetAttachedActors(held, true, false)
            if type(got) == "table" and #got > 0 then
                held = got
            end
            for i = 1, #held do
                pcall(function()
                    local a = held[i]
                    if type(a) ~= "userdata" or not a.IsValid then
                        a = a:get()
                    end
                    if a and a:IsValid() then
                        a:SetActorHiddenInGame(hidden)
                    end
                end)
            end
        end)
    end

    -- (1.9.25) Hidden by the game's own effect (a dive, GE_Dive, now on the copy as on the host's: pbz.lua's
    -- MIRROR_EFFECTS): the game shows it again as that goes, not this.
    local INVIS = { TagName = nil }
    local function gameHides(actor)
        local hides = false
        pcall(function()
            if INVIS.TagName == nil then
                INVIS.TagName = FName("CharacterState.Invisible")
            end
            local asc = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
                :GetAbilitySystemComponent(actor)
            hides = asc ~= nil and asc:IsValid() and (tonumber(asc:GetGameplayTagCount(INVIS)) or 0) > 0
        end)
        return hides
    end

    local bossOf = {}           -- address -> whether a boss (asked once a body)
    local function isBoss(actor)
        local addr = actor:GetAddress()
        if bossOf[addr] == nil then
            local ok, b = pcall(function() return game.isBoss and game.isBoss(actor, addr) end)
            bossOf[addr] = (ok and b) and true or false
        end
        return bossOf[addr]
    end

    -- (1.9.29) Each PC for the bosses its game runs (the host's, or the guest's, net.mine), and each keeps its copies of the
    -- other's: a boss the guest's game ran showed hidden on the host's screen after a dive ("for my friend sometimes he is
    -- invisible", 11-28), as only the host ever told.
    local function runsHere(name)
        if coop.isHost() then
            return not net.guestRuns[name]
        end
        return net.mine ~= nil and net.mine[name] == true
    end

    local function hostLook(now)
        for name, actor in pairs(coop.enemies()) do
            if runsHere(name) and valid(actor) and not game.isDead(actor) and isBoss(actor) then
                local h = hiddenNow(actor)
                local t = told[name]
                if not t or t.hidden ~= h or now - t.at >= AGAIN_S then
                    told[name] = { hidden = h, at = now }
                    coop.sendEvent("VIS", name, h and 1 or 0)
                end
            end
        end
    end

    local function guestLook()
        for name, hidden in pairs(wanted) do
            local actor = coop.enemyActor and coop.enemyActor(name)
            -- (1.9.2b) Only ever shown here, never hidden: its own moves (its dive) hide it as the game means them to, and
            -- a hide told from the host could hide it here for good when the two read the body differently.
            if not runsHere(name) and valid(actor) and not game.isDead(actor) and not hidden and hiddenNow(actor)
                and not gameHides(actor) then
                setHidden(actor, false)
                vis.shown = vis.shown + 1
                if api.log and (vis.shown <= 3 or not vis.said[name]) then
                    vis.said[name] = true
                    api.log("Copies: " .. name .. " shown here as the other player's is (its body and what it holds, no hidden"
                        .. " parts).")
                end
            end
        end
    end

    -- (1.9.2b) Crouching: the partner's figure crouched as they do. The game's own crouch (the character's bIsCrouched,
    -- BP_Player_Base's K2_OnStartCrouch): told as it changes, and again now and then (CR <0|1>); the figure here made to
    -- crouch or stand by the game's own Crouch / UnCrouch. ("when my friend crouch i still see him standing", 11-26.)
    local crouchTold, crouchAt, crouchWant = nil, 0, {}
    local function crouchedNow(body)
        local ok, c = pcall(function() return body.bIsCrouched end)
        return ok and c == true
    end
    local function lookCrouch(now)
        local pawn = coop.localPawn and coop.localPawn()
        if valid(pawn) then
            local c = crouchedNow(pawn)
            if c ~= crouchTold or now - crouchAt >= AGAIN_S then
                crouchTold, crouchAt = c, now
                coop.sendEvent("CR", c and 1 or 0)
            end
        end
        for _, p in ipairs(coop.partners()) do
            local want = crouchWant[p]
            local ghost = p.ghost
            if want ~= nil and valid(ghost) and crouchedNow(ghost) ~= want and now >= (p.crouchTryAt or 0) then
                p.crouchTryAt = now + 1.0       -- (a figure that can't crouch isn't asked every look)
                pcall(function()
                    if want then
                        ghost:Crouch(false)
                    else
                        ghost:UnCrouch(false)
                    end
                end)
            end
        end
    end
    coop.handlers.CR = function(rest, from)
        if not active() then
            return
        end
        local p = coop.peerOf and coop.peerOf(from) or net
        if p then
            crouchWant[p] = rest == "1"
        end
    end

    coop.handlers.VIS = function(rest)
        if not active() then
            return
        end
        local name, h = (rest or ""):match("^(%S+) ([01])$")
        if name and not runsHere(name) then
            wanted[name] = h == "1"
        end
    end

    coop.extraTicks.visible = function()
        if not active() then
            return
        end
        local now = os.clock()
        if now < lookAt then
            return
        end
        lookAt = now + LOOK_S
        lookCrouch(now)
        -- (1.9.29: both sides do both, each for what its game runs and for its copies of the other's.)
        hostLook(now)
        guestLook()
    end

    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        told, wanted, bossOf = {}, {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return vis
end
