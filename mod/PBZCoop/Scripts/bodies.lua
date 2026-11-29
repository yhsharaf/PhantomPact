-- (1.9.29) Leftover boss bodies.
--
-- After this world refreshed (a player's death and respawn), a boss's old body could stay standing beside the new one with
-- no abilities at all (11-28 17:12: YouLong 2147416670, "has 0" every look, while 2147401524 had its 4). The mod still took it
-- for the boss (scaled as one, a second health bar, "two bars" on both screens) and it fought no one.
--
-- So every LOOK_S: a boss (codex) body that has no passive abilities while another of its class in this world has some
-- (1.9.30: by passives; 1.9.29 asked for no abilities at all, and a leftover keeps its moves), so for NEED_S and more, is a
-- leftover: hidden, no collision, its bar taken down, and never in the mod's enemy list again
-- (pbz game.orphans, by address and name). Never one the mod made itself (net.dynSpawned), never one in a boss fight of this
-- game's own (its bar the game's), never a dead one. bodies.on = false turns it off.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    -- (NEED_S 10 s, 1.9.30: a body just made gets its passives a moment on; three looks 5 s apart said 0 only for husks.)
    local bodies = { on = true, LOOK_S = 1.5, NEED_S = 10.0, NEAR_CM = 10000, found = 0 }
    local lookAt = 0
    local noneSince = {}        -- address -> { name = its name, at = when first seen with none }
    local sayAt = {}            -- class -> when its bodies may be told again (1.9.32)
    local lib = nil

    local function active()
        return bodies.on and net.enabled and coop.linked() and not net.pvp and not net.arena
    end

    -- How many abilities its ability system holds, and how many of them are passives (nil if it can't be read).
    -- (1.9.30) By its passives: a body left by a death keeps some of its moves but none of its passives (11-28 17:37 on,
    -- both PCs, 15 times "has 0 []" beside the live one's 4), so 1.9.29's "no abilities at all" never found one.
    local function abilityCount(actor)
        if not valid(lib) then
            lib = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
        end
        if not valid(lib) then
            return nil, nil
        end
        local n, p = nil, nil
        pcall(function()
            local asc = lib:GetAbilitySystemComponent(actor)
            if not valid(asc) then
                return
            end
            local k, q = 0, 0
            asc.ActivatableAbilities.Items:ForEach(function(_, spec)
                k = k + 1
                pcall(function()
                    local cn = spec:get().Ability:GetClass():GetFName():ToString()
                    if cn:find("Passive", 1, true) then
                        q = q + 1
                    end
                end)
            end)
            n, p = k, q
        end)
        return n, p
    end

    local function madeByMod(addr)
        for _, d in pairs(net.dynSpawned or {}) do
            if d.addr == addr then
                return true
            end
        end
        return false
    end

    local function nameOf(actor)
        local ok, n = pcall(function() return actor:GetFName():ToString() end)
        return ok and n or nil
    end

    local function classOf(actor)
        local ok, n = pcall(function() return actor:GetClass():GetFName():ToString() end)
        return ok and n or nil
    end

    local function put(actor, addr, name, cn, abilities)
        game.orphans[addr] = name
        bodies.found = bodies.found + 1
        pcall(function() actor:SetActorHiddenInGame(true) end)
        pcall(function() actor:SetActorEnableCollision(false) end)
        if game.hideBossBar then
            pcall(game.hideBossBar, actor)
        end
        if game.listEnemies then
            pcall(game.listEnemies, true)       -- (out of the list now, not at the next look)
        end
        log("A leftover " .. tostring(cn) .. " body here (" .. tostring(name) .. ": " .. tostring(abilities) .. " abilities,"
            .. " no passives; another of its kind here has them): hidden, its bar down, never taken for the boss.")
    end

    local function look(now)
        local list = game.listEnemies and game.listEnemies() or {}
        local byClass = {}
        for _, a in ipairs(list) do
            pcall(function()
                if valid(a) and not game.isDead(a) then
                    local addr = a:GetAddress()
                    if game.isBoss(a, addr) then
                        local cn = classOf(a)
                        if cn then
                            byClass[cn] = byClass[cn] or {}
                            local g = byClass[cn]
                            g[#g + 1] = { actor = a, addr = addr }
                        end
                    end
                end
            end)
        end
        local keep = {}
        for cn, group in pairs(byClass) do
            if #group >= 2 then
                local some = {}
                for _, e in ipairs(group) do
                    e.n, e.p = abilityCount(e.actor)
                    if e.p and e.p > 0 then
                        some[#some + 1] = e
                    end
                end
                -- (1.9.32) What each of them is, once a minute a kind, so a log says why one wasn't taken for a leftover:
                -- 11-28 23:20-23:25 three QiShu_Du bodies with no passives stood by GuHe's copy and none was hidden.
                local said = {}
                for _, e in ipairs(group) do
                    local d = nil
                    pcall(function()
                        local at = e.actor:K2_GetActorLocation()
                        for _, o in ipairs(some) do
                            if o ~= e then
                                local g = api.distance(at, o.actor:K2_GetActorLocation())
                                d = d and math.min(d, g) or g
                            end
                        end
                    end)
                    e.dist = d
                    said[#said + 1] = string.format("%s %s abilities %s passives%s%s%s%s", tostring(nameOf(e.actor)),
                        tostring(e.n), tostring(e.p), d and string.format(", %.0f m from a live one", d / 100) or "",
                        madeByMod(e.addr) and ", made by the mod" or "",
                        (game.bossAt and game.bossAt(e.addr, e.actor)) and ", a bar up for it" or "",
                        game.orphans[e.addr] and ", hidden already" or "")
                end
                if now >= (sayAt[cn] or 0) then
                    sayAt[cn] = now + 60
                    log("Bodies of " .. cn .. " here: " .. table.concat(said, "; ") .. ".")
                end
                for _, e in ipairs(group) do
                    if e.p == 0 and #some > 0 and not madeByMod(e.addr) then
                        -- (1.9.32: wherever it stands, not within 100 m only: a body with no passives beside a live one of its
                        -- kind is never a working boss, and the near test was the likeliest of those that kept them.)
                        local near = true
                        -- (1.9.32: the game's own bar on it no longer keeps it. That bar is the second one: the game took
                        -- the leftover for its arena's boss as this player walked in, 11-28 23:22:57 QiShu_Du 2146571502, and
                        -- after the kill it stayed, the leftover never dying.)
                        local fought = false
                        local name = nameOf(e.actor)
                        if near and not fought and name then
                            local s = noneSince[e.addr]
                            if not (s and s.name == name) then
                                s = { name = name, at = now }
                            end
                            keep[e.addr] = s
                            if now - s.at >= bodies.NEED_S and not game.orphans[e.addr] then
                                put(e.actor, e.addr, name, cn, e.n)
                            end
                        end
                    end
                end
            end
        end
        noneSince = keep
    end

    coop.extraTicks.bodies = function()
        if not active() then
            return
        end
        local now = os.clock()
        if now < lookAt then
            return
        end
        lookAt = now + bodies.LOOK_S
        local ok, err = pcall(look, now)
        if not ok and not bodies.said then
            bodies.said = true
            log("Leftover bodies: the look failed (" .. tostring(err) .. ").")
        end
    end

    -- (A new world, every body new: old marks by address go.)
    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        noneSince = {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return bodies
end
