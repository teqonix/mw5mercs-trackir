-- MW5HeadTrack: TrackIR head look for the MW5 cockpit camera.
--
-- trackbridge.dll (next to this mod's Scripts folder) reads TrackIR and writes the
-- head pose into a rooted scratch SceneComponent; we read it back from there.
--
-- MW5's MWMechViewComponent builds the cockpit view inside the camera update, so
-- anything written to the camera before that is overwritten, and a plain
-- UCameraModifier never gets its BlueprintModifyCamera event called. The game's
-- free look moves the view but takes the stick away from the torso.
--
-- So we work after the game: UWorld::Tick updates the camera managers between the
-- TG_PostPhysics and TG_PostUpdateWork tick groups, and rendering then reads the
-- camera manager's cached POV. We move the camera manager's tick to
-- TG_PostUpdateWork and, from its ReceiveTick, turn the finished POV by the head
-- pose. The game's mech, torso and stick logic never see it.
-- (Previous free-look version: MW5HeadTrack\main_freelook.lua.bak.)
--
-- Keys: F6 toggle head-aimed arms, F7 toggle tracking, F8 dump camera info to UE4SS.log,
-- F9 recenter, F10 invert pitch, F11 invert yaw, Shift+F10 invert roll, Shift+F11 invert sideways lean.
-- Settings live in MW5HeadTrack.ini next to this mod's Scripts folder; the invert
-- keys save to it. The values below are the defaults written when it is missing.

local VERSION = "1.0.0"

local Config = {
    Enabled = true,
    YawScale = 1.0,
    PitchScale = -1.0,     -- TrackIR pitch is opposite to UE pitch (F10 flips it)
    RollScale = -0.5,      -- TrackIR roll is opposite to UE roll; halved, full roll felt too strong (Shift+F10 flips it)
    MaxYaw = 170.0,
    MaxPitch = 89.0,
    MaxRoll = 60.0,
    -- Head position (cm of camera movement per cm of head movement), applied in the
    -- cockpit's frame like DCS: X forward, Y right, Z up.
    XScale = 1.0,
    YScale = -1.0,         -- TrackIR sideways is opposite to UE Y (Shift+F11 flips it)
    ZScale = 1.0,
    MaxX = 30.0,           -- cm; keeps the eye from going through the canopy or seat
    MaxY = 30.0,
    MaxZ = 20.0,
    HeadAimArms = 1,       -- 1 = arms aim where you look (within ArmTwistBounds), 0 = off (F6 toggles)
    UpdateMs = 250,        -- housekeeping loop (object lookups); the view updates every frame
}

local TG_PostUpdateWork = 5   -- ETickingGroup

local MOD = "[MW5HeadTrack] "
local function Log(fmt, ...) print(MOD .. string.format(fmt, ...) .. "\n") end

-- Paths ---------------------------------------------------------------------

local function ModDir()
    local src = debug.getinfo(1, "S").source or ""
    local dir = src:match("^@(.*[\\/])Scripts[\\/][^\\/]*$")
    return dir or "Mods\\MW5HeadTrack\\"
end

local modDir = ModDir()
local dllPath = modDir .. "trackbridge.dll"
local iniPath = modDir .. "MW5HeadTrack.ini"
-- Same folder the DLL gets from GetTempPath (TMP, then TEMP); the game folder may not be writable.
local bindPath = (os.getenv("TMP") or os.getenv("TEMP") or ".") .. "\\MW5HeadTrack_bind.txt"

-- Settings file --------------------------------------------------------------

-- Written in this order, with these comments. ProfileID is read by the DLL
-- (GetPrivateProfileInt), so it sits under its own section.
local IniLayout = {
    { section = "MW5HeadTrack" },
    { comment = "Multipliers; a negative value inverts that axis. F10/F11 and Shift+F10/F11 flip them in game." },
    { key = "YawScale" }, { key = "PitchScale" }, { key = "RollScale" },
    { comment = "cm of eye movement per cm of head movement (X forward, Y right, Z up). 0 turns an axis off." },
    { key = "XScale" }, { key = "YScale" }, { key = "ZScale" },
    { comment = "Limits: degrees, then cm (keep the eye inside the cockpit)." },
    { key = "MaxYaw" }, { key = "MaxPitch" }, { key = "MaxRoll" },
    { key = "MaxX" }, { key = "MaxY" }, { key = "MaxZ" },
    { comment = "Head-aimed arms: 1 = on (arms follow head within chassis ArmTwistBounds), 0 = off. F6 toggles in game." },
    { key = "HeadAimArms" },
    { section = "TrackIR" },
    { comment = "TrackIR profile the mod registers as. MW5 has no profile of its own; 13302 shows as \"Freespace 2\"." },
    { key = "ProfileID", default = 13302 },
}

local function SaveSettings()
    local f = io.open(iniPath, "w")
    if not f then
        Log("cannot write %s (settings not saved)", iniPath)
        return
    end
    for _, e in ipairs(IniLayout) do
        if e.section then
            f:write("[" .. e.section .. "]\n")
        elseif e.comment then
            f:write("; " .. e.comment .. "\n")
        else
            local v = Config[e.key]
            if v == nil then v = e.default end
            f:write(string.format("%s = %s\n", e.key, tostring(v)))
        end
    end
    f:close()
end

local function LoadSettings()
    local f = io.open(iniPath, "r")
    if not f then
        SaveSettings()
        Log("wrote default settings to %s", iniPath)
        return
    end
    for line in f:lines() do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*([^;]-)%s*$")
        local n = tonumber(v)
        if k and n and k ~= "ProfileID" then
            if Config[k] ~= nil and type(Config[k]) == "number" then Config[k] = n end
        elseif k == "ProfileID" and n then
            Config.ProfileID = n
        end
    end
    f:close()
    Log("settings loaded from %s", iniPath)
end

LoadSettings()

-- Bridge ----------------------------------------------------------------------

local tb = {}
for _, name in ipairs({ "tb_bind", "tb_update", "tb_recenter" }) do
    local fn, err = package.loadlib(dllPath, name)
    if not fn then
        Log("failed to load %s from %s: %s", name, dllPath, tostring(err))
        return
    end
    tb[name] = fn
end
Log("bridge loaded from %s", dllPath)

local function AddressOf(lightuserdata)
    return tostring(lightuserdata):match("(%x+)$")
end

local holder = nil

-- Creates the scratch SceneComponent the DLL writes into and hands its
-- addresses to the DLL. RF_MarkAsRootSet keeps it out of garbage collection.
local function EnsureHolder()
    if holder and holder:IsValid() then return true end
    local cls = StaticFindObject("/Script/Engine.SceneComponent")
    local outer = FindFirstOf("GameEngine")
    if not cls or not outer then return false end
    holder = StaticConstructObject(cls, outer, FName("MW5HeadTrackPose"), 0x80)
    if not holder or not holder:IsValid() then
        Log("could not construct pose holder")
        return false
    end
    local refl = holder:Reflection()
    local rot = AddressOf(refl:GetProperty("RelativeRotation"):ContainerPtrToValuePtr(holder, 0))
    local loc = AddressOf(refl:GetProperty("RelativeLocation"):ContainerPtrToValuePtr(holder, 0))
    local f = io.open(bindPath, "w")
    if not f then
        Log("cannot write %s", bindPath)
        return false
    end
    f:write(rot .. " " .. loc)
    f:close()
    tb.tb_bind()
    Log("pose holder %s bound (rot=%s loc=%s)", holder:GetFullName(), rot, loc)
    return true
end

-- Rotation math (matches FRotator::Quaternion / FQuat::Rotator) -----------------

local D2R, R2D = math.pi / 180, 180 / math.pi

local function Clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

local function ToQuat(r)
    local h = D2R / 2
    local sp, cp = math.sin(r.Pitch * h), math.cos(r.Pitch * h)
    local sy, cy = math.sin(r.Yaw * h), math.cos(r.Yaw * h)
    local sr, cr = math.sin(r.Roll * h), math.cos(r.Roll * h)
    return {
        X = cr * sp * sy - sr * cp * cy,
        Y = -cr * sp * cy - sr * cp * sy,
        Z = cr * cp * sy - sr * sp * cy,
        W = cr * cp * cy + sr * sp * sy,
    }
end

local function NormalizeAxis(a)
    a = a % 360
    if a > 180 then a = a - 360 end
    return a
end

local function ToRotator(q)
    local st = q.Z * q.X - q.W * q.Y
    local yawY = 2 * (q.W * q.Z + q.X * q.Y)
    local yawX = 1 - 2 * (q.Y * q.Y + q.Z * q.Z)
    local yaw = math.atan(yawY, yawX) * R2D
    if st < -0.4999995 then
        return { Pitch = -90, Yaw = yaw, Roll = NormalizeAxis(-yaw - 2 * math.atan(q.X, q.W) * R2D) }
    elseif st > 0.4999995 then
        return { Pitch = 90, Yaw = yaw, Roll = NormalizeAxis(yaw - 2 * math.atan(q.X, q.W) * R2D) }
    end
    return {
        Pitch = math.asin(2 * st) * R2D,
        Yaw = yaw,
        Roll = math.atan(-2 * (q.W * q.X + q.Y * q.Z), 1 - 2 * (q.X * q.X + q.Y * q.Y)) * R2D,
    }
end

-- Hamilton product a*b: rotation b, then a.
local function QMul(a, b)
    return {
        W = a.W * b.W - a.X * b.X - a.Y * b.Y - a.Z * b.Z,
        X = a.W * b.X + a.X * b.W + a.Y * b.Z - a.Z * b.Y,
        Y = a.W * b.Y - a.X * b.Z + a.Y * b.W + a.Z * b.X,
        Z = a.W * b.Z + a.X * b.Y - a.Y * b.X + a.Z * b.W,
    }
end

-- The head rotation applied in the view's own frame (KismetMathLibrary::ComposeRotators(head, base)).
local function Compose(head, base)
    return ToRotator(QMul(ToQuat(base), ToQuat(head)))
end

-- Rotates vector v by quaternion q (q * v * q^-1).
local function RotateVector(q, v)
    local p = QMul(QMul(q, { W = 0, X = v.X, Y = v.Y, Z = v.Z }), { W = q.W, X = -q.X, Y = -q.Y, Z = -q.Z })
    return { X = p.X, Y = p.Y, Z = p.Z }
end

-- Camera ----------------------------------------------------------------------

local function Describe(obj)
    if not obj or not obj:IsValid() then return "nil" end
    return obj:GetFullName()
end

local cachedPc = nil
local function PlayerCameraManager()
    if not cachedPc or not cachedPc:IsValid() then
        cachedPc = FindFirstOf("PlayerController")
    end
    if not cachedPc or not cachedPc:IsValid() then return nil end
    local pcm = cachedPc.PlayerCameraManager
    if pcm and pcm:IsValid() then return pcm end
    cachedPc = nil
    return nil
end

local function InCockpit(pcm)
    local target = pcm.ViewTarget.Target
    return target and target:IsValid() and target:IsA("/Script/MechWarrior.MWMech")
end

-- Head rotation as a rotator, scaled and clamped.
local function HeadRotation()
    local hr = holder.RelativeRotation
    return {
        Pitch = Clamp(hr.Pitch * Config.PitchScale, -Config.MaxPitch, Config.MaxPitch),
        Yaw = Clamp(hr.Yaw * Config.YawScale, -Config.MaxYaw, Config.MaxYaw),
        Roll = Clamp(hr.Roll * Config.RollScale, -Config.MaxRoll, Config.MaxRoll),
    }
end

-- Head position in cm (view-local: X forward, Y right, Z up), scaled and clamped.
local function HeadOffset()
    local hl = holder.RelativeLocation
    return {
        X = Clamp(hl.X * Config.XScale, -Config.MaxX, Config.MaxX),
        Y = Clamp(hl.Y * Config.YScale, -Config.MaxY, Config.MaxY),
        Z = Clamp(hl.Z * Config.ZScale, -Config.MaxZ, Config.MaxZ),
    }
end

local cachedPcm = nil     -- refreshed by the housekeeping loop
local cachedTtc = nil     -- MWTorsoTwistComponent on the current mech
local armBounds = { minYaw = -30.0, maxYaw = 30.0, minPitch = -30.0, maxPitch = 30.0 }
local cockpit = false     -- view target is a mech, refreshed by the housekeeping loop
local frames, nextStats = 0, 0
local lastBase, lastFinal = nil, nil

-- Aims the mech's arms along the head-look direction, clamped to the chassis's
-- physical ArmTwistBounds. Respects in-game Arm Lock.
local function ApplyHeadAimArms(head)
    if Config.HeadAimArms == 0 or not cachedTtc or not cachedTtc:IsValid() then return end
    local ttc = cachedTtc
    if ttc.bArmlockEnabled then return end

    local torsoTarget = ttc.TorsoInput.TorsoTarget
    local offYaw = Clamp(head.Yaw, armBounds.minYaw, armBounds.maxYaw)
    local offPitch = Clamp(head.Pitch, armBounds.minPitch, armBounds.maxPitch)

    local desired = { Yaw = torsoTarget.Yaw + offYaw, Pitch = torsoTarget.Pitch + offPitch }
    ttc.TorsoInput.ArmTarget = desired
    ttc.AimAssistTorsoInput.ArmTarget = desired
    ttc.ArmTwist = desired
end

local function ResetHeadAimArms()
    if not cachedTtc or not cachedTtc:IsValid() then return end
    local torsoTarget = cachedTtc.TorsoInput.TorsoTarget
    local reset = { Yaw = torsoTarget.Yaw, Pitch = torsoTarget.Pitch }
    cachedTtc.TorsoInput.ArmTarget = reset
    cachedTtc.AimAssistTorsoInput.ArmTarget = reset
    cachedTtc.ArmTwist = { Yaw = cachedTtc.TorsoTwist.Yaw, Pitch = cachedTtc.TorsoTwist.Pitch }
end

-- Runs from the camera manager's tick, moved to TG_PostUpdateWork: after the
-- game's camera update, before rendering reads the cached POV.
local function Update()
    -- Per-frame path: no object searches here (FindFirstOf walks the whole
    -- object array); the housekeeping loop keeps cachedPcm current.
    if not Config.Enabled or not holder or not cockpit or not cachedPcm or not cachedPcm:IsValid() then return end
    tb.tb_update()
    local pcm = cachedPcm
    local head = HeadRotation()

    local cache = pcm.CameraCachePrivate
    local b = cache.POV.Rotation
    local base = { Pitch = b.Pitch, Yaw = b.Yaw, Roll = b.Roll }
    local final = Compose(head, base)
    cache.POV.Rotation = final
    pcm.ViewTarget.POV.Rotation = final
    lastBase, lastFinal = base, final

    -- Head position moves the eye in the cockpit's frame (the unturned view), not the head's.
    local offset = HeadOffset()
    local world = RotateVector(ToQuat(base), offset)
    local l = cache.POV.Location
    local loc = { X = l.X + world.X, Y = l.Y + world.Y, Z = l.Z + world.Z }
    cache.POV.Location = loc
    pcm.ViewTarget.POV.Location = loc

    ApplyHeadAimArms(head)

    frames = frames + 1
    if os.clock() >= nextStats then
        nextStats = os.clock() + 5
        local r = pcm.CameraCachePrivate.POV.Rotation
        local armInfo = ""
        if cachedTtc and cachedTtc:IsValid() then
            local tt = cachedTtc.TorsoTwist
            local aw = cachedTtc.ArmTwist
            armInfo = string.format("; arms[%s] torso=%.1f/%.1f arm=%.1f/%.1f",
                Config.HeadAimArms ~= 0 and "on" or "off",
                tt.Pitch, tt.Yaw, aw.Pitch, aw.Yaw)
        end
        Log("stats: %d frames; head %.1f/%.1f/%.1f; offset %.1f/%.1f/%.1f cm; base %.1f/%.1f; final %.1f/%.1f (readback %.1f/%.1f)%s",
            frames, head.Pitch, head.Yaw, head.Roll, offset.X, offset.Y, offset.Z,
            base.Pitch, base.Yaw, final.Pitch, final.Yaw, r.Pitch, r.Yaw, armInfo)
        frames = 0
    end
end

local lastError = nil
local function SafeUpdate()
    local ok, err = pcall(Update)
    if not ok and err ~= lastError then Log("update error: %s", tostring(err)) end
    lastError = not ok and err or nil
end

-- MWPlayerCameraManager_C implements ReceiveTick in Blueprint, so hooking it
-- gives one call per frame, in whatever tick group the camera manager ticks in.
local hooked = false
local function TryHook(pcm)
    local path = pcm:GetClass():GetFullName():match("^%S+ (.+)$")
    if not path then return end
    local fn = path .. ":ReceiveTick"
    local ok, err = pcall(RegisterHook, fn, function() SafeUpdate() end)
    hooked = true
    if ok then
        Log("hooked %s", fn)
    else
        Log("could not hook %s: %s", fn, tostring(err))
    end
end

-- Moves the camera manager's tick after the camera update. Checked every
-- housekeeping pass, since a new camera manager (level change) starts in its default group.
local function EnsureTickGroup(pcm)
    local tick = pcm.PrimaryActorTick
    if tick.TickGroup == TG_PostUpdateWork then return end
    local ok, err = pcall(function() pcm:SetTickGroup(TG_PostUpdateWork) end)
    if not ok or pcm.PrimaryActorTick.TickGroup ~= TG_PostUpdateWork then
        tick.TickGroup = TG_PostUpdateWork
    end
    Log("camera manager tick group -> %s (SetTickGroup %s)", tostring(pcm.PrimaryActorTick.TickGroup),
        ok and "ok" or tostring(err))
end

local busy = false
LoopAsync(Config.UpdateMs, function()
    if not busy then
        busy = true
        ExecuteInGameThread(function()
            local ok, err = pcall(function()
                local pcm = PlayerCameraManager()
                if pcm then
                    if not hooked then TryHook(pcm) end
                    EnsureTickGroup(pcm)
                end
                cachedPcm = pcm
                cockpit = pcm ~= nil and InCockpit(pcm) and EnsureHolder()
                if cockpit then
                    local mech = pcm.ViewTarget.Target
                    local ttc = mech.TorsoTwistComponent
                    if ttc and ttc:IsValid() then
                        cachedTtc = ttc
                        local okB, b = pcall(function() return ttc.TorsoStats.ArmTwistBounds end)
                        if okB and b then
                            armBounds.minYaw = b.bIsYawUnbound and -180.0 or b.Low.Yaw
                            armBounds.maxYaw = b.bIsYawUnbound and 180.0 or b.High.Yaw
                            armBounds.minPitch = b.bIsPitchUnbound and -89.0 or b.Low.Pitch
                            armBounds.maxPitch = b.bIsPitchUnbound and 89.0 or b.High.Pitch
                        end
                    else
                        cachedTtc = nil
                    end
                else
                    cachedTtc = nil
                end
            end)
            if not ok then Log("housekeeping error: %s", tostring(err)) end
            busy = false
        end)
    end
    return false
end)

-- Diagnostics ---------------------------------------------------------------

local function DumpCameraInfo()
    Log("---- camera dump ----")
    local pcm = PlayerCameraManager()
    Log("CameraManager: %s", Describe(pcm))
    if pcm then
        Log("ViewTarget: %s (cockpit=%s)", Describe(pcm.ViewTarget.Target), tostring(cockpit))
        Log("tick group %s", tostring(pcm.PrimaryActorTick.TickGroup))
        local r = pcm.CameraCachePrivate.POV.Rotation
        Log("cached POV rot %.1f/%.1f/%.1f fov %.1f", r.Pitch, r.Yaw, r.Roll, pcm.CameraCachePrivate.POV.FOV)
    end
    if lastBase then
        Log("last frame: base %.1f/%.1f/%.1f final %.1f/%.1f/%.1f", lastBase.Pitch, lastBase.Yaw, lastBase.Roll,
            lastFinal.Pitch, lastFinal.Yaw, lastFinal.Roll)
    end
    Log("pitch scale %.1f yaw scale %.1f head-aim arms %s",
        Config.PitchScale, Config.YawScale, Config.HeadAimArms ~= 0 and "on" or "off")
    if cachedTtc and cachedTtc:IsValid() then
        local tt = cachedTtc.TorsoTwist
        local aw = cachedTtc.ArmTwist
        Log("arms: armlock=%s bounds yaw[%.1f, %.1f] pitch[%.1f, %.1f] torso=%.1f/%.1f arm=%.1f/%.1f",
            tostring(cachedTtc.bArmlockEnabled),
            armBounds.minYaw, armBounds.maxYaw, armBounds.minPitch, armBounds.maxPitch,
            tt.Pitch, tt.Yaw, aw.Pitch, aw.Yaw)
    end
    if holder and holder:IsValid() then
        local hr = holder.RelativeRotation
        local hl = holder.RelativeLocation
        Log("head pose: pitch %.1f yaw %.1f roll %.1f x %.1f y %.1f z %.1f", hr.Pitch, hr.Yaw, hr.Roll, hl.X, hl.Y, hl.Z)
    end
    Log("---- end dump ----")
end

RegisterKeyBind(Key.F6, function()
    Config.HeadAimArms = (Config.HeadAimArms ~= 0) and 0 or 1
    SaveSettings()
    if Config.HeadAimArms == 0 then
        ExecuteInGameThread(function() pcall(ResetHeadAimArms) end)
    end
    Log("head-aimed arms %s (saved)", Config.HeadAimArms ~= 0 and "on" or "off")
end)

RegisterKeyBind(Key.F7, function()
    Config.Enabled = not Config.Enabled
    if not Config.Enabled then
        ExecuteInGameThread(function() pcall(ResetHeadAimArms) end)
    end
    Log("tracking %s", Config.Enabled and "on" or "off")
end)

RegisterKeyBind(Key.F8, function()
    ExecuteInGameThread(function()
        local ok, err = pcall(DumpCameraInfo)
        if not ok then Log("dump error: %s", tostring(err)) end
    end)
end)

RegisterKeyBind(Key.F9, function()
    tb.tb_recenter()
    Log("recentered")
end)

-- Flips a scale and saves it, so the choice survives a restart.
local function InvertKey(key, modifiers, setting, label)
    local function Flip()
        Config[setting] = -Config[setting]
        SaveSettings()
        Log("%s scale %.2f (saved)", label, Config[setting])
    end
    if modifiers then RegisterKeyBind(key, modifiers, Flip) else RegisterKeyBind(key, Flip) end
end

InvertKey(Key.F10, nil, "PitchScale", "pitch")
InvertKey(Key.F11, nil, "YawScale", "yaw")
InvertKey(Key.F10, { ModifierKey.SHIFT }, "RollScale", "roll")
InvertKey(Key.F11, { ModifierKey.SHIFT }, "YScale", "sideways")

Log("v%s loaded (F6 head-aim arms, F7 toggle, F8 dump, F9 recenter, F10/F11 invert pitch/yaw, Shift+F10/F11 invert roll/sideways)",
    VERSION)
