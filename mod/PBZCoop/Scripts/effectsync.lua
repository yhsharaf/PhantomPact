-- (1.9.27) The copied effects kept right.
--
-- An enemy's effects that its copy must carry (pbz.lua's MIRROR_EFFECTS: shields, power-ups, a dive, a hide, its states)
-- go to the other PC as they come and go (coop.lua's geMirror: GEON / GEOFF). One told while its copy wasn't paired yet,
-- or a going lost in a gap, left the copy wrong till the next change: a boss under water or hidden on one screen and
-- standing there, or invisible, on the other ("boss goes invisible sometimes", 11-28).
--
-- So every SET_S each PC tells the whole set for each enemy it runs that has (or just had) any:
--     GESET <enemy> <effect,effect,...|->
-- and the other puts on its copy what it lacks and takes off what it has of that list and shouldn't (after GRACE_S: the
-- copy's own move can put one on a moment before the word of it comes). effectsync.on = false turns it off.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local es = { on = true, SET_S = 3.0, GRACE_S = 1.5, CHUNK = 520, added = 0, removed = 0 }
    local tellAt, sumAt, sumSig = 0, 0, ""
    local hadAny = {}           -- teller: enemy name -> empty sets still to tell after its last one with any
    local firstSeen = {}        -- receiver: enemy name .. "|" .. effect -> when it was first seen on the copy unasked

    local function active()
        return es.on and net.enabled and coop.linked() and not net.pvp and not net.arena and not net.party
    end

    local function runsHere(name)
        if coop.isHost() then
            return not net.guestRuns[name]
        end
        return net.mine ~= nil and net.mine[name] == true
    end

    local function tell(now)
        local items = {}
        for name, set in pairs(net.geSeen or {}) do
            local actor = coop.enemyActor(name)
            if runsHere(name) and valid(actor) and not (game.isDead and game.isDead(actor)) then
                local list = {}
                for ge in pairs(set) do
                    if game.MIRROR_EFFECTS[ge] then
                        list[#list + 1] = ge
                    end
                end
                -- (1.9.30) A boss's set always, empty too: its copy may carry one that copy's own game put on while it ran
                -- it (its dive, by its own tree), and only a set with none says it shouldn't.
                local boss = game.isBoss and game.isBoss(actor)
                if #list > 0 or hadAny[name] or boss then
                    table.sort(list)
                    items[#items + 1] = name .. " " .. (#list > 0 and table.concat(list, ",") or "-")
                end
                -- (Its set gone empty: told so three times more, past the other's grace.)
                if #list > 0 then
                    hadAny[name] = 3
                elseif hadAny[name] then
                    hadAny[name] = hadAny[name] > 1 and hadAny[name] - 1 or nil
                end
            end
        end
        for _, it in ipairs(items) do
            if #it <= es.CHUNK then
                coop.sendEvent("GESET", it)
            end
        end
    end

    coop.handlers.GESET = function(rest)
        if not active() then
            return
        end
        local name, list = tostring(rest or ""):match("^(%S+) (%S+)$")
        if not name or runsHere(name) then
            return
        end
        local actor = coop.enemyActor(name)
        if not valid(actor) or (game.isDead and game.isDead(actor)) then
            return
        end
        local want = {}
        if list ~= "-" then
            for ge in list:gmatch("[^,]+") do
                if ge:match("^GE_[%w_]+$") and game.MIRROR_EFFECTS[ge] then
                    want[ge] = true
                end
            end
        end
        local have = game.mirrorEffectsOf(actor) or {}
        local now = os.clock()
        for ge in pairs(want) do
            firstSeen[name .. "|" .. ge] = nil
            if not have[ge] and game.addEffectNamed(actor, ge) then
                es.added = es.added + 1
                es.lastAdd = name .. " " .. ge
            end
        end
        for ge in pairs(have) do
            if game.MIRROR_EFFECTS[ge] and not want[ge] then
                local key = name .. "|" .. ge
                firstSeen[key] = firstSeen[key] or now
                if now - firstSeen[key] >= es.GRACE_S and (game.removeEffectNamed(actor, ge) or 0) > 0 then
                    firstSeen[key] = nil
                    es.removed = es.removed + 1
                    es.lastRemove = name .. " " .. ge
                end
            end
        end
    end

    coop.extraTicks.effectsync = function()
        if not active() then
            return
        end
        local now = os.clock()
        if now >= tellAt then
            tellAt = now + es.SET_S
            pcall(tell, now)
        end
        if now >= sumAt then
            sumAt = now + 30
            local sig = es.added .. "/" .. es.removed
            if sig ~= sumSig and (es.added > 0 or es.removed > 0) then
                sumSig = sig
                log(string.format("Copied effects set right here from the other game's whole list: %d put on (the last %s), %d taken off"
                    .. " (the last %s).", es.added, tostring(es.lastAdd), es.removed, tostring(es.lastRemove)))
            end
        end
    end

    local syncStarted = coop.handlers.S
    coop.handlers.S = function(...)
        hadAny, firstSeen = {}, {}
        if syncStarted then
            return syncStarted(...)
        end
    end

    return es
end
