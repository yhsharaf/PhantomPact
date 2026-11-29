-- Breakables (1.9.1). The pots, jars, bowls, crates and barrels that shatter at a blow, and the barrels that blow up, were
-- each world's own: broken on one player's screen, whole on the other's ("we don't share same object like bowls that
-- explode", 11-25). The mod never touched them.
--
-- Each is a level's own actor, named alike in both worlds (its UAID). The ones near this player are listed now and then
-- and looked at often: one that goes from whole to broken here, by anyone's blow (this player's, an enemy's, the partner's
-- figure walking through it), is told (BRK <name> <x> <y> <z>), and the other world breaks its own the game's way, once.
-- One not loaded there yet is broken as it loads, for a while.
--
-- A barrel that blows up blows up in both worlds; the host's world is the one whose blast counts on the enemies. On a
-- guest, a blow of this player's told to the host just after a blast near that enemy is the blast's, not theirs: not told
-- (coop.lua's reportHit asks blastHit), or the host would take it twice.
--
-- breakables.on = false turns it off.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    -- Shattering spawners (a Triggered flag once broken: BP_ChaosMaster_Spawner and the jars, bowls, crocks and barrels
    -- made from it), several-piece ones, the animated (VAT) ones (wine tanks, the bomb that breaks), and the barrel that
    -- blows up.
    local KINDS = {
        { class = "BP_ChaosMaster_Spawner_C", flag = "Triggered",
            path = "/Game/PBZContent/Blueprint/Physics/ChaosSpawner/Base/BP_ChaosMaster_Spawner.BP_ChaosMaster_Spawner_C" },
        { class = "BP_ChaosMaster_MultipleSpawner_C", flag = "Triggered",
            path = "/Game/PBZContent/Blueprint/Physics/ChaosSpawner/Base/BP_ChaosMaster_MultipleSpawner.BP_ChaosMaster_MultipleSpawner_C" },
        { class = "PBZChaosMasterVATSpawnerBase", blast = true, path = "/Script/ProjectPBZ.PBZChaosMasterVATSpawnerBase" },
        { class = "BP_BoomBarrel_C", blast = true, path = "/Game/PBZContent/Environments/BPP/BP_BoomBarrel.BP_BoomBarrel_C" },
    }
    -- What the game's own break may be called on one of no known shape, tried in turn (no arguments).
    -- (1.9.2: "Boom", the blowing barrel's own, first: its calls as read in the game, 11-26. "EnterDeadState" next.)
    local BREAK_CALLS = { "Boom", "ManualActiveChaosSpawner", "EnterDeadState", "Explode", "OnExplode", "TriggerExplode",
        "Break", "Trigger" }
    local KILL_EFFECT = "/Game/PBZContent/Blueprint/Ability/GameplayEffects/GE_Kill"

    local SCAN_S = 1.0          -- a slice of the known looked at this often
    local LOOK_S = 0.2          -- those listed looked at this often
    local NEAR_CM = 4000        -- listed within this of this player
    local GONE_CM = 1500        -- one gone from the world this near this player was blown up, not unloaded
    local OWED_S = 180          -- one broken there, not loaded here, broken here as it loads for this long
    local BLAST_CM = 900        -- an enemy this near a blast,
    local BLAST_S = 1.2         -- this soon after, lost what it lost to the blast

    local br = { on = true, told = 0, broke = 0, failed = 0 }
    local listed = {}           -- name -> { actor, kind, broken, x, y, z }
    local done = {}             -- name -> true: broken here, told or taken
    local owed = {}             -- name -> { at, x, y, z }: broken there, not found here yet
    local blasts = {}           -- { x, y, z, at }
    local scanAt, lookAt = 0, 0
    local workedFor = {}        -- class -> how its break was made here (said once)
    local shapeTold = {}        -- class -> true once its calls were logged

    local function active()
        return br.on and net.enabled and not net.pvp and not net.arena and coop.linked()
    end

    local function nameOf(actor)
        local ok, n = pcall(function() return actor:GetFName():ToString() end)
        return ok and n or nil
    end

    local function classOf(actor)
        local ok, n = pcall(function() return actor:GetClass():GetFName():ToString() end)
        return ok and n or "?"
    end

    local function here()
        local pawn = coop.localPawn and coop.localPawn()
        local at = nil
        if valid(pawn) then
            pcall(function() at = pawn:K2_GetActorLocation() end)
        end
        return at
    end

    local function locOf(actor)
        local at = nil
        pcall(function() at = actor:K2_GetActorLocation() end)
        return at
    end

    local function gap2(x, y, z, at)
        local dx, dy, dz = x - at.X, y - at.Y, z - at.Z
        return dx * dx + dy * dy + dz * dz
    end

    -- Broken now: its flag, or for one of no known shape, hidden or at no health.
    local function brokenNow(actor, kind)
        local broken = false
        if kind.flag then
            pcall(function() broken = actor[kind.flag] == true end)
            return broken
        end
        pcall(function()
            if actor.bHidden == true then
                broken = true
            end
        end)
        if not broken then
            pcall(function()
                local hp = actor.AttributeSetBase.Health.CurrentValue
                if type(hp) == "number" and hp <= 0 then
                    broken = true
                end
            end)
        end
        return broken
    end

    -- Each function of its class and the Blueprint classes it's made from (not the engine's own, below the game's).
    local function eachFunction(actor, fn)
        pcall(function()
            local cls, depth = actor:GetClass(), 0
            while cls and cls:IsValid() and depth < 6 do
                local cname = cls:GetFName():ToString()
                if cname == "Actor" or cname == "Object" then
                    break
                end
                pcall(function()
                    cls:ForEachFunction(function(f)
                        pcall(fn, f)
                    end)
                end)
                cls, depth = cls:GetSuperStruct(), depth + 1
            end
        end)
    end

    -- (Once a class of no known shape is seen: what it can be asked, for the bench and the next version.)
    local function tellShape(actor, cls)
        if shapeTold[cls] then
            return
        end
        shapeTold[cls] = true
        local names = {}
        eachFunction(actor, function(fn)
            if #names < 60 then
                names[#names + 1] = fn:GetFName():ToString()
            end
        end)
        log("Breakables: " .. cls .. " seen; its calls: " .. (#names > 0 and table.concat(names, " ") or "none read") .. ".")
    end

    local function blastAt(x, y, z)
        if #blasts >= 16 then
            table.remove(blasts, 1)
        end
        blasts[#blasts + 1] = { x = x, y = y, z = z, at = os.clock() }
    end

    -- Its class's calls that take nothing (no parameter, nothing back), read once a class.
    local zeroCalls = {}
    local function callsOf(actor, cls)
        local c = zeroCalls[cls]
        if c then
            return c
        end
        c = {}
        zeroCalls[cls] = c
        eachFunction(actor, function(fn)
            local params = 0
            pcall(function()
                fn:ForEachProperty(function()
                    params = params + 1
                end)
            end)
            if params == 0 then
                c[fn:GetFName():ToString()] = true
            end
        end)
        return c
    end

    -- The game's own break on this world's copy of one broken there. True when it broke.
    local function breakHere(actor, kind, x, y, z)
        local cls = classOf(actor)
        local how = nil
        if kind.flag then
            pcall(function() actor.ManualAttackLocation = { X = x, Y = y, Z = z } end)
            if pcall(function() actor:ManualActiveChaosSpawner() end) and brokenNow(actor, kind) then
                how = "ManualActiveChaosSpawner"
            end
        else
            -- (Only a call its class has, taking nothing: one asked with too little could take the game down.)
            local calls = callsOf(actor, cls)
            for _, call in ipairs(BREAK_CALLS) do
                if calls[call] and pcall(function() actor[call](actor) end) then
                    how = call
                    break
                end
            end
            if not how then
                -- (One with health, the blowing barrel: the game's own kill, its blast with it.)
                local ok = pcall(function()
                    local full = KILL_EFFECT .. ".GE_Kill_C"
                    local effect = StaticFindObject(full)
                    if not valid(effect) and type(LoadAsset) == "function" then
                        LoadAsset(KILL_EFFECT)
                        effect = StaticFindObject(full)
                    end
                    local asc = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
                        :GetAbilitySystemComponent(actor)
                    if not (valid(effect) and valid(asc)) then
                        error("no kill effect or ability system")
                    end
                    asc:BP_ApplyGameplayEffectToSelf(effect, 1.0, {})
                end)
                if ok then
                    how = "the kill effect"
                end
            end
        end
        if how and workedFor[cls] ~= how then
            workedFor[cls] = how
            log("Breakables: " .. cls .. " broken here for the other player's, by " .. how .. " (told once).")
        elseif not how and workedFor[cls] ~= false then
            workedFor[cls] = false
            log("Breakables: " .. cls .. " broken by the other player couldn't be broken here (told once).")
        end
        return how ~= nil
    end

    -- (1.9.2) Every breakable of the world known, not read whole again and again: each look read every one found, its
    -- name, place and state, every 1.5 s, and that was 60-94 ms stalls on both screens (11-26). Now a look only notes
    -- the new ones (by address); the known are gone through a slice at a time, their name and place read once (they don't
    -- move), and those near this player listed. A kind is looked for a few seconds into a world, then each 24 s, one
    -- kind every 6 s, and never in a fight. (Not the game's word of each new one, NotifyOnNewObject: it can come from
    -- the loading thread, and Lua there beside the game thread's can take the game down.)
    local known = {}            -- address -> { actor, kind, name, x, y, z }
    local order = {}            -- addresses, for the slices
    local slice = 1
    local fullAt = {}           -- kind index -> os.clock() of its next full look
    local worldKey = nil
    local SLICE_N = 60
    local FULL_S = 24           -- each kind looked for again this often (one kind each 6 s), out of a fight

    local function know(actor, kind)
        local ok, addr = pcall(function() return actor:GetAddress() end)
        if ok and addr and not known[addr] then
            known[addr] = { actor = actor, kind = kind }
            order[#order + 1] = addr
        end
    end

    local function fullLook(i)
        local kind = KINDS[i]
        local found = nil
        pcall(function() found = FindAllOf(kind.class) end)
        for _, actor in ipairs(found or {}) do
            if valid(actor) then
                know(actor, kind)
            end
        end
    end

    local function scan(now)
        local at = here()
        if not at then
            return
        end
        -- A world entered (a map, a respawn, a load): what was known of the old one is nothing now, and each kind is looked
        -- for once, a few seconds in.
        local pawn = coop.localPawn and coop.localPawn()
        local key = valid(pawn) and pawn:GetAddress() or nil
        if key ~= worldKey then
            worldKey = key
            known, order, slice, listed = {}, {}, 1, {}
            fullAt = {}
            for i = 1, #KINDS do
                fullAt[i] = now + 4
            end
            br.nextFullAt = now + 4
        end
        local inFight = valid(pawn) and game.inCombat and game.inCombat(pawn)
        if not inFight and now >= (br.nextFullAt or 0) then
            for i = 1, #KINDS do
                if now >= (fullAt[i] or 0) then
                    fullAt[i] = now + FULL_S
                    br.nextFullAt = now + (fullAt.first and 6 or 2)   -- (one look each 6 s; 2 s apart at a world's start)
                    fullLook(i)
                    if i == #KINDS then
                        fullAt.first = true
                    end
                    break
                end
            end
        end
        local n = #order
        for _ = 1, math.min(SLICE_N, n) do
            if slice > #order then
                slice = 1
            end
            local addr = order[slice]
            local k = known[addr]
            if not k or not valid(k.actor) then
                known[addr] = nil
                table.remove(order, slice)
            else
                slice = slice + 1
                if not k.name then
                    k.name = nameOf(k.actor)
                    local l = locOf(k.actor)
                    if l then
                        k.x, k.y, k.z = l.X, l.Y, l.Z
                    end
                end
                local name, kind, actor = k.name, k.kind, k.actor
                if name and k.x and gap2(k.x, k.y, k.z, at) <= NEAR_CM * NEAR_CM then
                    local e = listed[name]
                    if not e then
                        e = { actor = actor, kind = kind, broken = brokenNow(actor, kind) }
                        listed[name] = e
                        if e.broken then
                            done[name] = true       -- (broken before it was listed: nothing to tell)
                        end
                        if not kind.flag then
                            tellShape(actor, classOf(actor))
                        end
                    end
                    e.actor, e.x, e.y, e.z = actor, k.x, k.y, k.z
                    -- (Broken there before it loaded here.)
                    local o = owed[name]
                    if o and not e.broken then
                        owed[name] = nil
                        if breakHere(actor, kind, o.x, o.y, o.z) then
                            e.broken, done[name] = true, true
                            br.broke = br.broke + 1
                        else
                            br.failed = br.failed + 1
                        end
                    end
                elseif name and listed[name] and k.x then
                    listed[name] = nil          -- (out of reach now)
                end
            end
        end
        for name, o in pairs(owed) do
            if now - o.at > OWED_S then
                owed[name] = nil
            end
        end
    end

    -- Those listed: one broken since, told.
    local function look(now)
        local at = here()
        for name, e in pairs(listed) do
            local broken
            if valid(e.actor) then
                broken = brokenNow(e.actor, e.kind)
            else
                -- (Gone: blown up if this player stood by it, else only unloaded.)
                broken = e.kind.blast and at ~= nil and e.x ~= nil and gap2(e.x, e.y, e.z, at) <= GONE_CM * GONE_CM
                if not broken then
                    listed[name] = nil
                end
            end
            if broken and not e.broken then
                e.broken = true
                if e.kind.blast and e.x then
                    blastAt(e.x, e.y, e.z)
                end
                if not done[name] then
                    done[name] = true
                    br.told = br.told + 1
                    coop.sendEvent("BRK", name, string.format("%.0f %.0f %.0f", e.x or 0, e.y or 0, e.z or 0))
                end
            end
            if broken and not valid(e.actor) then
                listed[name] = nil
            end
        end
        while blasts[1] and now - blasts[1].at > BLAST_S do
            table.remove(blasts, 1)
        end
    end

    coop.handlers.BRK = function(rest)
        if not active() then
            return
        end
        local name, x, y, z = (rest or ""):match("^(%S+) (%S+) (%S+) (%S+)$")
        x, y, z = tonumber(x), tonumber(y), tonumber(z)
        if not (name and #name <= 200 and x and y and z) or done[name] then
            return
        end
        done[name] = true
        local e = listed[name]
        if e and valid(e.actor) then
            if not e.broken then
                if breakHere(e.actor, e.kind, x, y, z) then
                    e.broken = true
                    br.broke = br.broke + 1
                    if e.kind.blast then
                        blastAt(e.x or x, e.y or y, e.z or z)
                    end
                else
                    br.failed = br.failed + 1
                end
            end
            return
        end
        -- (Not near enough to be listed: broken as it's found, by a scan.)
        local n = 0
        for _ in pairs(owed) do
            n = n + 1
        end
        if n < 400 then
            owed[name] = { at = os.clock(), x = x, y = y, z = z }
            done[name] = nil        -- (its scan breaks it, and marks it then)
        end
    end

    -- coop.lua's reportHit, on a guest: an enemy near a blast here just now lost what it lost to the blast.
    function br.blastHit(enemy)
        if #blasts == 0 or not valid(enemy) then
            return false
        end
        local l = locOf(enemy)
        if not l then
            return false
        end
        local now = os.clock()
        for _, b in ipairs(blasts) do
            if now - b.at <= BLAST_S and gap2(b.x, b.y, b.z, l) <= BLAST_CM * BLAST_CM then
                return true
            end
        end
        return false
    end

    coop.extraTicks.breakables = function()
        if not active() then
            return
        end
        local now = os.clock()
        if now >= scanAt then
            scanAt = now + SCAN_S
            scan(now)
        end
        if now >= lookAt then
            lookAt = now + LOOK_S
            look(now)
        end
    end

    function br.command()
        local n = 0
        for _ in pairs(listed) do
            n = n + 1
        end
        log(string.format("Breakables %s: %d near, %d told to the other player, %d of theirs broken here, %d couldn't be.",
            br.on and "on" or "off", n, br.told, br.broke, br.failed))
    end

    -- A new world: what was listed and told of the old one is nothing now.
    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        listed, done, owed, blasts = {}, {}, {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return br
end
