-- (1.9.34) Every boss bar on the screen, not only the ones the HUD still lists.
--
-- Two bars came to whoever joined a fight second, and from 1.9.31 to 1.9.33 the mod never saw the second one: 11-29 00:25 and
-- 00:28 the guest joined the host's DuYan fight and no "Boss bars:" line came at all. The mod looked at the bars through
-- PBZHUDLayout:GetBossHPBarInstances, the bars of the HUD's own handles (RegisterBossHandles, one per boss). A bar the HUD
-- lost its handle to (the game's own register on a boss that had the mod's bar: the new handle takes its place in that map,
-- the old bar stays on the boss slot) is in no list of its, and nothing can take it down; a bar on another body of the boss's
-- kind (after the deaths three more DuYan bodies stood on the guest's side, 2147449474, 2147460834, 2147454408, none of them
-- the boss the mod follows) was let be, as a fight of its own.
--
-- So once a LOOK_S while a fight is on: every bar on the HUD's boss slot (PBZHUDLayout.BossPoint's entries; if those can't be
-- read, every WB_BossHPBar_C with a parent), by the kind of body it is over. In a kind with more than one bar showing, one bar
-- is kept for each body with a fight on here (the ones the mod follows by name first): the one the HUD lists (the one the game
-- can take down at the fight's end), the one it registered last first. Every other bar of that kind is hidden (pbz
-- hideDupBar: never shown again while on that body). A bar over no one that the HUD doesn't list is hidden after two looks.
-- Kinds with no fight here are left alone (PvP foes, a fight that just ended: cleanBossBars'). Each new picture is logged,
-- so a log names what the extra bar was. bossbars.on = false turns it off.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local bb = { on = true, LOOK_S = 1.0, hidden = 0, said = 0, SAY_MAX = 12 }
    local lookAt = 0
    local saidSig = {}
    local noOneSeen = {}        -- bar address -> looks it has been over no one, out of the HUD's list
    local readFailed = false

    local function active()
        return bb.on and net.enabled and coop.linked() and not net.pvp and not net.arena and not net.party
    end

    local function className(a)
        local ok, n = pcall(function() return a:GetClass():GetFName():ToString() end)
        return ok and n or nil
    end

    local function fname(a)
        local ok, n = pcall(function() return a:GetFName():ToString() end)
        return ok and n or "?"
    end

    local function unwrap(x)
        local w = nil
        pcall(function() w = x:get() end)
        if not valid(w) then
            w = x
        end
        return valid(w) and w or nil
    end

    local function isBar(w)
        local cn = className(w)
        return cn ~= nil and cn:find("BossHPBar", 1, true) ~= nil
    end

    -- The bars the HUD lists (its handles).
    local function listedSet(hud)
        local set = {}
        pcall(function()
            local bars = hud:GetBossHPBarInstances()
            for i = 1, #bars do
                local w = unwrap(bars[i])
                if w then
                    set[w:GetAddress()] = true
                end
            end
        end)
        return set
    end

    -- Every bar on the boss slot, listed or not.
    function bb.allBars(hud)
        local out, seen = {}, {}
        local function add(w)
            if w and valid(w) and not seen[w:GetAddress()] and isBar(w) then
                seen[w:GetAddress()] = true
                out[#out + 1] = w
            end
        end
        local okE = pcall(function()
            local point = hud.BossPoint
            if not valid(point) then
                error("no boss slot")
            end
            local list = point:GetAllEntries()
            for i = 1, #list do
                add(unwrap(list[i]))
            end
        end)
        if not okE or #out == 0 then
            if not okE and not readFailed then
                readFailed = true
                log("Boss bars: the boss slot's entries couldn't be read; looking at every boss bar widget instead.")
            end
            pcall(function()
                for _, w in ipairs(FindAllOf("WB_BossHPBar_C") or {}) do
                    local okP, p = pcall(function() return w:GetParent() end)
                    if okP and valid(p) then
                        add(w)
                    end
                end
            end)
        end
        return out
    end

    local function shown(bar)
        local ok, v = pcall(function() return bar:IsVisible() end)
        return ok and v == true
    end

    local function look()
        local hud = FindFirstOf("PBZHUDLayout")
        if not valid(hud) then
            return
        end
        local fights = game.bossActors and game.bossActors() or {}
        if #fights == 0 then
            noOneSeen = {}
            return
        end
        local fightAt = {}
        for _, a in ipairs(fights) do
            if valid(a) and not (game.isOrphan and game.isOrphan(a)) then
                fightAt[a:GetAddress()] = a
            end
        end
        local named = {}
        for name, a in pairs(coop.enemies() or {}) do
            if valid(a) then
                named[a:GetAddress()] = name
            end
        end
        local listed = listedSet(hud)
        local byKind, kinds = {}, {}
        local stillNoOne = {}
        for _, bar in ipairs(bb.allBars(hud)) do
            if shown(bar) then
                local baddr = bar:GetAddress()
                local okW, who = pcall(function() return bar.Character end)
                if okW and valid(who) then
                    local kind = className(who) or "?"
                    if not byKind[kind] then
                        byKind[kind] = {}
                        kinds[#kinds + 1] = kind
                    end
                    local g = byKind[kind]
                    g[#g + 1] = { bar = bar, baddr = baddr, who = who, waddr = who:GetAddress(), listed = listed[baddr] == true }
                elseif not listed[baddr] then
                    -- (Over no one, and the HUD has no handle for it: nothing will ever take it down.)
                    stillNoOne[baddr] = (noOneSeen[baddr] or 0) + 1
                    if stillNoOne[baddr] >= 2 then
                        stillNoOne[baddr] = nil
                        game.collapseBar(bar)
                        bb.hidden = bb.hidden + 1
                        if bb.said < bb.SAY_MAX then
                            bb.said = bb.said + 1
                            log("Boss bars: a bar over no one that the HUD no longer lists hidden.")
                        end
                    end
                end
            end
        end
        noOneSeen = stillNoOne
        for _, kind in ipairs(kinds) do
            local g = byKind[kind]
            if #g >= 2 then
                -- The bodies of this kind with a fight on here; the ones the mod follows by name first.
                local keepers, anyNamed = {}, false
                for _, e in ipairs(g) do
                    if fightAt[e.waddr] and not (game.isDead and game.isDead(e.who)) then
                        keepers[e.waddr] = true
                        if named[e.waddr] then
                            anyNamed = true
                        end
                    end
                end
                if anyNamed then
                    for waddr in pairs(keepers) do
                        if not named[waddr] then
                            keepers[waddr] = nil
                        end
                    end
                end
                if next(keepers) then
                    -- One bar for each: listed and registered last, else listed, else registered last, else the last.
                    local keep = {}
                    local function rank(e)
                        local newest = game.newBar and game.newBar[e.waddr] == e.baddr
                        return (e.listed and 2 or 0) + (newest and 1 or 0)
                    end
                    for _, e in ipairs(g) do
                        if keepers[e.waddr] then
                            local k = keep[e.waddr]
                            if not k or rank(e) >= rank(k) then
                                keep[e.waddr] = e
                            end
                        end
                    end
                    local hid, parts = 0, {}
                    for _, e in ipairs(g) do
                        local kept = keep[e.waddr] == e
                        local why
                        if kept then
                            why = "kept"
                        elseif keepers[e.waddr] then
                            why = e.listed and "a second bar on it" or "a second bar on it the HUD no longer lists"
                        else
                            why = (named[e.waddr] and "" or "not the boss the mod follows, ")
                                .. (fightAt[e.waddr] and "a fight of its own here" or "no fight here")
                                .. (e.listed and "" or ", the HUD no longer lists it")
                        end
                        local pc = game.passiveCount and game.passiveCount(e.who)
                        parts[#parts + 1] = string.format("%s %s (%s, %s passives)", named[e.waddr] or fname(e.who),
                            tostring(e.waddr), why, tostring(pc))
                        if not kept then
                            game.hideDupBar(e.bar, e.waddr, true)
                            hid = hid + 1
                        end
                    end
                    bb.hidden = bb.hidden + hid
                    local sig = kind .. "|" .. table.concat(parts, ";")
                    if hid > 0 and not saidSig[sig] and bb.said < bb.SAY_MAX then
                        saidSig[sig] = true
                        bb.said = bb.said + 1
                        log(string.format("Boss bars: %d on the screen over %s: %s. %d hidden (%d so far).", #g, kind,
                            table.concat(parts, "; "), hid, bb.hidden))
                    end
                end
            end
        end
    end

    coop.extraTicks.bossbars = function()
        if not active() then
            return
        end
        local now = os.clock()
        if now < lookAt then
            return
        end
        lookAt = now + bb.LOOK_S
        local ok, err = pcall(look)
        if not ok and not bb.failSaid then
            bb.failSaid = true
            log("Boss bars: a look failed (" .. tostring(err) .. ").")
        end
    end

    return bb
end
