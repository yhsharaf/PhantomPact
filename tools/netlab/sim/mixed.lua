-- Two players in one session, one on an older build's scripts and one on these: what the two tell each other of their
-- place in the story, and what each does with what it hears (456). Each PC loads its own folder of scripts into a
-- world of its own; the relay between them is one.
--   python -I tools/netlab/luasim.py mixed <folder of the older build's Scripts>
-- Written against 1.7.8's: a build whose point is its last row done, that holds that row against a scene's last
-- word, and that knows no SCENE pt.

local Session = dofile(SIM_DIR .. "/session.lua")
local Fake = Session.Fake

local THUG = "BP_Monster_MaleThug_C"
local ENEMIES = {
    { "thug1", THUG, 1500.0, 300.0, 100.0, 600, 100 },
    { "thug2", THUG, -1800.0, 200.0, 100.0, 600, 100 },
    { "near", THUG, 300.0, 300.0, 100.0, 600, 100 },
    { "guestside", THUG, 15000.0, 0.0, 100.0, 600, 100 },
    { "toofar", THUG, 40000.0, 0.0, 100.0, 600, 100 },
    { "toofar2", THUG, 41000.0, 500.0, 100.0, 600, 100 },
    { "boss", "BP_Monster_Boss_C", 3000.0, 3000.0, 100.0, 5000, 400, true },
}

local failed = 0
local out

local function check(ok, what)
    out("  " .. (ok and "ok   " or "FAIL ") .. what)
    if not ok then
        failed = failed + 1
    end
end

local function count(list, pattern)
    local n = 0
    for _, line in ipairs(list) do
        if line:find(pattern) then
            n = n + 1
        end
    end
    return n
end

local function at(a)
    return rawget(a, "__fields").loc
end

local function gap(a, b)
    return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2)
end

local function allErrors(s, what)
    local n = 0
    for _, pc in ipairs(s.pcs) do
        if #pc.errors > 0 then
            n = n + 1
            out("    " .. pc.id .. ": " .. pc.errors[1])
        end
    end
    check(n == 0, what or "and no script error on either PC")
end

local function versionOf(scripts)
    local f = assert(io.open(scripts .. "/main.lua", "rb"))
    local text = f:read("a")
    f:close()
    return text:match('local VERSION = "([^"]+)"') or "?"
end

return function(print_, old, new)
    out = print_
    assert(old and old ~= "", "luasim.py mixed <folder of the older build's Scripts>")
    local OLD, NEW = versionOf(old), versionOf(new)
    out("  (the older build: " .. OLD .. ", this one: " .. NEW .. ")")
    local function loaded(pc, version)
        return count(pc.logs, "Loaded %(instance %d+, v" .. version:gsub("%p", "%%%0") .. ",") == 1
    end

    -- Two players beside each other. oldIs: the PC on the older build's scripts, 1 the host or 2 the guest.
    local function pair(oldIs, before)
        local s = Session.new(new, { "Host", "Guest" }, false, ENEMIES, nil, nil, function(pc, i)
            if i == oldIs then
                pc.scripts = old
            end
        end)
        if before then
            before(s.pcs[1], s.pcs[2])      -- (each save as it is before they link)
        end
        s:run(4)
        Session.moveTo(s.pcs[1], 0, 0)
        Session.moveTo(s.pcs[2], 500, 0)
        s:run(2)
        return s, s.pcs[1], s.pcs[2]
    end

    -- A scene's box in each world (four.lua, watchingTogether): the scene begins a second after that world's player
    -- stands in it, and the box is gone with that.
    local SPOT = { X = 2000, Y = 0 }
    local function boxes(s, name)
        local box, since, begun = {}, {}, {}
        for _, pc in ipairs(s.pcs) do
            box[pc] = Fake.storyBox(pc, SPOT.X, SPOT.Y, 100, 7)
            pc.scene = pc.scene or Fake.sceneManager(pc)
            pc.groundTraces = true
        end
        s:run(2.5)
        return function()
            for _, pc in ipairs(s.pcs) do
                if not begun[pc] and rawget(box[pc], "__alive") and gap(at(pc.pawn), SPOT) <= 300 then
                    since[pc] = since[pc] or pc.now
                    if pc.now - since[pc] >= 1.0 then
                        begun[pc] = true
                        rawset(box[pc], "__alive", false)
                        Session.scene(pc, true, name)
                    end
                end
            end
        end, begun
    end
    -- The host steps into its box, the guest 15 m back.
    local function scene(oldIs, before)
        local s, h, g = pair(oldIs, before)
        local step, begun = boxes(s, "Seq014")
        Session.moveTo(h, SPOT.X, SPOT.Y)
        s:run(3.4, step)
        allErrors(s)
        return h, g, begun
    end
    local function down(pc, begun)
        return begun[pc] == true and count(pc.logs, "set down in the story's box for it") == 1
            and count(pc.logs, "story is past theirs") == 0
    end
    local function past(pc, begun, mine, theirs)
        return not begun[pc] and count(pc.logs, "set down in the story's box") == 0
            and count(pc.logs, "this world's story is past theirs %(" .. mine .. ", theirs " .. theirs .. "%)") == 1
    end

    local keep = Fake.STORY_ROWS
    -- The eleven rows, a mark, a road of thirty steps, a mark, and one side quest's row that stands late in the table
    -- and can be done early (row 44: the real table's row 580).
    Fake.STORY_ROWS = Fake.storyRowsWithFarRow()

    out("the host on " .. OLD .. ", its guest on " .. NEW .. ":")
    -- The host's world has the late row. It tells its last row done as its point; this guest goes by the rows told.
    local a, ah, ag = pair(1, function(ph, pg)
        ph.storyUpTo(8)
        ph.storyStep("Far-Book", "S2", 1)
        pg.storyUpTo(3)
    end)
    a:run(50)
    check(loaded(ah, OLD) and loaded(ag, NEW), "(each PC runs its own build's scripts)")
    check(count(ah.logs, "Story: your point is row 44, ") == 1 and count(ah.sent, "^E STORYPT %d+ %d+ 44 %x+$") >= 1,
        "(the older host tells its last row done, 44, as its point)")
    check(ag.storyState("Main-Forest", "1") == 1 and ag.storyState("Far-Book", "S2") == 1 and ag.storyMarks["camp.arrived"] == true,
        "the guest takes that host's steps, the late one too, and the mark on the way to the host's place")
    check(not ag.storyMarks["UI.VisibilityTag.Shop"] and not ag.storyMarks["road.gate"] and not ag.storyMarks["far.statue"],
        "and none of the marks past it, which a guest on " .. OLD .. " was given up to row 44")
    allErrors(a)
    -- That host's scene, told with 44 and no point after it.
    local bh, bg, bbegun = scene(1, function(ph, pg)
        ph.storyUpTo(8)
        ph.storyStep("Far-Book", "S2", 1)
        pg.storyUpTo(8)
    end)
    check(bbegun[bh] == true and count(bh.sent, "^E SCENE on Seq014 2000 0 %S+ %S+ 44$") == 1 and count(bh.sent, "^E SCENE pt ") == 0,
        "(the older host tells its scene with its last row done, 44, and nothing after it)")
    check(down(bg, bbegun), "a guest at that host's place is set down for its scene")
    bh, bg, bbegun = scene(1, function(ph, pg)
        ph.storyUpTo(8)
        ph.storyStep("Far-Book", "S2", 1)
        pg.storyUpTo(8)
        pg.storyStep("Far-Book", "S2", 1)
    end)
    check(down(bg, bbegun), "and one with the late row done as well, as two who play together have")
    bh, bg, bbegun = scene(1, function(ph, pg)
        ph.storyUpTo(8)
        pg.storyUpTo(24)
    end)
    check(count(bh.sent, "^E SCENE on Seq014 2000 0 %S+ %S+ 8$") == 1 and past(bg, bbegun, 24, 8),
        "a guest thirteen steps past an older host is left, as a guest on " .. OLD .. " is")
    bh, bg, bbegun = scene(1, function(ph, pg)
        ph.storyUpTo(8)
        pg.storyUpTo(23)
    end)
    check(down(bg, bbegun),
        "a guest twelve steps past an older host is set down: this build's rule, a guest on " .. OLD .. " is left by one row")

    out("the host on " .. NEW .. ", its guest on " .. OLD .. ":")
    -- The host tells its point by the story done in order; the older guest takes that word for the host's point.
    local c, ch, cg = pair(2, function(ph, pg)
        ph.storyUpTo(8)
        ph.storyStep("Far-Book", "S2", 1)
        pg.storyUpTo(3)
    end)
    c:run(50)
    check(loaded(ch, NEW) and loaded(cg, OLD), "(each PC runs its own build's scripts)")
    check(count(ch.logs, "Story: your point is row 8, ") == 1 and count(ch.sent, "^E STORYPT %d+ %d+ 8 %x+$") >= 1,
        "(this host tells its point by the story done in order, 8)")
    check(cg.storyState("Main-Forest", "1") == 1 and cg.storyState("Far-Book", "S2") == 1 and cg.storyMarks["camp.arrived"] == true,
        "the older guest takes this host's steps, the late one too, and the mark on the way to the host's place")
    check(not cg.storyMarks["UI.VisibilityTag.Shop"] and not cg.storyMarks["road.gate"] and not cg.storyMarks["far.statue"],
        "and none of the marks past it, which a host on " .. OLD .. " gave it up to row 44")
    allErrors(c)
    -- This host's scene: its last row done, 44, the word the older guest holds its own last row against, and its
    -- point after it, a word the older guest passes over.
    local dh, dg, dbegun = scene(2, function(ph, pg)
        ph.storyUpTo(8)
        ph.storyStep("Far-Book", "S2", 1)
        pg.storyUpTo(8)
        pg.storyStep("Far-Book", "S2", 1)
    end)
    check(dbegun[dh] == true and count(dh.sent, "^E SCENE on Seq014 2000 0 %S+ %S+ 44$") == 1
        and count(dh.sent, "^E SCENE pt Seq014 8$") == 1,
        "(this host tells its scene with its last row done, 44, and its point, 8, after it)")
    check(down(dg, dbegun),
        "an older guest with the late row done as well is set down for this host's scene, as it is for a host's on " .. OLD)
    dh, dg, dbegun = scene(2, function(ph, pg)
        ph.storyUpTo(8)
        ph.storyStep("Far-Book", "S2", 1)
        pg.storyUpTo(8)
    end)
    check(down(dg, dbegun), "and one at the host's place without that row")
    dh, dg, dbegun = scene(2, function(ph, pg)
        ph.storyUpTo(8)
        pg.storyUpTo(10)
    end)
    check(count(dh.sent, "^E SCENE on Seq014 2000 0 %S+ %S+ 8$") == 1 and count(dh.sent, "^E SCENE pt ") == 0
        and past(dg, dbegun, 10, 8),
        "an older guest one row past this host is left, as it is by a host on " .. OLD .. ": its own build's rule")
    -- A row that lists an earlier row's step again (the real table's rows 362 and 513) is the last row done on both
    -- builds: the word this host tells its scene with.
    Fake.STORY_ROWS = Fake.storyRowsWithFarRow(false, { [30] = 2 })
    dh, dg, dbegun = scene(2, function(ph, pg)
        ph.storyUpTo(8)
        pg.storyUpTo(8)
    end)
    check(count(dh.sent, "^E SCENE on Seq014 2000 0 %S+ %S+ 30$") == 1 and count(dh.sent, "^E SCENE pt Seq014 8$") == 1
        and down(dg, dbegun),
        "with a row listed again as both worlds' last row done, 30, the older guest is set down for this host's scene")
    Fake.STORY_ROWS = keep
    return failed == 0
end
