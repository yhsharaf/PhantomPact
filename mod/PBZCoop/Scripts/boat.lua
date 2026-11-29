-- (1.9.23) The partner's boat.
--
-- The game's boat (the CyberBoat: class Boat, BP_Boat, the one a dock spawns BP_Boat_Child_Interactive) is the rider's
-- world's alone: a dock (Wharf) brings it, its boat control (ShipNavigationSystem) seats the player on it
-- (BP_AttachToBoat) and drives the rider's pose from that boat (ABP_Hun_DriveBoatLayer). On the other PC there was no
-- boat at all: the partner's figure, steered as a walker, glided over the water in the rider's pose (11-28 01:59-02:02).
--
-- So the rider's PC says it's on a boat, and where the boat's mesh is from the rider (their own frame, it doesn't
-- change while they sit):
--     BOAT 1 <x> <y> <z> <yaw>      (again every second while on it)     BOAT 0  (off it)
-- and the other PC puts a boat under their figure: a plain mesh actor with the boat's own mesh
-- (/HuaShira/SceneProp/CyberBoat/CyberBoat) and its own idle and forward animations, no collision, nothing of the
-- game's boat control (spawning the game's own boat class would hand it to this world's boat control). The figure is set
-- on the rider's spot frame by frame, not walked, with the rider's own seated animations (Hun_CyberBoat_Idle_Loop,
-- _Move_Fwd_Loop) and their weapons put away, as the game puts the rider's. boat.on = false turns it off.

return function(api)
    local log, valid, game = api.log, api.valid, api.game
    local coop = api.coop
    local net = coop.net

    local MESH = "/HuaShira/SceneProp/CyberBoat/CyberBoat.CyberBoat"
    local BOAT_IDLE = "/HuaShira/SceneProp/CyberBoat/Anim/CyberBoat_Idle_Loop.CyberBoat_Idle_Loop"
    local BOAT_FWD = "/HuaShira/SceneProp/CyberBoat/Anim/CyberBoat_Move_Fwd_Loop.CyberBoat_Move_Fwd_Loop"
    local RIDE_IDLE = "/HuaShira/Characters/Hero/Hero_Hun/Animation/Interface/CyberBoat/Hun_CyberBoat_Idle_Loop.Hun_CyberBoat_Idle_Loop"
    local RIDE_FWD = "/HuaShira/Characters/Hero/Hero_Hun/Animation/Interface/CyberBoat/Hun_CyberBoat_Move_Fwd_Loop.Hun_CyberBoat_Move_Fwd_Loop"
    local MOVING_CM_S = 150         -- faster than this, the moving animations
    -- (1.9.26) The rider's boat pose layer. The player's animation (PBZ_ABP_Hun_Base) has a linked layer for it
    -- (DriveBoatLayer, interface ALI_HunBoat), filled by the game with this class when its player boards; on the
    -- figure nothing filled it, and an empty layer is the bare model's pose: the partner stood on the boat with arms out
    -- in a cross (11-28). Linked on the figure while it rides, taken off after.
    local DRIVE_LAYER = "/HuaShira/Characters/Hero/Hero_Hun/ABP_Hun_DriveBoatLayer.ABP_Hun_DriveBoatLayer_C"

    local boat = { on = true, LOOK_S = 0.25, TELL_S = 1.0, SYS_S = 2.0 }
    local ride = { on = false, told = nil, toldAt = -1e9, lookAt = 0, sysAt = 0, sys = nil, how = nil }
    local said = {}

    local function once(key, text)
        if not said[key] then
            said[key] = true
            log(text)
        end
    end

    local function load(path)
        local o = StaticFindObject(path)
        if not valid(o) and type(LoadAsset) == "function" then
            pcall(LoadAsset, path:match("^([^%.]+)"))
            o = StaticFindObject(path)
        end
        return valid(o) and o or nil
    end

    local function className(a)
        local ok, cn = pcall(function() return a:GetClass():GetFName():ToString() end)
        return ok and cn or ""
    end

    ------------------------------------------------------------------ the rider's PC

    -- The boat this player sits on, or nil: what the player is attached to, else the boat control's current boat.
    local function boatUnder(pawn, now)
        local ok, par = pcall(function() return pawn:GetAttachParentActor() end)
        if ok and valid(par) and className(par):find("Boat", 1, true) then
            return par, "attached"
        end
        if now >= ride.sysAt then
            ride.sysAt = now + boat.SYS_S
            if not valid(ride.sys) then
                local okS, s = pcall(FindFirstOf, "ShipNavigationSystem")
                ride.sys = (okS and valid(s)) and s or nil
            end
            if ride.sys then
                local okB, b = pcall(function() return ride.sys:GetCurrentBoat() end)
                if okB and valid(b) then
                    ride.sysBoat = b
                    return b, "boat control"
                end
                ride.sysBoat = nil
            end
        elseif valid(ride.sysBoat) then
            return ride.sysBoat, "boat control"
        end
        return nil
    end

    local function riderTick(now)
        if now < ride.lookAt then
            return
        end
        ride.lookAt = now + boat.LOOK_S
        local _, pawn = api.getPlayer1()
        if not valid(pawn) then
            return
        end
        local b, how = boatUnder(pawn, now)
        if not b then
            if ride.on then
                ride.on, ride.told = false, nil
                coop.sendEvent("BOAT", "0")
                log("Off the boat: told the other player.")
            end
            return
        end
        local ok, msg = pcall(function()
            local mesh = b.SkeletalMeshComponent
            local bl = valid(mesh) and mesh:K2_GetComponentLocation() or b:K2_GetActorLocation()
            local br = valid(mesh) and mesh:K2_GetComponentRotation() or b:K2_GetActorRotation()
            local pl, pr = pawn:K2_GetActorLocation(), pawn:K2_GetActorRotation()
            local y = math.rad(-(pr.Yaw or 0))
            local dx, dy = bl.X - pl.X, bl.Y - pl.Y
            local ox, oy = dx * math.cos(y) - dy * math.sin(y), dx * math.sin(y) + dy * math.cos(y)
            local oyaw = ((br.Yaw or 0) - (pr.Yaw or 0) + 180) % 360 - 180
            return string.format("1 %.0f %.0f %.0f %.1f", ox, oy, bl.Z - pl.Z, oyaw)
        end)
        if not ok then
            return
        end
        if not ride.on then
            ride.on = true
            log("On the boat (" .. className(b) .. ", found " .. tostring(how) .. "): telling the other player.")
        end
        if msg ~= ride.told or now - ride.toldAt >= boat.TELL_S then
            ride.told, ride.toldAt = msg, now
            coop.sendEvent("BOAT", msg)
        end
    end

    ------------------------------------------------------------------ the other PC

    coop.handlers.BOAT = function(rest, from)
        if not boat.on then
            return
        end
        local p = (coop.peerOf and coop.peerOf(from)) or net
        local on, x, y, z, yaw = tostring(rest or ""):match("^([01])%s*(%S*)%s*(%S*)%s*(%S*)%s*(%S*)")
        if on == "1" then
            x, y, z, yaw = tonumber(x), tonumber(y), tonumber(z), tonumber(yaw)
            if not (x and y and z and yaw and math.abs(x) < 3000 and math.abs(y) < 3000 and math.abs(z) < 3000) then
                return
            end
            if not p.boatRide then
                log("Your partner is on a boat: a boat put under their figure here.")
            end
            p.boatRide = { x = x, y = y, z = z, yaw = yaw, at = os.clock() }
        elseif on == "0" then
            if p.boatRide then
                log("Your partner is off the boat.")
            end
            p.boatRide = nil
        end
    end

    local function playLoop(ai, path, slot)
        local seq = load(path)
        if not (ai and seq) then
            return false
        end
        return pcall(function()
            ai:PlaySlotAnimationAsDynamicMontage(seq, FName(slot or "DefaultSlot"), 0.25, 0.25, 1.0, 1000, -1.0, 0.0)
        end)
    end

    local function makeCopy(p, at, yaw)
        game.PROP_SPAWN_OK.SkeletalMeshActor = true
        local a = game.spawnProp("/Script/Engine.SkeletalMeshActor", at.X, at.Y, at.Z, yaw)
        game.PROP_SPAWN_OK.SkeletalMeshActor = nil
        if not valid(a) then
            once("nospawn", "The partner's boat: couldn't make its copy here (told once).")
            return nil
        end
        local mesh = load(MESH)
        local set = false
        pcall(function()
            local comp = a.SkeletalMeshComponent
            set = pcall(function() comp:SetSkeletalMeshAsset(mesh) end)
                or pcall(function() comp:SetSkinnedAssetAndUpdate(mesh, false) end)
                or pcall(function() comp:SetSkeletalMesh(mesh, false) end)
            pcall(function() comp:SetMobility(2) end)
        end)
        pcall(function() a:SetActorEnableCollision(false) end)
        if not (mesh and set) then
            once("nomesh", "The partner's boat: its copy here has no boat mesh (" .. tostring(mesh ~= nil) .. "), told once.")
        end
        return a
    end

    local function boatAnim(p, moving)
        if p.boatAnim == moving or not valid(p.boatCopy) then
            return
        end
        p.boatAnim = moving
        local seq = load(moving and BOAT_FWD or BOAT_IDLE)
        if seq then
            pcall(function() p.boatCopy.SkeletalMeshComponent:PlayAnimation(seq, true) end)
        end
    end

    -- Every frame for a figure on a boat (coop.lua's steerGhost asks first): the figure on the rider's spot, the boat
    -- under it where theirs is. True: done.
    function net.boatSteer(p)
        local r = p.boatRide
        local ghost, t = p.ghost, p.target
        if not (boat.on and r and valid(ghost) and t and t.X) then
            return false
        end
        local now = os.clock()
        local dt = math.min(0.05, math.max(0.001, now - (p.boatAt or (now - 0.016))))
        p.boatAt = now
        local okL, cur = pcall(function() return ghost:K2_GetActorLocation() end)
        if not okL or not cur then
            return false
        end
        if not p.boatSet then
            p.boatSet = true
            pcall(function()
                ghost:SetActorEnableCollision(false)
                ghost.CharacterMovement:SetMovementMode(0, 0)       -- (none: set where the rider is, no walking)
            end)
            if api.moves and api.moves.hideGear then
                pcall(api.moves.hideGear, ghost, true)
            end
            p.rideAnim, p.boatAnim, p.boatSpeed = nil, nil, 0
            local layer = load(DRIVE_LAYER)
            local ai = api.moves and api.moves.animOf and api.moves.animOf(ghost)
            local linked = layer ~= nil and ai ~= nil and pcall(function() ai:LinkAnimClassLayers(layer) end)
            p.boatLayer = linked and ai or nil
            once(linked and "layer" or "nolayer", linked
                and "The partner's figure on the boat: the game's boat pose layer put on it (seated, as the rider)."
                or "The partner's figure on the boat: the game's boat pose layer couldn't be put on it (told once).")
        else
            -- (Shown again after a scene, the figure was set walking and solid again: back to none.)
            local okM, mode = pcall(function() return ghost.CharacterMovement.MovementMode end)
            if okM and mode ~= nil and mode ~= 0 then
                pcall(function()
                    ghost:SetActorEnableCollision(false)
                    ghost.CharacterMovement:SetMovementMode(0, 0)
                end)
            end
        end
        local far = math.abs(t.X - cur.X) + math.abs(t.Y - cur.Y) + math.abs(t.Z - cur.Z) > 1500
        local a = far and 1.0 or (1 - math.exp(-18.0 * dt))
        local nx, ny, nz = cur.X + (t.X - cur.X) * a, cur.Y + (t.Y - cur.Y) * a, cur.Z + (t.Z - cur.Z) * a
        local yaw = t.Yaw or 0
        pcall(function()
            ghost:K2_SetActorLocationAndRotation({ X = nx, Y = ny, Z = nz }, { Pitch = 0.0, Yaw = yaw, Roll = 0.0 }, false, {}, true)
        end)
        -- (Its speed from where it went: on a boat the rider's own movement says nothing, they're carried.)
        -- (By how the rider's spot moves, not the figure's catching up to it.)
        local lt = p.boatLastT
        local moved = (lt and not far) and math.sqrt((t.X - lt.X) ^ 2 + (t.Y - lt.Y) ^ 2) / dt or 0
        p.boatLastT = { X = t.X, Y = t.Y }
        p.boatSpeed = (p.boatSpeed or 0) + (moved - (p.boatSpeed or 0)) * math.min(1, dt * 4)
        local moving = p.boatSpeed > MOVING_CM_S
        local ry = math.rad(yaw)
        local bx = nx + r.x * math.cos(ry) - r.y * math.sin(ry)
        local by = ny + r.x * math.sin(ry) + r.y * math.cos(ry)
        local bz = nz + r.z
        if not valid(p.boatCopy) then
            p.boatCopy = makeCopy(p, { X = bx, Y = by, Z = bz }, yaw + r.yaw)
            p.boatAnim = nil
        end
        if valid(p.boatCopy) then
            pcall(function()
                p.boatCopy:K2_SetActorLocationAndRotation({ X = bx, Y = by, Z = bz }, { Pitch = 0.0, Yaw = yaw + r.yaw, Roll = 0.0 },
                    false, {}, true)
                if p.boatCopy.bHidden then
                    p.boatCopy:SetActorHiddenInGame(false)
                end
            end)
            boatAnim(p, moving)
        end
        -- The rider's seated pose, again when another animation took the slot.
        if now >= (p.rideLookAt or 0) then
            p.rideLookAt = now + 0.5
            local ai = api.moves and api.moves.animOf and api.moves.animOf(ghost)
            local playing = false
            pcall(function() playing = valid(ai:GetCurrentActiveMontage()) end)
            if ai and (p.rideAnim ~= moving or not playing) then
                if playLoop(ai, moving and RIDE_FWD or RIDE_IDLE) then
                    p.rideAnim = moving
                end
            end
        end
        return true
    end

    local function teardown(p, why)
        if valid(p.boatCopy) then
            pcall(function() p.boatCopy:K2_DestroyActor() end)
        end
        p.boatCopy, p.boatAnim = nil, nil
        if p.boatSet then
            p.boatSet = false
            local ghost = p.ghost
            if p.boatLayer then
                local layer = load(DRIVE_LAYER)
                pcall(function() p.boatLayer:UnlinkAnimClassLayers(layer) end)
                p.boatLayer = nil
            end
            if valid(ghost) then
                pcall(function()
                    local ai = api.moves.animOf(ghost)
                    local m = ai and ai:GetCurrentActiveMontage()
                    if valid(m) then
                        ai:Montage_Stop(0.25, m)
                    end
                end)
                if not p.ghostHidden then
                    pcall(function()
                        ghost:SetActorEnableCollision(true)
                        ghost.CharacterMovement:SetMovementMode(1, 0)
                    end)
                    if api.moves and api.moves.hideGear then
                        pcall(api.moves.hideGear, ghost, false)
                    end
                end
                p.ghostGliding = false
            end
            log("The partner's boat copy here is gone (" .. why .. ").")
        end
    end

    coop.extraTicks.boat = function()
        if not (boat.on and net.enabled and coop.linked() and not net.arena) then
            return
        end
        local now = os.clock()
        pcall(riderTick, now)
        for _, p in ipairs(coop.partners()) do
            local r = p.boatRide
            if r and now - r.at > 5 then
                p.boatRide, r = nil, nil         -- (no word for 5 s: off it, or gone)
            end
            if (p.boatCopy or p.boatSet) and (not r or not valid(p.ghost) or p.partnerGone) then
                teardown(p, r and "their figure's gone" or "they're off it")
            elseif p.boatCopy and p.ghostHidden and valid(p.boatCopy) then
                pcall(function()
                    if not p.boatCopy.bHidden then
                        p.boatCopy:SetActorHiddenInGame(true)   -- (a scene or a trip: shown again with the figure)
                    end
                end)
            end
        end
    end

    return boat
end
