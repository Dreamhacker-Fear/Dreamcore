local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local lp = Players.LocalPlayer
local env = (getgenv and getgenv()) or _G
if env.__PocketCleanup then pcall(env.__PocketCleanup) end
local PW, PH, LIFT, K = 5, 8.5, 0.2, 64
local PWI, PHI = PW - 0.3, PH - 0.3
local MAXP, VIEWP = 60000, 700
local MAX_PORTALS = 24
local SETTLE, MAXWAIT = 2, 15
local REBUILD_ADDS, REBUILD_REMOVES, REBUILD_FRACTION = 250, 250, 0.25
local AUTO_REBUILD = false
local TERRAIN_R = 768
local BAND, BANDS = 50, 64
local TP_THRESHOLD = 80
local REGION_R, REGION_MAX = 260, 2500
local SOUND_ID = "rbxassetid://9063726568"
local SND_VOLUME, SND_MIN, SND_MAX = 0.12, 2, 9
local BACKROOMS_FROM_LEVEL = 3
local BACKROOMS_SOUNDS = {
    { id = "rbxassetid://80816978244858", volume = 0.2 },
    { id = "rbxassetid://91401313775616", volume = 0.2 },
}
local backroomsSnds = {}
local PD = {
    monster = true, backrooms = true, cutscene = true,
    dimSoundId = "rbxassetid://86247184974274", dimVolume = 0.05,
    muted = {}, muteOn = false, dreamObjs = {}, gfx = {}, redraws = {}, seenTerrain = {},
}
PD.sky = {
    enabled = false,         -- flood auto-escape removed; enter/exit the dimension with the portal only
    autoReturn = true,       -- drop back to the real map once the flood is over
    returnAfter = 8,         -- seconds the flood must be gone before returning
    keepLoaded = true,       -- stop the 180s idle auto-unload so the sky copy stays ready
    noWater = true,          -- strip underwater visuals
    keys = { "flood", "tsunami", "tidal" },   -- words in on-screen text that mean "water disaster"
    partKeys = { "flood" },                   -- workspace part names that are the rising water
    waterKeys = { "underwater", "under water" }, -- names of underwater effects/guis to kill
}
local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local GREEN = Color3.fromRGB(120, 230, 130)
-- ground planes are fresh Parts, so give them real grip (cloned map parts keep the original map's physics)
local GROUND_PHYS = PhysicalProperties.new(0.7, 2, 0, 100, 1)
local function levelOff(k)
    if k <= 0 then return Vector3.zero end
    return Vector3.new(0, 3000 * ((k - 1) % 10 + 1), math.floor((k - 1) / 10) * 4000)
end
local OFFSET = levelOff(1)
local STYLES = {
    { name = "exact", edge = Color3.fromRGB(150, 220, 255), sky = Color3.fromRGB(140, 190, 240),
        tint = Color3.new(1, 1, 1), sat = 0, recolor = function(c) return c end },
    { name = "dream", edge = Color3.fromRGB(255, 160, 230), sky = Color3.fromRGB(255, 205, 228),
        tint = Color3.fromRGB(255, 235, 250), sat = 0.25, clock = 17.5,
        recolor = function(c) return c:Lerp(Color3.fromRGB(255, 190, 230), 0.3) end },
    { name = "noir", edge = Color3.fromRGB(235, 235, 235), sky = Color3.fromRGB(150, 150, 150),
        tint = Color3.new(1, 1, 1), sat = -1,
        recolor = function(c)
            local g = 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
            return Color3.new(g, g, g)
        end },
    { name = "neon", edge = Color3.fromRGB(90, 255, 230), sky = Color3.fromRGB(12, 6, 30),
        tint = Color3.fromRGB(220, 200, 255), sat = 0.4, clock = 0,
        recolor = function(c)
            local h, _, v = c:ToHSV()
            return Color3.fromHSV(0.5 + h * 0.4, 0.7, v * 0.7 + 0.1)
        end },
}
local styleIndex, range = 1, 250
local portals = {}
local conns = {}
local fx
local depth = 0
local busy, building, checking, alive = false, false, false, true
local buildId, lastToggle = 0, 0
local ready = false
local lastSafe
local hint, goBtn, titleLabel
local unloadingAll, respawning = false, false
local skeletonEspEnabled = true
local skeletonEspBtn
local lastPocketPos
local lastRestoreAt, restoreCount, restoreWindowStart = 0, 0, 0
local hideState = 0
local active
local terrainRegions = {}
local pendingAdd, pendingRemove = {}, {}
local scanCache, stageFolder
local lastChange, firstChange, watching = 0, 0, false
local dimEsp, dimEspFolder = {}, nil
local levelFolders = {}
local portalFolder = Instance.new("Folder")
portalFolder.Name = "PocketPortals"
portalFolder.Parent = Workspace
local levelRoot = Instance.new("Folder")
levelRoot.Name = "PocketLevels"
levelRoot.Parent = Workspace
local function keep(c) conns[#conns + 1] = c end
local function status(t) if hint then hint.Text = t end end
local function myRoot()
    local c = lp.Character
    return c and c:FindFirstChild("HumanoidRootPart"), c
end
local function new(class, parent, props)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end
local function newActive()
    return { folder = new("Folder", nil, { Name = "PocketCopy" }), parts = {}, known = {} }
end
active = newActive()
local function compact(list)
    local j = 0
    for i = 1, #list do
        local e = list[i]
        if not e.dead then
            j += 1
            list[j] = e
        end
    end
    for i = #list, j + 1, -1 do list[i] = nil end
end
local function newPortalObj(home, facing, groundY, groundMat, level)
    return {
        home = home, facing = facing, groundY = groundY, groundMat = groundMat,
        level = level or 0, seed = math.random(1, 1000000), parent = nil, region = nil, hidden = false,
        views = {}, viewOf = {}, ghosts = {}, worlds = {}, sparks = {}, viewId = 0,
        loading = true, ready = false, unloading = false,
        progress = 0, display = 0, speed = 0.8, pauseUntil = 0, nextChange = 0, doneAt = 0,
        armed = false, burst = false,
    }
end
local function level0List()
    local t = {}
    for _, P in ipairs(portals) do
        if P.level == 0 then t[#t + 1] = P end
    end
    return t
end
local function firstL0()
    for _, P in ipairs(portals) do
        if P.level == 0 then return P end
    end
end
local function allHomes()
    local t = {}
    for _, P in ipairs(level0List()) do t[#t + 1] = P.home end
    return t
end
local function lowestGround()
    local y = math.huge
    for _, P in ipairs(portals) do y = math.min(y, P.groundY) end
    return y
end
local function viewName(P) return (depth == P.level) and "pocket" or "real" end
local function getLevelFolder(k)
    if not levelFolders[k] then levelFolders[k] = new("Folder", nil, { Name = "Level" .. k }) end
    return levelFolders[k]
end
local look = { saved = false }
local lightFlicker = false
local function saveLook()
    if look.saved then return end
    look.saved = true
    look.clock, look.bright, look.amb, look.outAmb = Lighting.ClockTime, Lighting.Brightness, Lighting.Ambient, Lighting.OutdoorAmbient
    look.fogC, look.fogS, look.fogE = Lighting.FogColor, Lighting.FogStart, Lighting.FogEnd
    look.shadows, look.exposure, look.gravity = Lighting.GlobalShadows, Lighting.ExposureCompensation, Workspace.Gravity
end
local function resetProps()
    Lighting.ClockTime, Lighting.Brightness, Lighting.Ambient, Lighting.OutdoorAmbient = look.clock, look.bright, look.amb, look.outAmb
    Lighting.FogColor, Lighting.FogStart, Lighting.FogEnd = look.fogC, look.fogS, look.fogE
    Lighting.GlobalShadows, Lighting.ExposureCompensation = look.shadows, look.exposure
    Workspace.Gravity = look.gravity
end
function PD.applyGfx()
    if depth < 1 then return end
    local g = PD.gfx
    if g.clock then Lighting.ClockTime = g.clock end
    if g.bright then
        Lighting.Brightness = g.bright
        lightFlicker = false
    end
    if g.exposure then Lighting.ExposureCompensation = g.exposure end
    if g.amb then
        local c = Color3.new(g.amb, g.amb, g.amb)
        Lighting.Ambient, Lighting.OutdoorAmbient = c, c
    end
    if g.fog then
        Lighting.FogEnd = g.fog
        Lighting.FogStart = math.min(Lighting.FogStart, g.fog * 0.5)
    end
    if fx then
        if g.sat then fx.Saturation = g.sat end
        if g.contrast then fx.Contrast = g.contrast end
    end
end
function PD.gfxRedraw()
    for _, f in ipairs(PD.redraws) do f() end
end
function PD.clearDream()
    for _, o in ipairs(PD.dreamObjs) do pcall(function() o:Destroy() end) end
    PD.dreamObjs = {}
    if PD.atmSaved then
        local a, props = PD.atmSaved[1], PD.atmSaved[2]
        if a and a.Parent then
            for k, v in pairs(props) do pcall(function() a[k] = v end) end
        end
        PD.atmSaved = nil
    end
end
function PD.dream()
    PD.clearDream()
    local function add(class, props)
        local o = Instance.new(class)
        for k, v in pairs(props) do o[k] = v end
        o.Parent = Lighting
        PD.dreamObjs[#PD.dreamObjs + 1] = o
        return o
    end
    local atm = Lighting:FindFirstChildOfClass("Atmosphere")
    if atm then
        local props = {}
        for _, k in ipairs({ "Density", "Offset", "Color", "Decay", "Glare", "Haze" }) do props[k] = atm[k] end
        PD.atmSaved = { atm, props }
    else
        atm = add("Atmosphere", {})
    end
    atm.Density, atm.Offset = 0.42, 0.25
    atm.Color = Color3.fromRGB(255, 196, 232)
    atm.Decay = Color3.fromRGB(170, 140, 255)
    atm.Glare, atm.Haze = 1, 2.4
    add("BloomEffect", { Intensity = 0.3, Size = 28, Threshold = 1.1 })
    add("SunRaysEffect", { Intensity = 0.05, Spread = 1 })
    add("DepthOfFieldEffect", { FarIntensity = 0.2, FocusDistance = 60, InFocusRadius = 45, NearIntensity = 0 })
    Lighting.Brightness, Lighting.ExposureCompensation = 1, -0.6
    Lighting.Ambient = Color3.fromRGB(130, 105, 165)
    Lighting.OutdoorAmbient = Color3.fromRGB(140, 115, 175)
    Lighting.FogColor = Color3.fromRGB(205, 150, 205)
    Lighting.FogStart, Lighting.FogEnd = 150, 1500
    local T = Workspace.Terrain
    if not T:FindFirstChildOfClass("Clouds") then
        local c = Instance.new("Clouds")
        c.Cover, c.Density, c.Color = 0.75, 0.6, Color3.fromRGB(225, 170, 220)
        c.Parent = T
        PD.dreamObjs[#PD.dreamObjs + 1] = c
    end
end
function PD.own(s)
    if s:GetAttribute("PocketOwn") then return true end
    local n = s.Name
    if n:sub(1, 6) == "Pocket" or n == "PortalHum" then return true end
    if s:FindFirstAncestor("PocketStalker") or s:IsDescendantOf(portalFolder) then return true end
    local l = n:lower()
    return l:find("running", 1, true) or l:find("walking", 1, true) or l:find("footstep", 1, true) and true or false
end
function PD.muteOne(s)
    if not PD.muteOn or not s:IsA("Sound") or PD.muted[s] or PD.own(s) then return end
    PD.muted[s] = s.Volume
    s.Volume = 0
end
function PD.applyMute()
    local want = alive and depth >= 1
    if want and not PD.muteOn then
        PD.muteOn = true
        for _, root in ipairs({ Workspace, game:GetService("SoundService"), lp }) do
            for _, d in ipairs(root:GetDescendants()) do PD.muteOne(d) end
        end
    elseif not want and PD.muteOn then
        PD.muteOn = false
        for s, v in pairs(PD.muted) do
            if s.Parent then pcall(function() s.Volume = v end) end
        end
        PD.muted = {}
    end
end
function PD.updateDimSound()
    local want = alive and depth >= 1
    if want and not PD.dimSnd then
        local snd = Instance.new("Sound")
        snd.Name = "PocketDimAmbience"
        snd:SetAttribute("PocketOwn", true)
        snd.SoundId, snd.Volume, snd.Looped = PD.dimSoundId, PD.dimVolume, true
        snd.Parent = game:GetService("SoundService")
        pcall(function() snd:Play() end)
        PD.dimSnd = snd
    elseif not want and PD.dimSnd then
        pcall(function() PD.dimSnd:Stop() end)
        PD.dimSnd:Destroy()
        PD.dimSnd = nil
    end
end
local function applyLook()
    if fx then fx:Destroy() fx = nil end
    PD.clearDream()
    lightFlicker = false
    if depth == 0 then
        if look.saved then
            resetProps()
            look.saved = false
        end
        return
    end
    saveLook()
    resetProps()
    fx = Instance.new("ColorCorrectionEffect")
    if depth == 1 then
        local st = STYLES[styleIndex]
        fx.Saturation, fx.TintColor = st.sat, st.tint
        if st.clock then Lighting.ClockTime = st.clock end
    else
        local w = depth - 1
        local hue = (depth * 0.137) % 1
        local c = Color3.fromRGB(232, 214, 120):Lerp(Color3.fromHSV(hue, 0.5, 0.95), math.clamp((w - 3) / 6, 0, 0.85))
        Lighting.ClockTime = 12
        Lighting.GlobalShadows = false
        Lighting.Ambient = c:Lerp(Color3.new(0, 0, 0), 0.4)
        Lighting.OutdoorAmbient = Lighting.Ambient
        look.weirdBright = 1 + 0.15 * math.min(w, 8)
        Lighting.Brightness = look.weirdBright
        Lighting.FogColor = c:Lerp(Color3.new(0, 0, 0), 0.25)
        Lighting.FogStart = 0
        Lighting.FogEnd = math.max(70, 800 / (1 + w * 0.75))
        fx.TintColor = c:Lerp(Color3.new(1, 1, 1), 0.55)
        fx.Saturation = (w >= 5) and math.min(0.7, 0.1 * w) or (-0.15 + 0.05 * w)
        fx.Contrast = math.min(0.1 + 0.04 * w, 0.5)
        Workspace.Gravity = look.gravity * math.max(0.2, 1 - 0.12 * w)
        lightFlicker = w >= 3
    end
    fx.Parent = Lighting
    PD.applyGfx()
end
keep(RunService.RenderStepped:Connect(function()
    if lightFlicker and look.saved and look.weirdBright then
        local n = math.noise(os.clock() * 7, depth, 0)
        Lighting.Brightness = look.weirdBright * (1 + n * 0.35)
    end
end))
local function clearGhosts(P)
    for _, g in pairs(P.ghosts) do g.model:Destroy() end
    table.clear(P.ghosts)
end
local function clearAllGhosts()
    for _, P in ipairs(portals) do clearGhosts(P) end
end
local function makeGhost(char)
    char.Archivable = true
    for _, d in ipairs(char:GetDescendants()) do d.Archivable = true end
    local m = char:Clone()
    local a, b, links = char:GetDescendants(), m:GetDescendants(), {}
    for i, p in ipairs(a) do
        if p:IsA("BasePart") and b[i] and b[i]:IsA("BasePart") then
            b[i].Anchored = true
            links[#links + 1] = { p, b[i] }
        end
    end
    for _, d in ipairs(b) do
        if d:IsA("LuaSourceContainer") or d:IsA("Sound") then d:Destroy() end
    end
    return { char = char, model = m, links = links }
end
local function updateGhosts(P, normal, world)
    for plr, g in pairs(P.ghosts) do
        if plr.Character ~= g.char then
            g.model:Destroy()
            P.ghosts[plr] = nil
        end
    end
    for _, plr in ipairs(Players:GetPlayers()) do
        local char = plr.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if plr ~= lp and root then
            local rel = root.Position - P.home
            local g = P.ghosts[plr]
            if rel.Magnitude > range + 100 then
                if g then g.model.Parent = nil end
                continue
            end
            if not g then
                g = makeGhost(char)
                P.ghosts[plr] = g
            end
            for _, l in ipairs(g.links) do l[2].CFrame = l[1].CFrame end
            g.model.Parent = (rel:Dot(normal) < 0) and world or nil
        end
    end
end
local SKEL_BONES = {
    { "LowerTorso", "UpperTorso" }, { "UpperTorso", "Head" },
    { "UpperTorso", "LeftUpperArm" }, { "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" },
    { "UpperTorso", "RightUpperArm" }, { "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" },
    { "LowerTorso", "LeftUpperLeg" }, { "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" },
    { "LowerTorso", "RightUpperLeg" }, { "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" },
}
local function findBone(char, name)
    local p = char:FindFirstChild(name)
    if p then return p end
    local r6 = {
        LowerTorso = "Torso", UpperTorso = "Torso",
        LeftUpperArm = "Left Arm", LeftLowerArm = "Left Arm", LeftHand = "Left Arm",
        RightUpperArm = "Right Arm", RightLowerArm = "Right Arm", RightHand = "Right Arm",
        LeftUpperLeg = "Left Leg", LeftLowerLeg = "Left Leg", LeftFoot = "Left Leg",
        RightUpperLeg = "Right Leg", RightLowerLeg = "Right Leg", RightFoot = "Right Leg",
    }
    local alt = r6[name]
    return alt and char:FindFirstChild(alt)
end
local function clearDimEsp()
    for _, s in pairs(dimEsp) do
        for _, l in ipairs(s.lines) do l.part:Destroy() end
    end
    table.clear(dimEsp)
    if dimEspFolder then
        dimEspFolder:Destroy()
        dimEspFolder = nil
    end
end
local function makeDimEsp(char, folder)
    local entry = { char = char, lines = {}, seen = {} }
    for _, pair in ipairs(SKEL_BONES) do
        local a = findBone(char, pair[1])
        local b = findBone(char, pair[2])
        if a and b then
            local key = a.Name < b.Name and (a.Name .. "|" .. b.Name) or (b.Name .. "|" .. a.Name)
            if not entry.seen[key] then
                entry.seen[key] = true
                local part = Instance.new("Part")
                part.Anchored = true
                part.CanCollide = false
                part.CanQuery = false
                part.CanTouch = false
                part.CastShadow = false
                part.Transparency = 1
                part.Size = Vector3.new(0.12, 0.12, 1)
                local box = Instance.new("BoxHandleAdornment")
                box.Adornee = part
                box.AlwaysOnTop = true
                box.ZIndex = 1
                box.Transparency = 0
                box.Color3 = STYLES[1].edge
                box.Size = part.Size
                box.Visible = false
                box.Parent = part
                part.Parent = folder
                entry.lines[#entry.lines + 1] = { a = a, b = b, part = part, box = box }
            end
        end
    end
    return entry
end
local function inQuad(q, p)
    local pos, neg = false, false
    for i = 1, 4 do
        local a, b = q[i], q[i % 4 + 1]
        local c = (b.X - a.X) * (p.Y - a.Y) - (b.Y - a.Y) * (p.X - a.X)
        if c > 0 then pos = true elseif c < 0 then neg = true end
    end
    return not (pos and neg)
end
local function updateDimEsp()
    local f0 = firstL0()
    if not (alive and depth >= 1 and skeletonEspEnabled and f0) then
        if dimEspFolder or next(dimEsp) then clearDimEsp() end
        return
    end
    if not dimEspFolder then
        dimEspFolder = new("Folder", Workspace, { Name = "PocketESP" })
    end
    local off = levelOff(depth)
    local cam = Workspace.CurrentCamera
    local doors = {}
    if cam and depth == 1 then
        for _, P in ipairs(portals) do
            if P.part and P.level == 0 and not P.hidden then
                local cf = P.part.CFrame
                local quad = {}
                for _, c in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
                    local v = cam:WorldToViewportPoint(cf * Vector3.new(c[1] * PW / 2, c[2] * PH / 2, 0))
                    if v.Z <= 0 then quad = nil break end
                    quad[#quad + 1] = Vector2.new(v.X, v.Y)
                end
                if quad then doors[#doors + 1] = { quad = quad, pn = cf.LookVector, home = P.home } end
            end
        end
    end
    for plr, s in pairs(dimEsp) do
        if plr.Parent ~= Players or plr.Character ~= s.char then
            for _, l in ipairs(s.lines) do l.part:Destroy() end
            dimEsp[plr] = nil
        end
    end
    local homeY = f0.home.Y
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr == lp then continue end
        local char = plr.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local s = dimEsp[plr]
        if not root or math.abs(root.Position.Y - homeY) >= 2000 then
            if s then for _, l in ipairs(s.lines) do l.box.Visible = false end end
            continue
        end
        if not s then
            s = makeDimEsp(char, dimEspFolder)
            dimEsp[plr] = s
        end
        local showing = {}
        for _, door in ipairs(doors) do
            local rel = root.Position - door.home
            if rel.Magnitude <= range + 100 and rel:Dot(door.pn) < 0 then showing[#showing + 1] = door end
        end
        for _, l in ipairs(s.lines) do
            local a, b = l.a, l.b
            if a.Parent and b.Parent then
                local pa, pb = a.Position + off, b.Position + off
                local d = (pb - pa).Magnitude
                if d > 0.05 then
                    local size = Vector3.new(0.12, 0.12, d)
                    l.part.Size = size
                    l.part.CFrame = CFrame.lookAt((pa + pb) * 0.5, pb)
                    l.box.Size = size
                    local show = true
                    if #showing > 0 then
                        local v = cam:WorldToViewportPoint((pa + pb) * 0.5)
                        if v.Z > 0 then
                            local p2 = Vector2.new(v.X, v.Y)
                            for _, door in ipairs(showing) do
                                if inQuad(door.quad, p2) then show = false break end
                            end
                        end
                    end
                    l.box.Visible = show
                else
                    l.box.Visible = false
                end
            else
                l.box.Visible = false
            end
        end
    end
end
keep(RunService.RenderStepped:Connect(updateDimEsp))
local function refreshView(P)
    if not P.part or P.hidden then return end
    local name = viewName(P)
    local st = STYLES[depth > 0 and 1 or styleIndex]
    if P.exit and depth ~= P.level then
        P.vp.BackgroundColor3 = (P.level >= 2) and Color3.fromRGB(150, 138, 84) or STYLES[styleIndex].sky
    elseif P.exit then
        local lower = P.level - 1
        P.vp.BackgroundColor3 = (lower >= 2) and Color3.fromRGB(150, 138, 84) or STYLES[lower == 1 and styleIndex or 1].sky
    else
        P.vp.BackgroundColor3 = (P.level >= 1 or depth >= 2) and Color3.fromRGB(150, 138, 84) or st.sky
    end
    for k, w in pairs(P.worlds) do w.Parent = (k == name) and P.vp or nil end
    local n = P.part.CFrame.LookVector
    for _, v in ipairs(P.views) do
        if not v.dead then
            local p = v[name]
            if p then
                local cf, h = p.CFrame, p.Size / 2
                local reach = math.abs(n:Dot(cf.RightVector)) * h.X + math.abs(n:Dot(cf.UpVector)) * h.Y
                    + math.abs(n:Dot(cf.LookVector)) * h.Z
                p.Parent = ((p.Position - P.home):Dot(n) - reach < -0.05) and P.worlds[name] or nil
            end
        end
    end
end
local function refreshAll()
    for _, P in ipairs(portals) do refreshView(P) end
end
local function animate(P, dt)
    if not (P.loading or P.unloading) then return end
    local now = os.clock()
    if now >= P.nextChange then
        P.nextChange = now + (0.35 + math.random() * 0.9)
        P.speed = 0.35 + math.random() * 1.25
        if math.random() < 0.38 then
            P.pauseUntil = now + (0.2 + math.random() * 0.75)
        end
    end
    local step = math.max(dt or 0, 0) * P.speed
    if now >= P.pauseUntil then
        if P.unloading then
            P.display = math.max(0, P.display - step)
        else
            local target = math.clamp(P.progress, 0, 1)
            if P.display < target then P.display = math.min(target, P.display + step) end
        end
    end
end
local function vfx(P)
    if not P.part then return end
    if P.hidden then
        P.emit.Rate = 0
        return
    end
    local animating = P.loading or P.unloading
    local progress = math.clamp(P.display, 0, 1)
    P.spark.CFrame = P.part.CFrame * CFrame.new(0, -PH / 2 + progress * PH, -0.25)
    P.emit.Rate = animating and 50 or 0
    if animating then
        P.burst = false
    elseif P.ready and P.doneAt > 0 and not P.burst then
        P.burst = true
        P.burstEmit:Emit(90)
    end
end
local function stepSparks(P, dt, lineY, emit)
    local spawned = 0
    for _, s in ipairs(P.sparks) do
        if s.life > 0 then
            s.life -= dt
            s.x += s.vx * dt
            s.y += s.vy * dt
            s.vy += 40 * dt
            if s.life <= 0 then
                s.f.Visible = false
            else
                s.f.Position = UDim2.fromOffset(s.x, s.y)
                s.f.BackgroundTransparency = 1 - math.clamp(s.life / s.max, 0, 1)
            end
        elseif emit and spawned < 2 and math.random() < 0.7 then
            spawned += 1
            s.max = 0.5 + math.random() * 0.6
            s.life = s.max
            s.x, s.y = math.random() * PW * K, lineY
            s.vx, s.vy = (math.random() - 0.5) * 60, -(30 + math.random() * 90)
            local sz = 2 + math.floor(math.random() * 4)
            s.f.Size = UDim2.fromOffset(sz, sz)
            s.f.Position = UDim2.fromOffset(s.x, s.y)
            s.f.BackgroundTransparency = 0
            s.f.Visible = true
        end
    end
end
local function drawPortal(P, cam, dt)
    local sg = P.face
    local cf = P.part.CFrame
    local n, E = cf.LookVector, cam.CFrame.Position
    local rel = cf.Position - E
    local d = -rel:Dot(n)
    if d < 0.4 or d > 150 then sg.Enabled = false return end
    local cx, cy = rel:Dot(-cf.RightVector), rel:Dot(cf.UpVector)
    local xmin, xmax, ymin, ymax = cx - PWI / 2, cx + PWI / 2, cy - PHI / 2, cy + PHI / 2
    local T = math.clamp(math.max(math.abs(xmin), math.abs(xmax), math.abs(ymin), math.abs(ymax)) / d, 0.05, 1.5)
    local sx0, sx1 = 0.5 + 0.5 * xmin / d / T, 0.5 + 0.5 * xmax / d / T
    local sy0, sy1 = 0.5 - 0.5 * ymax / d / T, 0.5 - 0.5 * ymin / d / T
    local fw, fh = sx1 - sx0, sy1 - sy0
    if fw < 1e-4 or fh < 1e-4 or PWI * K / fw > 2600 or PHI * K / fh > 2600 then sg.Enabled = false return end
    sg.Enabled = true
    P.vp.Size = UDim2.fromScale(1 / fw, 1 / fh)
    P.vp.Position = UDim2.fromScale(-sx0 / fw, -sy0 / fh)
    local doorLevel = (depth == P.level) and P.level or (P.exit and (P.level - 1) or (P.level + 1))
    local eye = E - levelOff(doorLevel)
    P.vcam.CFrame = CFrame.lookAt(eye, eye - n)
    P.vcam.FieldOfView = math.deg(2 * math.atan(T))
    local st = STYLES[depth > 0 and 1 or styleIndex]
    local now = os.clock()
    if P.loading or P.unloading then
        local progress = math.clamp(P.display, 0, 1)
        local pulse = 0.1 + 0.1 * math.sin(now * 8)
        local lineY = (1 - progress) * PH * K
        P.reveal.Size = UDim2.fromScale(1, progress)
        P.bar.Visible = true
        P.bar.Position = UDim2.new(0, 0, 1 - progress, 0)
        P.bar.Size = UDim2.new(1, 0, 0, 3)
        P.bar.BackgroundColor3 = GREEN
        P.bar.BackgroundTransparency = pulse
        P.glow.Visible = true
        P.glow.Position = UDim2.new(0, 0, 1 - progress, 0)
        P.pct.Text = string.format("%d%%", math.floor(progress * 100 + 0.5))
        P.pct.TextTransparency = pulse
        P.stroke.Color = GREEN
        P.stroke.Transparency = 0.25 + 0.4 * (0.5 + 0.5 * math.sin(now * 6))
        P.flash.BackgroundTransparency = 1
        stepSparks(P, dt or 0.016, lineY, true)
    elseif P.ready and P.doneAt > 0 then
        local since = now - P.doneAt
        P.reveal.Size = UDim2.fromScale(1, 1)
        P.pct.Text = ""
        P.glow.Visible = false
        P.bar.Visible = true
        P.bar.Position = UDim2.new(0, 0, 0, 0)
        P.bar.Size = UDim2.new(1, 0, 0, 2)
        if since < 0.6 then
            P.bar.BackgroundTransparency = 0
            P.bar.BackgroundColor3 = GREEN
            P.flash.BackgroundTransparency = 0.35 + 0.65 * (since / 0.6)
        else
            P.bar.BackgroundTransparency = 0.88
            P.bar.BackgroundColor3 = st.edge
            P.flash.BackgroundTransparency = 1
        end
        if since < 1 then
            P.stroke.Color = GREEN
            P.stroke.Transparency = since
        else
            P.stroke.Transparency = 1
        end
        stepSparks(P, dt or 0.016, 0, false)
    else
        P.reveal.Size = UDim2.fromScale(1, 1)
        P.bar.Visible = false
        P.glow.Visible = false
        P.pct.Text = ""
        P.stroke.Transparency = 1
        P.flash.BackgroundTransparency = 1
    end
    if P.level == 0 then
        updateGhosts(P, n, (depth > 0) and P.worlds.real or P.worlds.pocket)
    end
end
local function updatePortals(dt)
    local cam = Workspace.CurrentCamera
    for _, P in ipairs(portals) do
        if P.part then
            animate(P, dt)
            vfx(P)
            if cam and not P.hidden then drawPortal(P, cam, dt) end
        end
    end
end
RunService:BindToRenderStep("PocketPortalView", Enum.RenderPriority.Camera.Value + 10, updatePortals)
local function createPortal(P)
    local cf = CFrame.lookAt(P.home + levelOff(P.level), P.home + levelOff(P.level) + P.facing)
    local part = new("Part", portalFolder, { Name = "PocketPortal", Anchored = true, CanCollide = false,
        CanQuery = false, CanTouch = false, CastShadow = false, Transparency = 1,
        Size = Vector3.new(PW, PH, 0.2), CFrame = cf })
    P.part = part
    P.sound = new("Sound", part, { Name = "PortalHum", SoundId = SOUND_ID, Looped = true, Volume = SND_VOLUME,
        RollOffMode = Enum.RollOffMode.Linear, RollOffMinDistance = SND_MIN, RollOffMaxDistance = SND_MAX })
    pcall(function() P.sound:Play() end)
    P.spark = new("Part", portalFolder, { Name = "PortalSpark", Anchored = true, CanCollide = false,
        CanQuery = false, CanTouch = false, CastShadow = false, Transparency = 1,
        Size = Vector3.new(PWI, 0.1, 0.1), CFrame = cf })
    P.emit = new("ParticleEmitter", P.spark, {
        Texture = SPARK_TEX, Color = ColorSequence.new(GREEN, Color3.fromRGB(210, 255, 220)),
        LightEmission = 1, Rate = 0, Lifetime = NumberRange.new(0.5, 1.1), Speed = NumberRange.new(2, 7),
        SpreadAngle = Vector2.new(40, 40), EmissionDirection = Enum.NormalId.Front,
        Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 0) }),
        Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) }),
        Acceleration = Vector3.new(0, 3, 0), Drag = 1.5, Shape = Enum.ParticleEmitterShape.Box })
    P.burstEmit = new("ParticleEmitter", part, {
        Texture = SPARK_TEX, Color = ColorSequence.new(Color3.fromRGB(210, 255, 220), GREEN),
        LightEmission = 1, Rate = 0, Lifetime = NumberRange.new(0.7, 1.4), Speed = NumberRange.new(4, 10),
        SpreadAngle = Vector2.new(55, 55), EmissionDirection = Enum.NormalId.Front,
        Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 0) }),
        Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) }),
        Acceleration = Vector3.new(0, 1.5, 0), Drag = 2, Shape = Enum.ParticleEmitterShape.Box })
    local face = new("SurfaceGui", lp:WaitForChild("PlayerGui"), { Name = "PocketFace", Adornee = part,
        ResetOnSpawn = false, Face = Enum.NormalId.Front, LightInfluence = 0, ClipsDescendants = true,
        SizingMode = Enum.SurfaceGuiSizingMode.FixedSize, CanvasSize = Vector2.new(PW * K, PH * K) })
    P.face = face
    P.reveal = new("Frame", face, { Size = UDim2.fromScale(1, 0), Position = UDim2.fromScale(0, 1),
        AnchorPoint = Vector2.new(0, 1), BackgroundTransparency = 1, BorderSizePixel = 0, ClipsDescendants = true })
    local frame = new("Frame", P.reveal, { Size = UDim2.fromOffset(PW * K, PH * K), Position = UDim2.fromScale(0, 1),
        AnchorPoint = Vector2.new(0, 1), BorderSizePixel = 0, BackgroundColor3 = Color3.fromRGB(232, 230, 218) })
    local inner = new("Frame", frame, { Size = UDim2.fromOffset(PWI * K, PHI * K), BorderSizePixel = 0,
        Position = UDim2.fromOffset((PW - PWI) / 2 * K, (PH - PHI) / 2 * K), ClipsDescendants = true })
    P.stroke = new("UIStroke", inner, { Color = GREEN, Thickness = 3, Transparency = 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
    P.vp = new("ViewportFrame", inner, { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0,
        Ambient = Color3.fromRGB(150, 150, 150) })
    P.vcam = new("Camera", P.vp, {})
    P.vp.CurrentCamera = P.vcam
    P.worlds.real, P.worlds.pocket = Instance.new("WorldModel"), Instance.new("WorldModel")
    P.glow = new("Frame", face, { Size = UDim2.new(1, 0, 0, 120), Position = UDim2.fromScale(0, 1),
        BorderSizePixel = 0, BackgroundColor3 = GREEN, ZIndex = 4, Visible = false })
    new("UIGradient", P.glow, { Rotation = 90, Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 1) }) })
    P.bar = new("Frame", face, { Size = UDim2.new(1, 0, 0, 3), Position = UDim2.fromScale(0, 1),
        AnchorPoint = Vector2.new(0, 0.5), BorderSizePixel = 0, BackgroundTransparency = 1,
        BackgroundColor3 = GREEN, ZIndex = 6, Visible = false })
    P.pct = new("TextLabel", face, { Size = UDim2.fromOffset(80, 18), Position = UDim2.new(0.5, 0, 1, -10),
        AnchorPoint = Vector2.new(0.5, 1), BackgroundTransparency = 1, Text = "", Font = Enum.Font.Code,
        TextSize = 15, TextColor3 = GREEN, ZIndex = 8 })
    P.flash = new("Frame", face, { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0,
        BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 1, ZIndex = 9 })
    for i = 1, 16 do
        P.sparks[i] = { f = new("Frame", face, { Size = UDim2.fromOffset(3, 3), BorderSizePixel = 0,
            BackgroundColor3 = Color3.fromRGB(200, 255, 210), ZIndex = 7, Visible = false,
            AnchorPoint = Vector2.new(0.5, 0.5) }), life = 0, max = 1, x = 0, y = 0, vx = 0, vy = 0 }
    end
    for _, w in ipairs({
        { Vector3.new(0, 0, 1.3), Vector3.new(PW + 0.6, PH, 0.2) },
        { Vector3.new(-PW / 2 - 0.4, 0, 0.7), Vector3.new(0.3, PH, 1.4) },
        { Vector3.new(PW / 2 + 0.4, 0, 0.7), Vector3.new(0.3, PH, 1.4) },
        { Vector3.new(0, PH / 2 + 0.15, 0.7), Vector3.new(PW + 0.6, 0.3, 1.4) },
    }) do
        local p = new("Part", part, { Name = "PortalFrame", Anchored = true, Transparency = 1, CastShadow = false,
            CanCollide = false, CanTouch = false, CanQuery = false, Size = w[2], CFrame = cf * CFrame.new(w[1]) })
        new("Vector3Value", p, { Name = "At", Value = w[1] })
    end
end
local function dropCopy(e)
    if e.dead then return end
    e.dead = true
    if active.known[e.src] == e then active.known[e.src] = nil end
    e.copy:Destroy()
end
local function dropView(P, v)
    if v.dead then return end
    v.dead = true
    if v.src and P.viewOf[v.src] == v then P.viewOf[v.src] = nil end
    if v.real then v.real:Destroy() end
    if v.pocket then v.pocket:Destroy() end
end
local function clearViews(P)
    for _, v in ipairs(P.views) do dropView(P, v) end
    P.views, P.viewOf = {}, {}
end
local function inAnyView(src)
    for _, P in ipairs(portals) do
        if P.viewOf[src] then return true end
    end
    return false
end
local function clearTerrain()
    local T = Workspace.Terrain
    for key, r in pairs(terrainRegions) do
        T:FillBlock(r.CFrame, r.Size, Enum.Material.Air)
        terrainRegions[key] = nil
    end
end
local function wipe()
    buildId += 1
    ready = false
    if stageFolder then stageFolder:Destroy() stageFolder = nil end
    active.folder:Destroy()
    active = newActive()
    hideState = 0
    clearTerrain()
    PD.seenTerrain = {}
    for _, P in ipairs(portals) do
        clearViews(P)
        clearGhosts(P)
        P.ready, P.loading, P.progress, P.display, P.doneAt = false, false, 0, 0, 0
    end
    table.clear(pendingAdd)
    table.clear(pendingRemove)
    scanCache = nil
end
local function cloneOne(src)
    local was = src.Archivable
    src.Archivable = true
    local c = src:Clone()
    src.Archivable = was
    for _, x in ipairs(c:GetDescendants()) do
        if x:IsA("BasePart") or x:IsA("LuaSourceContainer") or x:IsA("Sound") or x:IsA("JointInstance")
            or x:IsA("WeldConstraint") or x:IsA("Constraint") or x:IsA("ClickDetector") or x:IsA("ProximityPrompt") then
            x:Destroy()
        end
    end
    local seat = c:IsA("Seat") or c:IsA("VehicleSeat")
    c.Anchored, c.CanTouch = true, seat   -- seats must stay touchable so you can sit on them
    if c:IsA("SpawnLocation") then c.Enabled = false end
    return c
end
local function inCharacter(d)
    local p = d.Parent
    while p and p ~= Workspace do
        if p:FindFirstChildOfClass("Humanoid") then return true end
        p = p.Parent
    end
    return false
end
local function ours(d)
    return d:IsDescendantOf(portalFolder) or d:IsDescendantOf(active.folder) or d:IsDescendantOf(levelRoot)
        or (dimEspFolder ~= nil and d:IsDescendantOf(dimEspFolder))
end
local function eligible(d)
    local f0 = firstL0()
    if not f0 or not d:IsA("BasePart") or d:IsA("Terrain") then return false end
    if ours(d) then return false end
    if d.Transparency >= 0.98 and not d.CanCollide then return false end
    local partName = string.lower(d.Name):gsub("[%s%-]", "_")
    if partName:find("door_frame", 1, true) or partName == "doorframe" then return false end
    if math.abs(d.Position.Y - f0.home.Y) >= 2000 then return false end
    return not inCharacter(d)
end
local function scan(anchors)
    local bands = {}
    for i = 1, BANDS do bands[i] = {} end
    for i, d in ipairs(Workspace:GetDescendants()) do
        if i % 4000 == 0 then task.wait() end
        if eligible(d) then
            local sz = d.Size
            local best, pos = math.huge, d.Position
            for _, a in ipairs(anchors) do
                local m = (pos - a).Magnitude
                if m < best then best = m end
            end
            local dist = best - math.max(sz.X, sz.Y, sz.Z) / 2
            local b = math.clamp(math.floor(math.max(dist, 0) / BAND) + 1, 1, BANDS)
            local band = bands[b]
            band[#band + 1] = { d, dist }
        end
    end
    local list = {}
    for _, band in ipairs(bands) do
        for _, e in ipairs(band) do list[#list + 1] = e end
    end
    return list
end
local function getScan()
    if not scanCache then scanCache = scan(allHomes()) end
    return scanCache
end
local function worthCopying(src)
    local sz = src.Size
    return src.CanCollide or math.max(sz.X, sz.Y, sz.Z) >= 1.5
end
local function addCopy(src, parent)
    local ok, c = pcall(cloneOne, src)
    if not ok then return nil end
    local e = { copy = c, color = c.Color, src = src, cf = src.CFrame }
    c.CastShadow = false
    c.Color = STYLES[styleIndex].recolor(c.Color)
    c.CFrame = c.CFrame + OFFSET
    c.Parent = parent
    return e
end
local function register(e)
    active.parts[#active.parts + 1] = e
    active.known[e.src] = e
    if depth >= 1 then e.src.LocalTransparencyModifier = 1 end
end
local function makeView(src, st)
    local ok, c = pcall(cloneOne, src)
    if not ok then return nil end
    local p = c:Clone()
    p.Color = st.recolor(p.Color)
    return { src = src, real = c, pocket = p, cf = src.CFrame }
end
local function buildViews(P, list)
    if not P.part or P.level ~= 0 then return end
    P.viewId += 1
    local mine = P.viewId
    list = list or getScan()
    if mine ~= P.viewId or not P.part then return end
    local st = STYLES[styleIndex]
    local nb = math.ceil(range / BAND) + 1
    local bands = {}
    for i = 1, nb do bands[i] = {} end
    for i, e in ipairs(list) do
        if i % 4000 == 0 then
            task.wait()
            if mine ~= P.viewId or not P.part then return end
        end
        local src = e[1]
        if src.Parent and src.Transparency < 0.98 then
            local sz = src.Size
            local dist = (src.Position - P.home).Magnitude - math.max(sz.X, sz.Y, sz.Z) / 2
            if dist <= range then
                local band = bands[math.clamp(math.floor(math.max(dist, 0) / BAND) + 1, 1, nb)]
                band[#band + 1] = src
            end
        end
    end
    local fresh, freshOf = {}, {}
    for _, band in ipairs(bands) do
        for _, src in ipairs(band) do
            if #fresh >= VIEWP then break end
            local v = P.viewOf[src]
            if v and not v.dead and v.cf == src.CFrame then
                v.pocket.Color = st.recolor(v.real.Color)
            else
                v = makeView(src, st)
            end
            if v then
                fresh[#fresh + 1] = v
                freshOf[src] = v
                if #fresh % 200 == 0 then
                    task.wait()
                    if mine ~= P.viewId or not P.part then return end
                end
            end
        end
    end
    if mine ~= P.viewId or not P.part then return end
    if P.groundMat then
        local col = Color3.fromRGB(100, 130, 90)
        pcall(function() col = Workspace.Terrain:GetMaterialColor(P.groundMat) end)
        local function plane(c)
            return new("Part", nil, { Anchored = true, Size = Vector3.new(range * 3, 2, range * 3),
                CFrame = CFrame.new(P.home.X, P.groundY - 1, P.home.Z), Color = c,
                Material = Enum.Material.Grass, CustomPhysicalProperties = GROUND_PHYS })
        end
        fresh[#fresh + 1] = { real = plane(col), pocket = plane(st.recolor(col)) }
    end
    local keepSet = {}
    for _, v in ipairs(fresh) do keepSet[v] = true end
    for _, v in ipairs(P.views) do
        if not keepSet[v] then dropView(P, v) end
    end
    P.views, P.viewOf = fresh, freshOf
    refreshView(P)
end
local function buildRegionViews(P)
    local R = P.region
    if not R or not P.part then return end
    P.viewId += 1
    local mine = P.viewId
    local offA, offB = levelOff(P.level), levelOff(P.level + 1)
    local fresh = {}
    for i, e in ipairs(R.entries) do
        if #fresh >= VIEWP or e.dist > range then break end
        if e.copy.Parent then
            local v = { pocket = e.copy:Clone() }
            v.pocket.CFrame = e.copy.CFrame - offB
            v.pocket.Parent = nil
            if e.src and e.src.Parent then
                local ok, r = pcall(cloneOne, e.src)
                if ok then
                    r.CFrame = e.src.CFrame - offA
                    v.real = r
                end
            end
            fresh[#fresh + 1] = v
        end
        if i % 150 == 0 then
            task.wait()
            if mine ~= P.viewId or not P.part then return end
        end
    end
    if mine ~= P.viewId or not P.part then return end
    if P.groundMat then
        local col = Color3.fromRGB(100, 130, 90)
        pcall(function() col = Workspace.Terrain:GetMaterialColor(P.groundMat) end)
        fresh[#fresh + 1] = { real = new("Part", nil, { Anchored = true, Size = Vector3.new(range * 3, 2, range * 3),
            CFrame = CFrame.new(P.home.X, P.groundY - 1, P.home.Z), Color = col,
            Material = Enum.Material.Grass, CustomPhysicalProperties = GROUND_PHYS }) }
    end
    clearViews(P)
    P.views = fresh
    refreshView(P)
end
local function buildViewsFor(P)
    if P.exit then return end
    if P.level == 0 then buildViews(P) else buildRegionViews(P) end
end
local function terrainChunks(plist)
    local T, size, byKey = Workspace.Terrain, 128, {}
    local ext = T.MaxExtents
    local lo = Vector3.new(ext.Min.X, ext.Min.Y, ext.Min.Z) * 4
    local hi = (Vector3.new(ext.Max.X, ext.Max.Y, ext.Max.Z) + Vector3.new(1, 1, 1)) * 4
    for _, P in ipairs(plist) do
        local home = P.home
        local ylo = math.max(lo.Y, math.floor((P.groundY - 512) / 4) * 4)
        local yhi = math.min(hi.Y, math.floor((P.groundY + 512) / 4) * 4)
        if yhi > ylo then
            local x0 = math.max(math.floor((home.X - TERRAIN_R) / size) * size, math.floor(lo.X / size) * size)
            local x1 = math.min(home.X + TERRAIN_R, hi.X - 1)
            local z0 = math.max(math.floor((home.Z - TERRAIN_R) / size) * size, math.floor(lo.Z / size) * size)
            local z1 = math.min(home.Z + TERRAIN_R, hi.Z - 1)
            for x = x0, x1, size do
                for z = z0, z1, size do
                    local dist = Vector2.new(x + 64 - home.X, z + 64 - home.Z).Magnitude
                    local key = x .. ":" .. z
                    local c = byKey[key]
                    if not c then
                        byKey[key] = { Vector3.new(x, ylo, z), Vector3.new(x + size, yhi, z + size), dist, key }
                    elseif dist < c[3] then
                        c[3] = dist
                    end
                end
            end
        end
    end
    local out = {}
    for _, c in pairs(byKey) do out[#out + 1] = c end
    table.sort(out, function(a, b) return a[3] < b[3] end)
    return out
end
local function copyChunk(c, newKeys)
    local T = Workspace.Terrain
    local mats, occ = T:ReadVoxels(Region3.new(c[1], c[2]), 4)
    PD.seenTerrain[c[4]] = true
    for _, plane in ipairs(mats) do
        for _, column in ipairs(plane) do
            for _, m in ipairs(column) do
                if m ~= Enum.Material.Air then
                    local dest = Region3.new(c[1] + OFFSET, c[2] + OFFSET)
                    T:WriteVoxels(dest, 4, mats, occ)
                    terrainRegions[c[4]] = dest
                    newKeys[c[4]] = true
                    return
                end
            end
        end
    end
end
local function clearStaleTerrain(newKeys)
    local T = Workspace.Terrain
    for key, r in pairs(terrainRegions) do
        if not newKeys[key] then
            T:FillBlock(r.CFrame, r.Size, Enum.Material.Air)
            terrainRegions[key] = nil
        end
    end
end
local function syncMap()
    local id = buildId
    local first = not ready
    status(first and "copying whole map..." or "map changed, updating...")
    local set = level0List()
    local function setProgress(v)
        for _, P in ipairs(set) do P.progress = v end
    end
    for _, P in ipairs(set) do
        P.loading, P.unloading, P.doneAt = true, false, 0
        P.display, P.pauseUntil, P.nextChange, P.progress = 0, 0, 0, 0
        pcall(function() lp:RequestStreamAroundAsync(P.home, 5) end)
    end
    table.clear(pendingAdd)
    table.clear(pendingRemove)
    scanCache = nil
    local list = scan(allHomes())
    scanCache = list
    if id ~= buildId then return end
    local chunks = terrainChunks(set)
    for _, P in ipairs(set) do
        buildViews(P, list)
        if id ~= buildId then return end
    end
    local seen, toAdd = {}, {}
    for i, e in ipairs(list) do
        seen[e[1]] = true
        if i <= MAXP and not active.known[e[1]] then toAdd[#toAdd + 1] = e end
    end
    local stage = first and active.folder or Instance.new("Folder")
    if not first then stageFolder = stage end
    local staged, newKeys = {}, {}
    local pi, ci, t = 1, 1, os.clock()
    local buildStartedAt = t
    local function pause()
        local raw = (pi + ci - 2) / math.max(#toAdd + #chunks, 1)
        setProgress(math.clamp(raw * 0.90, 0, 0.90))
        if os.clock() - t > 0.02 then task.wait() t = os.clock() end
        return id == buildId
    end
    local function doParts(maxDist)
        while pi <= #toAdd and toAdd[pi][2] <= maxDist and pause() do
            local src = toAdd[pi][1]
            pi += 1
            if src.Parent and worthCopying(src) then
                local e = addCopy(src, stage)
                if e then
                    if first then register(e) else staged[#staged + 1] = e end
                end
            end
        end
    end
    local function doTerrain(maxDist)
        while ci <= #chunks and chunks[ci][3] <= maxDist and pause() do
            local ok, err = pcall(copyChunk, chunks[ci], newKeys)
            if not ok then warn("pocket terrain: " .. tostring(err)) end
            ci += 1
        end
    end
    local function abort()
        if not first then stage:Destroy() stageFolder = nil end
    end
    doTerrain(400)
    doParts(300)
    if id ~= buildId then abort() return end
    doParts(math.huge)
    doTerrain(math.huge)
    if id ~= buildId then abort() return end
    local stableFor, settleStartedAt = 0, os.clock()
    while id == buildId do
        local dt = RunService.Heartbeat:Wait()
        local elapsed = os.clock() - buildStartedAt
        if dt <= 0.08 then stableFor += dt else stableFor = 0 end
        setProgress(0.90 + 0.09 * math.clamp(stableFor / 1.25, 0, 1))
        if elapsed >= 4.5 and stableFor >= 1.25 then break end
        if os.clock() - settleStartedAt >= 18 then break end
    end
    if id ~= buildId then abort() return end
    if not first then
        for _, e in ipairs(active.parts) do
            if not e.dead and not seen[e.src] then dropCopy(e) end
        end
        for _, e in ipairs(staged) do
            if e.src.Parent then
                e.copy.Color = STYLES[styleIndex].recolor(e.color)
                e.copy.Parent = active.folder
                register(e)
            else
                e.copy:Destroy()
            end
        end
        stage:Destroy()
        stageFolder = nil
        compact(active.parts)
    end
    clearStaleTerrain(newKeys)
    ready = true
    local now = os.clock()
    for _, P in ipairs(set) do
        P.ready, P.loading, P.progress, P.display, P.doneAt = true, false, 1, 1, now
    end
    status(Workspace.StreamingEnabled and "done (loaded area only: streaming)"
        or ("map synced: " .. #active.parts .. " parts, " .. #portals .. " portal(s)"))
end
local function build()
    if building or not firstL0() then return end
    building = true
    local ok, err = pcall(syncMap)
    building = false
    if not ok then
        warn(err)
        if stageFolder then stageFolder:Destroy() stageFolder = nil end
        status("copy error, check console")
    end
end
local function loadPortal(P)
    local id = buildId
    P.loading, P.ready, P.unloading, P.display, P.progress, P.doneAt = true, false, false, 0, 0, 0
    status("loading portal...")
    pcall(function() lp:RequestStreamAroundAsync(P.home, 5) end)
    local list, home = {}, P.home
    for i, e in ipairs(active.parts) do
        local d = e.src
        if not e.dead and d.Parent then
            local sz = d.Size
            local dist = (d.Position - home).Magnitude - math.max(sz.X, sz.Y, sz.Z) / 2
            if dist <= 400 then list[#list + 1] = { d, dist } end
        end
        if i % 4000 == 0 then task.wait() end
    end
    table.sort(list, function(a, b) return a[2] < b[2] end)
    if id ~= buildId or not P.part then return end
    local chunks = terrainChunks({ P })
    local newKeys, t = {}, os.clock()
    local startedAt = t
    for i, c in ipairs(chunks) do
        if not PD.seenTerrain[c[4]] then
            local ok, err = pcall(copyChunk, c, newKeys)
            if not ok then warn("pocket terrain: " .. tostring(err)) end
        end
        P.progress = 0.5 * i / math.max(#chunks, 1)
        if os.clock() - t > 0.02 then
            task.wait()
            t = os.clock()
            if id ~= buildId or not P.part then return end
        end
    end
    local near = {}
    for _, e in ipairs(list) do
        if e[2] > 400 then break end
        if not active.known[e[1]] then near[#near + 1] = e[1] end
    end
    for i, src in ipairs(near) do
        if #active.parts >= MAXP then break end
        if src.Parent and worthCopying(src) then
            local e = addCopy(src, active.folder)
            if e then register(e) end
        end
        P.progress = 0.5 + 0.3 * i / #near
        if os.clock() - t > 0.02 then
            task.wait()
            t = os.clock()
            if id ~= buildId or not P.part then return end
        end
    end
    P.progress = 0.85
    buildViews(P, list)
    if id ~= buildId or not P.part then return end
    local stableFor, settleAt = 0, os.clock()
    while id == buildId and P.part do
        local dt = RunService.Heartbeat:Wait()
        if dt <= 0.08 then stableFor += dt else stableFor = 0 end
        P.progress = 0.85 + 0.14 * math.clamp(stableFor / 0.8, 0, 1)
        if os.clock() - startedAt >= 0.5 and stableFor >= 0.4 then break end
        if os.clock() - settleAt >= 8 then break end
    end
    if id ~= buildId or not P.part then return end
    P.progress = 1
    local animStart = os.clock()
    while id == buildId and P.part and P.display < 0.999 and os.clock() - animStart < 6 do
        RunService.Heartbeat:Wait()
    end
    if id ~= buildId or not P.part then return end
    P.ready, P.loading, P.progress, P.display, P.doneAt = true, false, 1, 1, os.clock()
    status("portal ready (" .. #portals .. " total)")
end
local function loadPortalLocked(P)
    if building then return end
    building = true
    local ok, err = pcall(loadPortal, P)
    building = false
    if not ok then
        warn(err)
        status("portal error, check console")
    end
end
local function buildRegion(P)
    local id = buildId
    local D = P.level
    local w = D
    P.loading, P.ready, P.unloading, P.display, P.progress, P.doneAt = true, false, false, 0, 0, 0
    status("building level " .. (D + 1) .. " (weirdness " .. w .. ")...")
    local rng = Random.new(P.seed)
    local offA, offB = levelOff(D), levelOff(D + 1)
    local delta = offB - offA
    local doorA, doorB = P.home + offA, P.home + offB
    local lf = getLevelFolder(D + 1)
    local rf = new("Folder", lf, { Name = "Region" })
    local entries = {}
    P.region = { folder = rf, entries = entries }
    local t = os.clock()
    local startedAt = t
    local function step(frac)
        P.progress = frac
        if os.clock() - t > 0.02 then
            task.wait()
            t = os.clock()
            if id ~= buildId or not P.part then return false end
        end
        return true
    end
    local op = OverlapParams.new()
    op.FilterType = Enum.RaycastFilterType.Include
    if D == 1 then
        op.FilterDescendantsInstances = { active.folder }
    else
        op.FilterDescendantsInstances = { getLevelFolder(D) }
    end
    op.MaxParts = 4000
    local found = Workspace:GetPartBoundsInRadius(doorA, REGION_R, op)
    local cand = {}
    for _, p in ipairs(found) do
        if p.Transparency < 0.98 and worthCopying(p) then
            cand[#cand + 1] = { p, (p.Position - doorA).Magnitude }
        end
    end
    table.sort(cand, function(a, b) return a[2] < b[2] end)
    local n = math.min(#cand, REGION_MAX)
    local hueShift = ((D * 0.137) % 1) * 0.35
    local function mutate(c)
        if rng:NextNumber() < math.min(0.04 * w * w, 0.85) then return false end
        local cf = c.CFrame
        local j = 0.5 * w
        local flat = math.max(c.Size.X, c.Size.Z) > 30
        local pos = cf.Position + Vector3.new((rng:NextNumber() - 0.5) * j,
            flat and 0 or (rng:NextNumber() - 0.5) * j * (w >= 2 and 3 or 0.4), (rng:NextNumber() - 0.5) * j)
        if not flat and w >= 2 and rng:NextNumber() < 0.04 * math.min(w, 6) then
            pos += Vector3.new(0, 4 + rng:NextNumber() * 10 * w, 0)
        end
        local tl = math.rad(flat and 1.5 or math.min(2.5 * w * w, 70))
        c.CFrame = CFrame.new(pos) * cf.Rotation * CFrame.Angles((rng:NextNumber() - 0.5) * tl,
            (rng:NextNumber() - 0.5) * tl, (rng:NextNumber() - 0.5) * tl)
        if not flat and w >= 2 and rng:NextNumber() < 0.15 * math.min(w, 5) then
            local sz = c.Size
            c.Size = Vector3.new(sz.X, sz.Y * (1 + rng:NextNumber() * w * 0.5), sz.Z)
        end
        local col = c.Color:Lerp(Color3.fromRGB(214, 196, 104), math.min(0.1 * w, 0.8))
        if w >= 3 then
            local h, s, v = col:ToHSV()
            col = Color3.fromHSV((h + hueShift) % 1, s, v)
        end
        c.Color = col
        if w >= 3 and rng:NextNumber() < 0.5 then c.Material = Enum.Material.Fabric end
        return true
    end
    for i = 1, n do
        local e = cand[i]
        local src = e[1]
        if src.Parent then
            local ok, c = pcall(cloneOne, src)
            if ok then
                c.CFrame = src.CFrame + delta
                if mutate(c) then
                    c.CastShadow = false
                    c.Parent = rf
                    entries[#entries + 1] = { copy = c, src = src, dist = e[2] }
                else
                    c:Destroy()
                end
            end
        end
        if i % 20 == 0 and not step(0.55 * i / n) then return end
    end
    local groundB = P.groundY + offB.Y
    local bk = math.clamp((w - 1) / 3, 0, 1)
    local wallC = Color3.fromRGB(216, 198, 108):Lerp(Color3.fromHSV(((D * 0.137) % 1), 0.5, 0.9), math.clamp((w - 3) / 5, 0, 0.85))
    local floorC = wallC:Lerp(Color3.new(0, 0, 0), 0.45)
    local ceilC = wallC:Lerp(Color3.new(1, 1, 1), 0.6)
    local function mk(size, cf, color, mat, dist)
        local p = Instance.new("Part")
        p.Anchored, p.CastShadow = true, false
        p.Size, p.CFrame, p.Color = size, cf, color
        p.Material = mat or Enum.Material.SmoothPlastic
        p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
        p.Parent = rf
        entries[#entries + 1] = { copy = p, dist = dist }
        return p
    end
    do
        local col = Color3.fromRGB(100, 130, 90)
        if P.groundMat then pcall(function() col = Workspace.Terrain:GetMaterialColor(P.groundMat) end) end
        col = col:Lerp(Color3.fromRGB(214, 196, 104), 0.3)
        local fc = (w >= 2) and col:Lerp(floorC, bk) or col
        local S = 2 * (REGION_R + 80)
        mk(Vector3.new(S, 2, S), CFrame.new(doorB.X, groundB - 1, doorB.Z), fc,
            (w >= 2) and Enum.Material.Fabric or Enum.Material.Grass, 0)
    end
    if bk > 0 then
        local CELL = 22 + (D * 5) % 13
        local H = 11 + ((D * 3) % 5) * 1.5
        local N = math.floor(REGION_R / CELL)
        local pWall = 0.15 + 0.4 * bk
        local tilt = math.rad(math.clamp((w - 3) * 4, 0, 28))
        local ceilY = groundB + H
        for gi = -N, N do
            for gj = -N, N do
                local ox, oz = gi * CELL, gj * CELL
                local dc = math.sqrt(ox * ox + oz * oz)
                local cx, cz = doorB.X + ox, doorB.Z + oz
                if dc > 20 and dc <= REGION_R then
                    if rng:NextNumber() < pWall then
                        mk(Vector3.new(0.8, H, CELL + 0.8),
                            CFrame.new(cx + CELL / 2, groundB + H / 2, cz) * CFrame.Angles(0, 0, (rng:NextNumber() - 0.5) * tilt),
                            wallC, Enum.Material.Fabric, dc)
                    end
                    if rng:NextNumber() < pWall then
                        mk(Vector3.new(CELL + 0.8, H, 0.8),
                            CFrame.new(cx, groundB + H / 2, cz + CELL / 2) * CFrame.Angles((rng:NextNumber() - 0.5) * tilt, 0, 0),
                            wallC, Enum.Material.Fabric, dc)
                    end
                    if w >= 2 and rng:NextNumber() < 0.04 * math.min(w, 5) then
                        mk(Vector3.new(3, H, 3), CFrame.new(cx + CELL * 0.3, groundB + H / 2, cz + CELL * 0.3),
                            wallC:Lerp(Color3.new(0, 0, 0), 0.2), Enum.Material.Concrete, dc)
                    end
                end
                if dc <= REGION_R and rng:NextNumber() < 0.45 then
                    local lamp = mk(Vector3.new(6, 0.3, 1.8), CFrame.new(cx, ceilY - 0.3, cz),
                        Color3.fromRGB(255, 246, 190), Enum.Material.Neon, dc)
                    lamp.CanCollide = false
                end
            end
            if gi % 2 == 0 and not step(0.55 + 0.3 * (gi + N) / (2 * N + 1)) then return end
        end
        if bk >= 0.6 then
            local S = 2 * (REGION_R + 80)
            mk(Vector3.new(S, 1, S), CFrame.new(doorB.X, ceilY + 0.5, doorB.Z), ceilC, Enum.Material.SmoothPlastic, 0)
        end
    end
    if w >= 5 then
        for i = 1, (w - 4) * 6 do
            local sz = 10 + rng:NextNumber() * 50
            local ox = (rng:NextNumber() - 0.5) * 2 * REGION_R
            local oz = (rng:NextNumber() - 0.5) * 2 * REGION_R
            local pc = mk(Vector3.new(sz, sz * (0.3 + rng:NextNumber()), sz),
                CFrame.new(doorB.X + ox, groundB + 15 + rng:NextNumber() * 60, doorB.Z + oz)
                    * CFrame.Angles(rng:NextNumber() * 6, rng:NextNumber() * 6, rng:NextNumber() * 6),
                Color3.fromHSV(rng:NextNumber(), 0.6, 1), (rng:NextNumber() < 0.5) and Enum.Material.Neon or Enum.Material.Glass,
                math.sqrt(ox * ox + oz * oz))
            if pc.Material == Enum.Material.Glass then pc.Transparency = 0.35 end
        end
    end
    if not step(0.86) then return end
    table.sort(entries, function(a, b) return a.dist < b.dist end)
    buildRegionViews(P)
    if id ~= buildId or not P.part then return end
    local stableFor, settleAt = 0, os.clock()
    while id == buildId and P.part do
        local dt = RunService.Heartbeat:Wait()
        if dt <= 0.08 then stableFor += dt else stableFor = 0 end
        P.progress = 0.86 + 0.13 * math.clamp(stableFor / 0.8, 0, 1)
        if os.clock() - startedAt >= 0.5 and stableFor >= 0.4 then break end
        if os.clock() - settleAt >= 8 then break end
    end
    if id ~= buildId or not P.part then return end
    P.ready, P.loading, P.progress, P.display, P.doneAt = true, false, 1, 1, os.clock()
    status("level " .. (D + 1) .. " ready - weirdness " .. w)
end
local function buildRegionLocked(P)
    if building then return end
    building = true
    local ok, err = pcall(buildRegion, P)
    building = false
    if not ok then
        warn(err)
        status("level error, check console")
    end
end
function PD.outsideLevel(pos)
    return pos.Y < levelOff(depth).Y - 1500
end
function PD.settle(hrp)
    task.spawn(function()
        local rp = RaycastParams.new()
        rp.FilterType = Enum.RaycastFilterType.Exclude
        rp.FilterDescendantsInstances = { lp.Character, portalFolder }
        hrp.Anchored = true
        hrp.AssemblyLinearVelocity = Vector3.zero
        local t0 = os.clock()
        while alive and hrp.Parent and os.clock() - t0 < 4 do
            if os.clock() - t0 > 0.3 and Workspace:Raycast(hrp.Position, Vector3.new(0, -60, 0), rp) then break end
            task.wait(0.05)
        end
        if hrp.Parent then
            hrp.Anchored = false
            hrp.AssemblyLinearVelocity = Vector3.zero
        end
    end)
end
function PD.exitSources(P, lower)
    local out = {}
    if lower == 0 then
        for _, e in ipairs(scan({ P.home })) do
            local src = e[1]
            if e[2] <= range and src.Transparency < 0.98 and worthCopying(src) then
                out[#out + 1] = e
                if #out >= VIEWP then break end
            end
        end
        return out
    end
    local root = (lower == 1) and active.folder or getLevelFolder(lower)
    local anchor = P.home + levelOff(lower)
    local n = 0
    for _, p in ipairs(root:GetDescendants()) do
        n += 1
        if n % 3000 == 0 then task.wait() end
        if p:IsA("BasePart") and p.Transparency < 0.98 and worthCopying(p) then
            local sz = p.Size
            local dist = (p.Position - anchor).Magnitude - math.max(sz.X, sz.Y, sz.Z) / 2
            if dist <= range then out[#out + 1] = { p, dist } end
        end
    end
    table.sort(out, function(a, b) return a[2] < b[2] end)
    return out
end
function PD.buildExit(P)
    local id = buildId
    local lower = P.level - 1
    P.loading, P.ready, P.unloading, P.display, P.progress, P.doneAt = true, false, false, 0, 0, 0
    status("opening exit portal...")
    if lower == 0 then pcall(function() lp:RequestStreamAroundAsync(P.home, 5) end) end
    local startedAt = os.clock()
    local list = PD.exitSources(P, lower)
    if id ~= buildId or not P.part then return end
    P.progress = 0.3
    local fresh, t = {}, os.clock()
    for i, e in ipairs(list) do
        if #fresh >= VIEWP then break end
        local src = e[1]
        if src.Parent then
            local ok, c = pcall(cloneOne, src)
            if ok then
                c.LocalTransparencyModifier = 0
                c.CFrame = src.CFrame - levelOff(lower)
                fresh[#fresh + 1] = { pocket = c }
            end
        end
        P.progress = 0.3 + 0.5 * i / math.max(#list, 1)
        if os.clock() - t > 0.02 then
            task.wait()
            t = os.clock()
            if id ~= buildId or not P.part then return end
        end
    end
    local upper, nUp, offL = PD.exitSources(P, P.level), 0, levelOff(P.level)
    if id ~= buildId or not P.part then return end
    for i, e in ipairs(upper) do
        if nUp >= VIEWP then break end
        local src = e[1]
        if src.Parent then
            local ok, c = pcall(cloneOne, src)
            if ok then
                c.LocalTransparencyModifier = 0
                c.CFrame = src.CFrame - offL
                fresh[#fresh + 1] = { real = c }
                nUp += 1
            end
        end
        P.progress = math.max(P.progress, 0.8)
        if i % 150 == 0 then
            task.wait()
            if id ~= buildId or not P.part then return end
        end
    end
    if P.groundMat then
        local col = Color3.fromRGB(100, 130, 90)
        pcall(function() col = Workspace.Terrain:GetMaterialColor(P.groundMat) end)
        local function plane(c)
            return new("Part", nil, { Anchored = true, Size = Vector3.new(range * 3, 2, range * 3),
                CFrame = CFrame.new(P.home.X, P.groundY - 1, P.home.Z), Color = c,
                Material = Enum.Material.Grass, CustomPhysicalProperties = GROUND_PHYS })
        end
        fresh[#fresh + 1] = { pocket = plane(col) }
        fresh[#fresh + 1] = { real = plane(P.level == 1 and STYLES[styleIndex].recolor(col) or col) }
    end
    clearViews(P)
    P.views = fresh
    refreshView(P)
    while id == buildId and P.part and os.clock() - startedAt < 1.5 do
        RunService.Heartbeat:Wait()
        P.progress = math.max(P.progress, 0.8 + 0.19 * math.clamp((os.clock() - startedAt) / 1.5, 0, 1))
    end
    if id ~= buildId or not P.part then return end
    P.ready, P.loading, P.progress, P.display, P.doneAt = true, false, 1, 1, os.clock()
    status(lower == 0 and "exit portal ready - real world" or ("exit portal ready - level " .. lower))
end
function PD.buildExitLocked(P)
    if building then return end
    building = true
    local ok, err = pcall(PD.buildExit, P)
    building = false
    if not ok then
        warn(err)
        status("exit portal error, check console")
    end
end
local TweenService = game:GetService("TweenService")
local GROW_R, DROP_R, GROW_CELLS = 170, 420, 4
local function growthParams(P)
    local D = P.level
    local w = D
    local bk = math.clamp((w - 1) / 3, 0, 1)
    local CELL = 22 + (D * 5) % 13
    local H = 11 + ((D * 3) % 5) * 1.5
    local wallC = Color3.fromRGB(216, 198, 108):Lerp(Color3.fromHSV(((D * 0.137) % 1), 0.5, 0.9), math.clamp((w - 3) / 5, 0, 0.85))
    local floorC = wallC:Lerp(Color3.new(0, 0, 0), 0.45)
    local col = Color3.fromRGB(100, 130, 90)
    if P.groundMat then pcall(function() col = Workspace.Terrain:GetMaterialColor(P.groundMat) end) end
    col = col:Lerp(Color3.fromRGB(214, 196, 104), 0.3)
    local doorB = P.home + levelOff(D + 1)
    return {
        w = w, bk = bk, CELL = CELL, H = H, wallC = wallC,
        ceilC = wallC:Lerp(Color3.new(1, 1, 1), 0.6),
        fc = col:Lerp(floorC, bk),
        tilt = math.rad(math.clamp((w - 3) * 4, 0, 28)),
        doorB = doorB, groundB = P.groundY + levelOff(D + 1).Y,
    }
end
local function growChunk(P, g, ci, cj)
    local CS = g.CELL * GROW_CELLS
    local fold = new("Folder", g.folder, { Name = "Chunk" })
    local doorB, groundB, H, CELL = g.doorB, g.groundB, g.H, g.CELL
    local ceilY = groundB + H
    local function mk(size, cf, color, mat)
        local p = Instance.new("Part")
        p.Anchored, p.CastShadow = true, false
        p.Size, p.CFrame, p.Color = size, cf, color
        p.Material = mat or Enum.Material.SmoothPlastic
        p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
        p.Parent = fold
        return p
    end
    local function rise(p)
        local goal = p.CFrame
        p.CFrame = goal - Vector3.new(0, p.Size.Y + 1, 0)
        TweenService:Create(p, TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = goal }):Play()
    end
    local half = REGION_R + 80
    local x0, z0 = ci * CS, cj * CS
    local outside = x0 < -half or x0 + CS > half or z0 < -half or z0 + CS > half
    local mx, mz = doorB.X + x0 + CS / 2, doorB.Z + z0 + CS / 2
    if outside then
        mk(Vector3.new(CS + 0.02, 2, CS + 0.02), CFrame.new(mx, groundB - 1.05, mz), g.fc, Enum.Material.Fabric)
        if g.bk >= 0.6 then
            mk(Vector3.new(CS + 0.02, 1, CS + 0.02), CFrame.new(mx, ceilY + 0.55, mz), g.ceilC, Enum.Material.SmoothPlastic)
        end
    end
    for a = 0, GROW_CELLS - 1 do
        for b = 0, GROW_CELLS - 1 do
            local gi, gj = ci * GROW_CELLS + a, cj * GROW_CELLS + b
            local ox, oz = gi * CELL, gj * CELL
            local dc = math.sqrt(ox * ox + oz * oz)
            if dc > REGION_R then
                local rng = Random.new((P.seed * 131 + gi * 73856093 + gj * 19349663) % 2147483647)
                local cx, cz = doorB.X + ox, doorB.Z + oz
                local pWall = math.min(0.15 + 0.4 * g.bk + math.clamp((dc - REGION_R) / 2500, 0, 0.3), 0.7)
                if rng:NextNumber() < pWall then
                    rise(mk(Vector3.new(0.8, H, CELL + 0.8),
                        CFrame.new(cx + CELL / 2, groundB + H / 2, cz) * CFrame.Angles(0, 0, (rng:NextNumber() - 0.5) * g.tilt),
                        g.wallC, Enum.Material.Fabric))
                end
                if rng:NextNumber() < pWall then
                    rise(mk(Vector3.new(CELL + 0.8, H, 0.8),
                        CFrame.new(cx, groundB + H / 2, cz + CELL / 2) * CFrame.Angles((rng:NextNumber() - 0.5) * g.tilt, 0, 0),
                        g.wallC, Enum.Material.Fabric))
                end
                if g.w >= 2 and rng:NextNumber() < 0.04 * math.min(g.w, 5) then
                    rise(mk(Vector3.new(3, H, 3), CFrame.new(cx + CELL * 0.3, groundB + H / 2, cz + CELL * 0.3),
                        g.wallC:Lerp(Color3.new(0, 0, 0), 0.2), Enum.Material.Concrete))
                end
                if rng:NextNumber() < 0.45 then
                    local lamp = mk(Vector3.new(6, 0.3, 1.8), CFrame.new(cx, ceilY - 0.3, cz),
                        Color3.fromRGB(255, 246, 190), Enum.Material.Neon)
                    lamp.CanCollide = false
                end
            end
        end
    end
    return { x = mx, z = mz, folder = fold }
end
task.spawn(function()
    while alive do
        task.wait(0.1)
        if PD.backrooms and depth >= BACKROOMS_FROM_LEVEL and not busy and not building then
            local hrp = myRoot()
            local P, bestD
            if hrp then
                for _, c in ipairs(portals) do
                    if c.region and c.ready and c.part and c.level + 1 == depth then
                        local d = ((hrp.Position - (c.home + levelOff(depth))) * Vector3.new(1, 0, 1)).Magnitude
                        if not bestD or d < bestD then P, bestD = c, d end
                    end
                end
            end
            if P then
                local R = P.region
                if not R.growth then
                    local g = growthParams(P)
                    g.folder = new("Folder", R.folder, { Name = "Growth" })
                    g.chunks = {}
                    R.growth = g
                end
                local g = R.growth
                local CS = g.CELL * GROW_CELLS
                local rx, rz = hrp.Position.X - g.doorB.X, hrp.Position.Z - g.doorB.Z
                local made = 0
                for ci = math.floor((rx - GROW_R) / CS), math.floor((rx + GROW_R) / CS) do
                    for cj = math.floor((rz - GROW_R) / CS), math.floor((rz + GROW_R) / CS) do
                        local key = ci .. "," .. cj
                        if not g.chunks[key] and made < 2 then
                            local mx, mz = (ci + 0.5) * CS, (cj + 0.5) * CS
                            if math.sqrt((mx - rx) ^ 2 + (mz - rz) ^ 2) < GROW_R + CS * 0.7 then
                                g.chunks[key] = growChunk(P, g, ci, cj)
                                made += 1
                            end
                        end
                    end
                end
                for key, ch in pairs(g.chunks) do
                    if math.sqrt((ch.x - g.doorB.X - rx) ^ 2 + (ch.z - g.doorB.Z - rz) ^ 2) > DROP_R then
                        ch.folder:Destroy()
                        g.chunks[key] = nil
                    end
                end
            end
        end
    end
end)
local MONSTER_FROM_LEVEL = 3
local FOOTSTEP_IDS = { "rbxassetid://127992015008072" }
local SCREAM_SOUND_ID, SCREAM_VOLUME = "rbxassetid://140028279221307", 0.8
local FOOTSTEP_VOLUME = 0.6
local PASSIVE_CHANCE = 0.35
local M_WALK, M_CATCHUP, M_RUN, M_KEEP, M_VANISH = 12, 24, 50, 85, 9
local mon = { model = nil, state = "gone", respawnAt = 0, storyIdx = 1, nextSay = 0, nextRush = 0, rushUntil = 0, phase = 0, lastStep = 0, swing = 0, depth = 0 }
local function monsterOff(delay)
    if mon.model then mon.model:Destroy() end
    mon.model, mon.parts, mon.snd, mon.custom, mon.state = nil, nil, nil, nil, "gone"
    mon.respawnAt = os.clock() + (delay or 20)
end
local MONSTER_ASSET = "rbxassetid://15001916987"
local MONSTER_HEIGHT, MONSTER_YAW = 9, 0
local monsterTemplate, monsterBottom = nil, 0
local function prepTemplate(o)
    local m = o
    if not o:IsA("Model") then
        m = Instance.new("Model")
        o.Parent = m
    end
    for _, d in ipairs(m:GetDescendants()) do
        if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("Humanoid") then
            d:Destroy()
        elseif d:IsA("BasePart") then
            d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch, d.CastShadow = true, false, false, false, false
        end
    end
    m:PivotTo(CFrame.new(0, 500, 0))
    local _, size = m:GetBoundingBox()
    if size.Y > 0.1 then pcall(function() m:ScaleTo(MONSTER_HEIGHT / size.Y) end) end
    local bcf, bsize = m:GetBoundingBox()
    monsterBottom = m:GetPivot().Position.Y - (bcf.Position.Y - bsize.Y / 2)
    monsterTemplate = m
end
task.spawn(function()
    local ok, res = pcall(function() return game:GetObjects(MONSTER_ASSET) end)
    if ok and type(res) == "table" and res[1] then pcall(prepTemplate, res[1]) end
end)
local function monsterSounds(parent)
    local snd = Instance.new("Sound")
    snd.Name, snd.Volume = "Step", FOOTSTEP_VOLUME
    snd.RollOffMode = Enum.RollOffMode.Linear
    snd.RollOffMinDistance, snd.RollOffMaxDistance = 8, 90
    snd.Parent = parent
    local screamSnd = Instance.new("Sound")
    screamSnd.Name, screamSnd.SoundId, screamSnd.Volume = "Scream", SCREAM_SOUND_ID, SCREAM_VOLUME
    screamSnd.RollOffMode = Enum.RollOffMode.Linear
    screamSnd.RollOffMinDistance, screamSnd.RollOffMaxDistance = 10, 110
    screamSnd.Parent = parent
    return snd, screamSnd
end
local function monsterBuild()
    if monsterTemplate then
        local m = monsterTemplate:Clone()
        m.Name = "PocketStalker"
        local root = m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart", true)
        local snd, screamSnd = monsterSounds(root)
        if not m.PrimaryPart then m.WorldPivot = m:GetPivot() end
        local tag = Instance.new("Part")
        tag.Name, tag.Size, tag.Transparency = "SayAnchor", Vector3.new(0.2, 0.2, 0.2), 1
        tag.Anchored, tag.CanCollide, tag.CanQuery, tag.CanTouch, tag.CastShadow = true, false, false, false, false
        tag.CFrame = m:GetPivot() * CFrame.new(0, MONSTER_HEIGHT - monsterBottom + 1.5, 0)
        tag.Parent = m
        m.Parent = levelRoot
        mon.model, mon.parts, mon.snd, mon.screamSnd, mon.custom, mon.tag = m, nil, snd, screamSnd, true, tag
        return
    end
    local sc = 1.25
    local model = Instance.new("Model")
    model.Name = "PocketStalker"
    local parts = {}
    local function part(name, size)
        local p = Instance.new("Part")
        p.Name, p.Size, p.Color = name, size * sc, Color3.new(0, 0, 0)
        p.Material = Enum.Material.SmoothPlastic
        p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
        p.Parent = model
        parts[name] = p
    end
    part("Torso", Vector3.new(2, 2, 1))
    part("Head", Vector3.new(1.2, 1.2, 1.2))
    part("LArm", Vector3.new(1, 2, 1))
    part("RArm", Vector3.new(1, 2, 1))
    part("LLeg", Vector3.new(1, 2, 1))
    part("RLeg", Vector3.new(1, 2, 1))
    local snd, screamSnd = monsterSounds(parts.Torso)
    model.Parent = levelRoot
    mon.model, mon.parts, mon.snd, mon.screamSnd, mon.sc, mon.tag = model, parts, snd, screamSnd, sc, parts.Head
end
local function monsterPose(feet, target, swing, lean)
    if mon.custom then
        local cf = CFrame.lookAt(feet, Vector3.new(target.X, feet.Y, target.Z)) * CFrame.Angles(0, math.rad(MONSTER_YAW), 0)
        mon.model:PivotTo(cf * CFrame.new(0, monsterBottom + math.abs(swing) * 0.35, 0) * CFrame.Angles(-lean, 0, 0))
        return
    end
    local sc, P = mon.sc, mon.parts
    local cf = CFrame.lookAt(feet, Vector3.new(target.X, feet.Y, target.Z)) * CFrame.new(0, 3 * sc, 0) * CFrame.Angles(-lean, 0, 0)
    P.Torso.CFrame = cf
    P.Head.CFrame = cf * CFrame.new(0, 1.6 * sc, 0)
    P.LArm.CFrame = cf * CFrame.new(-1.5 * sc, 1 * sc, 0) * CFrame.Angles(swing, 0, 0) * CFrame.new(0, -1 * sc, 0)
    P.RArm.CFrame = cf * CFrame.new(1.5 * sc, 1 * sc, 0) * CFrame.Angles(-swing, 0, 0) * CFrame.new(0, -1 * sc, 0)
    P.LLeg.CFrame = cf * CFrame.new(-0.5 * sc, -1 * sc, 0) * CFrame.Angles(-swing, 0, 0) * CFrame.new(0, -1 * sc, 0)
    P.RLeg.CFrame = cf * CFrame.new(0.5 * sc, -1 * sc, 0) * CFrame.Angles(swing, 0, 0) * CFrame.new(0, -1 * sc, 0)
end
local monRng = Random.new()
local StarterGui = game:GetService("StarterGui")
local TextChatService = game:GetService("TextChatService")
local LOST_STORY = {
    "...you should not be here.",
    "i used this script before.",
    "just like you. i placed a portal and walked in.",
    "it felt like nothing. a loading bar. a green door.",
    "i went deeper. every level was a little more wrong.",
    "by the third level the walls turned yellow. the hum followed me.",
    "i turned around. the door behind me was gone.",
    "i walked for days. or minutes. there is no clock here.",
    "i am trapped here. i do not really control myself anymore.",
    "something else walks my body. i just watch.",
    "i forgot my name, {name}. now they call me the lost.",
    "you can still leave. walk back up. find the green door.",
    "or keep walking. the walls grow when you walk. i will be here.",
}
local LOST_TAUNTS = {
    "do you hear that?", "do not look away.", "i am right behind you.", "keep walking.",
    "it never ends.", "there is no one else here.", "i remember you, {name}.",
    "the hum gets louder the deeper you go.", "i was like you once.", "every door leads deeper.",
    "you used the script too, did you not?", "stop. listen.", "they all come back to this level.",
    "i am trapped.", "i do not control my legs anymore.", "i do not want to follow you. i cannot stop.",
    "help me.", "it is moving me again.", "i am still in here.", "i tried to stay away from you.",
}
local LOST_RUSH = { "RUN.", "found you.", "behind you.", "{name}.", "TOO SLOW.", "I CANNOT STOP IT.", "GET AWAY FROM ME." }
local LOST_VANISH = { "not yet.", "...next time.", "i was only looking.", "you are not ready.", "...sorry. it let go for a second.", "i could not stop. i am sorry." }
local function lostText(t)
    return (t:gsub("{name}", lp.DisplayName))
end
local function lostPick(list)
    return lostText(list[monRng:NextInteger(1, #list)])
end
local function chatSay(text)
    local done = false
    if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
        done = pcall(function()
            local safe = text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
            TextChatService.TextChannels.RBXGeneral:DisplaySystemMessage(
                '<font color="#c0201c"><b>[The Lost]</b></font> ' .. safe)
        end)
    end
    if not done then
        pcall(function()
            StarterGui:SetCore("ChatMakeSystemMessage", {
                Text = "[The Lost] " .. text, Color = Color3.fromRGB(192, 32, 28),
                Font = Enum.Font.Code, FontSize = Enum.FontSize.Size24,
            })
        end)
    end
end
local function monSay(text)
    chatSay(text)
    local tag = mon.tag
    if not tag or not tag.Parent then return end
    local old = tag:FindFirstChild("LostBubble")
    if old then old:Destroy() end
    local gui = Instance.new("BillboardGui")
    gui.Name, gui.Adornee, gui.Size = "LostBubble", tag, UDim2.fromOffset(340, 70)
    gui.AlwaysOnTop, gui.MaxDistance, gui.LightInfluence = true, 260, 0
    if not mon.custom then gui.StudsOffset = Vector3.new(0, 2, 0) end
    gui.Parent = tag
    local label = Instance.new("TextLabel")
    label.Size, label.BackgroundTransparency = UDim2.fromScale(1, 1), 1
    label.Font, label.TextSize, label.TextWrapped = Enum.Font.Code, 22, true
    label.TextColor3, label.TextStrokeTransparency = Color3.fromRGB(235, 70, 60), 0
    label.Text = ""
    label.Parent = gui
    task.spawn(function()
        for i = 1, #text do
            if not label.Parent then return end
            label.Text = text:sub(1, i)
            task.wait(0.04)
        end
        task.wait(3.5)
        for i = 1, 10 do
            if not label.Parent then return end
            label.TextTransparency = i / 10
            label.TextStrokeTransparency = i / 10
            task.wait(0.05)
        end
        if gui.Parent then gui:Destroy() end
    end)
end
keep(RunService.Heartbeat:Connect(function(dt)
    local hrp, char = myRoot()
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local active = alive and PD.monster and PD.backrooms and depth >= MONSTER_FROM_LEVEL and not busy and hrp and hum
    local now = os.clock()
    if not active then
        if mon.model then monsterOff(8) end
        return
    end
    if mon.model and mon.depth ~= depth then monsterOff(8) return end
    local ppos = hrp.Position
    local feetY = ppos.Y - (hum.HipHeight + hrp.Size.Y / 2)
    if mon.state == "gone" then
        if now < mon.respawnAt then return end
        local look = hrp.CFrame.LookVector * Vector3.new(1, 0, 1)
        if look.Magnitude < 0.01 then look = Vector3.new(0, 0, -1) end
        local back = CFrame.Angles(0, math.rad(monRng:NextNumber(-70, 70)), 0) * (-look.Unit)
        local xz = Vector3.new(ppos.X, 0, ppos.Z) + back * monRng:NextNumber(100, 130)
        mon.pos = Vector3.new(xz.X, feetY, xz.Z)
        mon.depth = depth
        mon.nextRush = now + monRng:NextNumber(18, 40)
        mon.passive = monRng:NextNumber() < PASSIVE_CHANCE
        mon.leaveAt = math.huge
        if mon.passive then
            mon.nextRush = math.huge
            mon.leaveAt = now + monRng:NextNumber(60, 120)
        end
        mon.swing, mon.phase = 0, 0
        monsterBuild()
        mon.nextSay = mon.passive and math.huge or now + 5
        mon.state = "stalk"
    end
    local rp = RaycastParams.new()
    rp.FilterType = Enum.RaycastFilterType.Exclude
    rp.FilterDescendantsInstances = { char, mon.model }
    local hit = Workspace:Raycast(Vector3.new(mon.pos.X, ppos.Y + 6, mon.pos.Z), Vector3.new(0, -40, 0), rp)
    local fy = hit and hit.Position.Y or feetY
    mon.pos = Vector3.new(mon.pos.X, fy, mon.pos.Z)
    local to = Vector3.new(ppos.X - mon.pos.X, 0, ppos.Z - mon.pos.Z)
    local dist = to.Magnitude
    if mon.state == "stalk" and now > mon.leaveAt then
        monsterOff(monRng:NextNumber(25, 50))
        return
    end
    if mon.state == "stalk" then
        if dist > 200 then
            local dir = (-to).Unit
            mon.pos = Vector3.new(ppos.X + dir.X * 130, fy, ppos.Z + dir.Z * 130)
        elseif now > mon.nextRush and dist > 50 and dist < 170 then
            mon.state, mon.rushUntil = "rush", now + 9
            mon.runSpeed = M_RUN
            mon.screamSnd:Play()
            monSay(lostPick(LOST_RUSH))
        end
    end
    local speed = 0
    if mon.state == "rush" then
        speed = mon.runSpeed
        if dist <= M_VANISH or now > mon.rushUntil then
            chatSay(lostPick(LOST_VANISH))
            monsterOff(monRng:NextNumber(25, 50))
            return
        end
    elseif dist > M_KEEP then
        speed = dist > 120 and M_CATCHUP or M_WALK
    end
    if speed > 0 and dist > 0.1 then
        local step = math.min(speed * dt, dist)
        local nx = mon.pos.X + to.X / dist * step
        local nz = mon.pos.Z + to.Z / dist * step
        mon.pos = Vector3.new(nx, fy, nz)
        mon.phase += dt * speed * 0.55
    end
    local stepIdx = math.floor(mon.phase / math.pi)
    if speed > 0 and stepIdx ~= mon.lastStep then
        mon.lastStep = stepIdx
        if #FOOTSTEP_IDS > 0 and mon.snd then
            mon.snd.SoundId = FOOTSTEP_IDS[monRng:NextInteger(1, #FOOTSTEP_IDS)]
            mon.snd.PlaybackSpeed = monRng:NextNumber(0.9, 1.1)
            mon.snd:Play()
        end
    end
    local amp = (mon.state == "rush") and 1.0 or 0.55
    local goal = (speed > 0) and math.sin(mon.phase) * amp or 0
    mon.swing += (goal - mon.swing) * math.min(dt * 12, 1)
    if mon.state == "stalk" and now >= mon.nextSay then
        mon.nextSay = now + monRng:NextNumber(16, 28)
        local line
        if mon.storyIdx <= #LOST_STORY then
            line = lostText(LOST_STORY[mon.storyIdx])
            mon.storyIdx += 1
        else
            line = lostPick(LOST_TAUNTS)
        end
        monSay(line)
    end
    monsterPose(mon.pos, ppos, mon.swing, mon.state == "rush" and 0.3 or 0)
end))
local function applyIncremental(adds, removals)
    local st, changed, added, removed = STYLES[styleIndex], {}, 0, 0
    local l0 = level0List()
    for src in pairs(removals) do
        local e = active.known[src]
        if e then dropCopy(e) removed += 1 end
        for _, P in ipairs(l0) do
            local v = P.viewOf[src]
            if v then dropView(P, v) changed[P] = true end
        end
    end
    for i, src in ipairs(adds) do
        if i % 150 == 0 then task.wait() end
        if src.Parent and not active.known[src] then
            if #active.parts < MAXP and worthCopying(src) then
                local e = addCopy(src, active.folder)
                if e then
                    register(e)
                    added += 1
                end
            end
            local sz = src.Size
            local r = math.max(sz.X, sz.Y, sz.Z) / 2
            for _, P in ipairs(l0) do
                local dist = (src.Position - P.home).Magnitude - r
                if dist <= range and #P.views < VIEWP and src.Transparency < 0.98 and not P.viewOf[src] then
                    local v = makeView(src, st)
                    if v then
                        P.views[#P.views + 1] = v
                        P.viewOf[src] = v
                        changed[P] = true
                    end
                end
            end
        end
    end
    compact(active.parts)
    for _, P in ipairs(l0) do compact(P.views) end
    for P in pairs(changed) do refreshView(P) end
    status(string.format("map updated: +%d -%d", added, removed))
end
local function checkMap()
    if not firstL0() then return end
    local pa, pr = pendingAdd, pendingRemove
    pendingAdd, pendingRemove = {}, {}
    scanCache = nil
    local adds, n = {}, 0
    for src in pairs(pa) do
        n += 1
        if n % 2000 == 0 then task.wait() end
        if src.Parent and not active.known[src] and eligible(src) then adds[#adds + 1] = src end
    end
    if not firstL0() then return end
    local removes = 0
    for _ in pairs(pr) do removes += 1 end
    if #adds == 0 and removes == 0 then return end
    local big = #adds >= REBUILD_ADDS or removes >= REBUILD_REMOVES
        or removes / math.max(#active.parts, 1) > REBUILD_FRACTION
    if big and AUTO_REBUILD then
        build()
    else
        applyIncremental(adds, pr)
    end
end
local function kick()
    lastChange = os.clock()
    scanCache = nil
    if watching then return end
    watching = true
    firstChange = lastChange
    task.spawn(function()
        while alive do
            while alive and (building or checking
                or (os.clock() - lastChange < SETTLE and os.clock() - firstChange < MAXWAIT)) do
                task.wait(0.25)
            end
            if not alive then break end
            checking = true
            local ok, err = pcall(checkMap)
            checking = false
            if not ok then warn("pocket map check: " .. tostring(err)) end
            if not next(pendingAdd) and not next(pendingRemove) then break end
            firstChange = os.clock()
        end
        watching = false
    end)
end
local function onAdded(d)
    if not firstL0() or not d:IsA("BasePart") then return end
    if ours(d) then return end
    pendingAdd[d] = true
    kick()
end
local function onRemoving(d)
    if not firstL0() or not d:IsA("BasePart") then return end
    pendingAdd[d] = nil
    if Workspace.StreamingEnabled then return end
    if active.known[d] or inAnyView(d) then
        pendingRemove[d] = true
        kick()
    end
end
keep(Workspace.DescendantAdded:Connect(onAdded))
keep(Workspace.DescendantRemoving:Connect(onRemoving))
local function syncLive()
    local t = os.clock()
    local function slice()
        if os.clock() - t > 0.004 then
            task.wait()
            t = os.clock()
        end
        return alive and ready
    end
    local streaming = Workspace.StreamingEnabled
    for _, P in ipairs(level0List()) do
        local views = P.views
        if P.part and P.ready and not P.hidden then
            local st, changed, dead = STYLES[styleIndex], false, false
            for i = 1, #views do
                local v = views[i]
                local src = v and v.src
                if src and not v.dead and v.real and v.pocket then
                    if not src.Parent then
                        if not streaming then
                            dropView(P, v)
                            changed, dead = true, true
                        end
                    else
                        local cf = src.CFrame
                        if cf ~= v.cf then
                            v.cf = cf
                            v.real.CFrame, v.pocket.CFrame = cf, cf
                            changed = true
                        end
                        local sz = src.Size
                        if v.real.Size ~= sz then
                            v.real.Size, v.pocket.Size = sz, sz
                            changed = true
                        end
                        local tr = src.Transparency
                        if v.real.Transparency ~= tr then
                            v.real.Transparency, v.pocket.Transparency = tr, tr
                        end
                        local col = src.Color
                        if v.real.Color ~= col then
                            v.real.Color = col
                            v.pocket.Color = st.recolor(col)
                        end
                    end
                end
                if i % 200 == 0 then
                    if not slice() then return end
                    if P.views ~= views then break end
                end
            end
            if P.views == views then
                if dead then compact(views) end
                if changed then refreshView(P) end
            end
        end
    end
    local parts, dead = active.parts, false
    local st = STYLES[styleIndex]
    for i = 1, #parts do
        local e = parts[i]
        if e and not e.dead then
            local src = e.src
            if not src.Parent then
                if not streaming then
                    dropCopy(e)
                    dead = true
                end
            else
                local c = e.copy
                local cf = src.CFrame
                if cf ~= e.cf then
                    e.cf = cf
                    c.CFrame = cf + OFFSET
                end
                if c.Size ~= src.Size then c.Size = src.Size end
                if c.Transparency ~= src.Transparency then c.Transparency = src.Transparency end
                if src.Color ~= e.color then
                    e.color = src.Color
                    c.Color = st.recolor(src.Color)
                end
            end
        end
        if i % 400 == 0 then
            if not slice() then return end
            if active.parts ~= parts then return end
        end
    end
    if dead and active.parts == parts then compact(parts) end
end
task.spawn(function()
    while alive do
        task.wait(0.25)
        if ready and not building and not checking and not busy and #portals > 0 then
            local ok, err = pcall(syncLive)
            if not ok then warn("pocket live sync: " .. tostring(err)) end
        end
    end
end)
local function setPortal(P, pos, dir)
    if P.part then
        P.part.CFrame = CFrame.lookAt(pos, pos + dir)
        for _, p in ipairs(P.part:GetChildren()) do
            if p:IsA("BasePart") then p.CFrame = P.part.CFrame * CFrame.new(p.At.Value) end
        end
    end
    P.armed = false
end
local function placeAll()
    for _, P in ipairs(portals) do
        if depth == P.level then
            P.hidden = false
            setPortal(P, P.home + levelOff(P.level), P.facing)
        elseif depth == P.level + 1 and not P.exit then
            P.hidden = false
            setPortal(P, P.home + levelOff(P.level + 1), -P.facing)
        elseif P.exit and depth == P.level - 1 then
            P.hidden = false
            setPortal(P, P.home + levelOff(P.level - 1), -P.facing)
        else
            P.hidden = true
            setPortal(P, P.home + levelOff(P.level), P.facing)
        end
        if P.sound then P.sound.Volume = P.hidden and 0 or SND_VOLUME end
        if P.face and P.hidden then P.face.Enabled = false end
    end
end
local function facingIn(P, hrp)
    local n = P.part.CFrame.LookVector
    local cam = Workspace.CurrentCamera.CFrame.LookVector * Vector3.new(1, 0, 1)
    return hrp.CFrame.LookVector:Dot(n) < -0.3 and cam:Dot(n) < 0
end
local function updateBackroomsSound()
    local want = alive and PD.backrooms and depth >= BACKROOMS_FROM_LEVEL
    if want and #backroomsSnds == 0 then
        for _, def in ipairs(BACKROOMS_SOUNDS) do
            local snd = Instance.new("Sound")
            snd.Name = "PocketBackroomsAmbience"
            snd.SoundId = def.id
            snd.Volume = def.volume
            snd.Looped = true
            snd.Parent = game:GetService("SoundService")
            pcall(function() snd:Play() end)
            backroomsSnds[#backroomsSnds + 1] = snd
        end
    elseif not want and #backroomsSnds > 0 then
        for _, snd in ipairs(backroomsSnds) do
            pcall(function() snd:Stop() end)
            snd:Destroy()
        end
        backroomsSnds = {}
    end
end
local function setTitle()
    updateBackroomsSound()
    PD.updateDimSound()
    PD.applyMute()
    PD.gfxRedraw()
    if titleLabel then
        titleLabel.Text = depth == 0 and "pocket dimension" or ("pocket dim  lvl " .. depth)
    end
end
local function refreshButtons()
    if goBtn then
        goBtn.Text = "[ enter / exit ]"
        goBtn.TextColor3 = depth > 0 and GREEN or Color3.fromRGB(200, 200, 200)
    end
    if skeletonEspBtn then
        skeletonEspBtn.Text = skeletonEspEnabled and "[ESP ON]" or "[ESP OFF]"
        skeletonEspBtn.TextColor3 = skeletonEspEnabled and GREEN or Color3.fromRGB(200, 200, 200)
    end
end
local function showLevel()
    active.folder.Parent = (depth == 1) and Workspace or nil
    for k, f in pairs(levelFolders) do f.Parent = (depth == k) and levelRoot or nil end
    local hide = depth >= 1 and 1 or 0
    if hideState ~= hide then
        hideState = hide
        for _, e in ipairs(active.parts) do
            if not e.dead then e.src.LocalTransparencyModifier = hide end
        end
    end
end
local function travel(nd)
    local hrp, char = myRoot()
    if busy or not hrp or nd < 0 or nd == depth or not firstL0() then return end
    if depth == 0 and not ready then status("still copying...") return end
    busy = true
    local old = depth
    local base = hrp.Position - levelOff(old)
    if old == 0 then lastSafe = hrp.Position end
    if nd == 0 then
        pcall(function() lp:RequestStreamAroundAsync(base, 5) end)
        lastSafe = nil
    end
    depth = nd
    showLevel()
    char:PivotTo(char:GetPivot() + levelOff(nd) - levelOff(old))
    PD.settle(hrp)
    applyLook()
    clearAllGhosts()
    placeAll()
    lastPocketPos = (nd > 0) and hrp.Position or nil
    lastRestoreAt = os.clock()
    refreshAll()
    refreshButtons()
    setTitle()
    lastToggle = os.clock()
    busy = false
    if nd == 0 then
        status("back in the normal world")
    elseif nd > old then
        status("level " .. nd .. (nd >= 2 and (" - weirdness " .. (nd - 1)) or ""))
    else
        status("back up to level " .. nd)
    end
end
local function useDoor(P)
    if P.exit then
        if not P.ready then status("still copying...") return end
        if depth == P.level then travel(depth - 1) else travel(depth + 1) end
        return
    end
    if depth == P.level then
        if not P.ready then status("still copying...") return end
        travel(depth + 1)
    else
        travel(depth - 1)
    end
end
local function destroyPortal(P)
    local kids = {}
    for _, c in ipairs(portals) do
        if c.parent == P then kids[#kids + 1] = c end
    end
    for _, c in ipairs(kids) do destroyPortal(c) end
    clearViews(P)
    clearGhosts(P)
    if P.sound then pcall(function() P.sound:Stop() end) end
    if P.region then P.region.folder:Destroy() P.region = nil end
    if P.part then P.part:Destroy() end
    if P.spark then P.spark:Destroy() end
    if P.face then P.face:Destroy() end
    for _, w in pairs(P.worlds) do w:Destroy() end
    table.clear(P.worlds)
    P.part = nil
    local i = table.find(portals, P)
    if i then table.remove(portals, i) end
end
local function removeAllPortals()
    if alive and ready then
        buildId += 1
        scanCache = nil
    else
        wipe()
    end
    for i = #portals, 1, -1 do
        if portals[i] then destroyPortal(portals[i]) end
    end
    for k, f in pairs(levelFolders) do
        f:Destroy()
        levelFolders[k] = nil
    end
end
local function startUnload(P)
    P.unloading, P.loading = true, false
    if P.ready then P.display = 1 end
    if P.hidden then P.display = 0 end
    P.pauseUntil, P.nextChange = 0, 0
end
local function waitUnloaded(list)
    local t0 = os.clock()
    while alive and os.clock() - t0 < 12 do
        local any = false
        for _, P in ipairs(list) do
            if P.part and P.display > 0 then any = true break end
        end
        if not any then return end
        RunService.Heartbeat:Wait()
    end
end
local function unloadDimension()
    local hrp, char = myRoot()
    if unloadingAll or busy or #portals == 0 then return end
    unloadingAll = true
    local list = {}
    for _, P in ipairs(portals) do
        list[#list + 1] = P
        startUnload(P)
    end
    status("unloading all dimensions...")
    if depth == 0 then
        waitUnloaded(list)
        if not alive then return end
        removeAllPortals()
        unloadingAll = false
        status("portals unloaded")
        return
    end
    if not hrp or not char then unloadingAll = false return end
    busy = true
    waitUnloaded(list)
    if not alive then return end
    local destination = lastSafe or (hrp.Position - levelOff(depth))
    pcall(function() lp:RequestStreamAroundAsync(destination + Vector3.new(0, 3, 0), 5) end)
    depth = 0
    showLevel()
    char:PivotTo(char:GetPivot().Rotation + destination + Vector3.new(0, 3, 0))
    applyLook()
    clearAllGhosts()
    lastSafe = nil
    lastPocketPos = nil
    lastToggle = os.clock()
    busy = false
    removeAllPortals()
    unloadingAll = false
    refreshButtons()
    setTitle()
    status("dimensions unloaded - back in the real map")
end
local function removeNearest()
    local hrp = myRoot()
    if building or busy or unloadingAll or #portals == 0 or not hrp then status("not ready") return end
    local best, bestD
    for _, P in ipairs(portals) do
        if P.part and not P.hidden and P.level == depth then
            local d = (P.part.Position - hrp.Position).Magnitude
            if not bestD or d < bestD then best, bestD = P, d end
        end
    end
    if not best then status("no portal to remove on this level") return end
    if depth == 0 and #level0List() == 1 then
        task.spawn(unloadDimension)
        return
    end
    startUnload(best)
    status("removing nearest portal...")
    waitUnloaded({ best })
    if not alive then return end
    destroyPortal(best)
    scanCache = nil
    status("portal removed (" .. #portals .. " left)")
end
local function placePortal()
    local hrp, char = myRoot()
    local cam = Workspace.CurrentCamera
    if not hrp or not cam or building or busy or unloadingAll then status("not ready") return end
    if #portals >= MAX_PORTALS then status("max portals reached (" .. MAX_PORTALS .. ")") return end
    if depth >= 1 and not ready then status("level 1 not ready") return end
    local off = levelOff(depth)
    local look = cam.CFrame.LookVector * Vector3.new(1, 0, 1)
    if look.Magnitude < 0.1 then look = hrp.CFrame.LookVector * Vector3.new(1, 0, 1) end
    look = look.Unit
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { char, portalFolder }
    params.RespectCanCollide = true
    local feetY = hrp.Position.Y - 3
    local ahead, hit
    for _, dist in ipairs({ 8, 6, 4, 2 }) do
        local a = hrp.Position + look * dist
        local h = Workspace:Raycast(a + Vector3.new(0, 10, 0), Vector3.new(0, -250, 0), params)
        if h and h.Position.Y > feetY - 8 and h.Position.Y < feetY + 6 then
            ahead, hit = a, h
            break
        end
    end
    if not hit then status("no ground ahead - can't place in air") return end
    local groundY = hit.Position.Y - off.Y
    local groundMat = (hit and hit.Instance:IsA("Terrain")) and hit.Material or nil
    local home = Vector3.new(ahead.X - off.X, groundY + LIFT + PH / 2, ahead.Z - off.Z)
    local P = newPortalObj(home, -look, groundY, groundMat, depth)
    P.exit = depth >= 1 and not PD.backrooms
    if depth >= 2 then
        local bestD
        for _, c in ipairs(portals) do
            if c.level == depth - 1 then
                local d = (Vector3.new(c.home.X, 0, c.home.Z) - Vector3.new(home.X, 0, home.Z)).Magnitude
                if not bestD or d < bestD then P.parent, bestD = c, d end
            end
        end
    end
    portals[#portals + 1] = P
    createPortal(P)
    placeAll()
    refreshView(P)
    if not (depth == 0 and ready) then scanCache = nil end
    if depth == 0 then
        status("portal " .. #portals .. "/" .. MAX_PORTALS .. " placed")
        if not ready then
            task.spawn(build)
        else
            task.spawn(loadPortalLocked, P)
        end
    elseif P.exit then
        status("exit portal placed")
        task.spawn(PD.buildExitLocked, P)
    else
        task.spawn(buildRegionLocked, P)
    end
end
local function restoreToPocket(char, hrp)
    hrp.AssemblyLinearVelocity = Vector3.zero
    local target = lastSafe and (lastSafe + levelOff(depth) + Vector3.new(0, 3, 0))
    if not target then
        local P
        for _, c in ipairs(portals) do
            if c.part and not c.hidden then P = c break end
        end
        target = P and (P.part.Position + P.part.CFrame.LookVector * 5) or hrp.Position
    end
    char:PivotTo(char:GetPivot().Rotation + target)
    lastPocketPos = target
    pcall(function() lp:RequestStreamAroundAsync(target, 5) end)
end
keep(RunService.Heartbeat:Connect(function()
    local hrp, char = myRoot()
    if #portals == 0 or busy or respawning or not hrp then return end
    if depth >= 1 then
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum and hum.FloorMaterial ~= Enum.Material.Air then lastSafe = hrp.Position - levelOff(depth) end
        local now = os.clock()
        if lastPocketPos then
            local delta = (hrp.Position - lastPocketPos).Magnitude
            if delta > TP_THRESHOLD and now - lastRestoreAt > 1.5 and now - lastToggle > 1.5 then
                lastRestoreAt = now
                local off = levelOff(depth)
                local pos = hrp.Position
                if PD.outsideLevel(pos) then
                    pos = pos + off
                    char:PivotTo(char:GetPivot().Rotation + pos)
                    pcall(function() lp:RequestStreamAroundAsync(pos, 5) end)
                    PD.settle(hrp)
                    status("game teleported you - same spot, in the dimension")
                else
                    status("game teleported you")
                end
                lastPocketPos = pos
                return
            end
        end
        lastPocketPos = hrp.Position
        if hrp.Position.Y < lowestGround() + levelOff(depth).Y - 600 then
            hrp.AssemblyLinearVelocity = Vector3.zero
            restoreToPocket(char, hrp)
            task.spawn(travel, depth - 1)
            return
        end
    end
    for _, P in ipairs(portals) do
        if P.part and not P.hidden and (depth ~= P.level or P.ready) then
            local cf = P.part.CFrame
            local rel = hrp.Position - cf.Position
            local d, x = rel:Dot(cf.LookVector), rel:Dot(cf.RightVector)
            if d > 1.2 then
                P.armed = true
            elseif P.armed and d < 0.7 and d > -1.5 and math.abs(x) < PW / 2 and math.abs(rel.Y) < PH / 2 + 2
                and os.clock() - lastToggle > 1 and facingIn(P, hrp) then
                task.spawn(useDoor, P)
                break
            end
        end
    end
end))
keep(lp.CharacterAdded:Connect(function(char)
    if depth >= 1 and lastSafe then
        respawning = true
        task.spawn(function()
            local hrp = char:WaitForChild("HumanoidRootPart", 10)
            if hrp then
                task.wait(0.3)
                if PD.outsideLevel(hrp.Position) then
                    local pos = hrp.Position + levelOff(depth)
                    char:PivotTo(char:GetPivot().Rotation + pos)
                    lastPocketPos = pos
                    pcall(function() lp:RequestStreamAroundAsync(pos, 5) end)
                    PD.settle(hrp)
                else
                    restoreToPocket(char, hrp)
                end
                placeAll()
                refreshAll()
                lastToggle = os.clock()
                status("game teleported you - back in level " .. depth)
            end
            respawning = false
        end)
    else
        depth = 0
        showLevel()
        applyLook()
        clearAllGhosts()
        placeAll()
        refreshAll()
        refreshButtons()
        setTitle()
    end
end))
local GREY = Color3.fromRGB(200, 200, 200)
local gui = Instance.new("ScreenGui")
gui.Name, gui.ResetOnSpawn, gui.IgnoreGuiInset, gui.DisplayOrder = "PocketDimension", false, true, 100
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Enabled = true
gui.Parent = lp:WaitForChild("PlayerGui")
local function el(class, parent, props)
    local o = Instance.new(class)
    o.BorderSizePixel = 0
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end
local function text(class, parent, str, size, pos)
    local o = el(class, parent, { Text = str, Size = size, Position = pos, BackgroundTransparency = 1,
        Font = Enum.Font.Code, TextSize = 14, TextColor3 = GREY, ZIndex = 60 })
    if o:IsA("TextButton") then
        o.Active = true
        o.Selectable = true
        o.AutoButtonColor = true
    end
    return o
end
local FULL_H = 236
local panel = el("Frame", gui, { Size = UDim2.fromOffset(200, FULL_H), Position = UDim2.fromOffset(12, 68),
    BackgroundColor3 = Color3.fromRGB(15, 15, 17), BorderSizePixel = 1,
    BorderColor3 = Color3.fromRGB(55, 55, 60), Active = true, ZIndex = 50 })
local bar = el("Frame", panel, { Size = UDim2.new(1, 0, 0, 22), BackgroundColor3 = Color3.fromRGB(28, 28, 32),
    Active = true, ZIndex = 50 })
titleLabel = text("TextLabel", bar, "pocket dimension", UDim2.new(1, -45, 1, 0), UDim2.fromOffset(8, 0))
titleLabel.TextXAlignment = Enum.TextXAlignment.Left
local close = text("TextButton", bar, "X", UDim2.fromOffset(20, 22), UDim2.new(1, -20, 0, 0))
local mini = text("TextButton", bar, "-", UDim2.fromOffset(20, 22), UDim2.new(1, -40, 0, 0))
local body = el("Frame", panel, { Size = UDim2.new(1, 0, 1, -22), Position = UDim2.fromOffset(0, 22),
    BackgroundTransparency = 1, ZIndex = 50 })
local function row(y, label)
    local r = text("TextButton", body, label or "", UDim2.new(1, -16, 0, 26), UDim2.fromOffset(8, y))
    r.TextXAlignment = Enum.TextXAlignment.Left
    return r
end
local placeBtn = row(4, "[ place portal ]")
placeBtn.TextColor3 = GREEN
goBtn = row(32, "[ enter / exit ]")
local removeBtn = row(60, "[ remove nearest ]")
local unloadBtn = row(88, "[ unload all ]")
local styleRow = row(116)
styleRow.Size = UDim2.new(1, -92, 0, 26)
skeletonEspBtn = text("TextButton", body, "[ESP ON]", UDim2.fromOffset(76, 26), UDim2.fromOffset(116, 116))
skeletonEspBtn.TextSize = 12
skeletonEspBtn.TextXAlignment = Enum.TextXAlignment.Center
local function drawStyle()
    styleRow.Text = "style: " .. STYLES[styleIndex].name
    styleRow.TextColor3 = GREEN
end
drawStyle()
refreshButtons()
local monsterRow = row(144)
local backroomsRow = row(172)
local cutsceneRow = row(200)
local function drawToggles()
    monsterRow.Text = "monster: " .. (PD.monster and "ON" or "OFF")
    monsterRow.TextColor3 = PD.monster and GREEN or GREY
    backroomsRow.Text = "backrooms: " .. (PD.backrooms and "ON" or "OFF")
    backroomsRow.TextColor3 = PD.backrooms and GREEN or GREY
    cutsceneRow.Text = "cutscene: " .. (PD.cutscene and "ON" or "OFF")
    cutsceneRow.TextColor3 = PD.cutscene and GREEN or GREY
end
drawToggles()
monsterRow.Activated:Connect(function()
    PD.monster = not PD.monster
    if PD.monster then mon.respawnAt = os.clock() + 8 end
    drawToggles()
    status(PD.monster and "monster ON" or "monster OFF")
end)
backroomsRow.Activated:Connect(function()
    PD.backrooms = not PD.backrooms
    drawToggles()
    updateBackroomsSound()
    status(PD.backrooms and "backrooms ON" or "backrooms OFF - exit portals")
end)
cutsceneRow.Activated:Connect(function()
    PD.cutscene = not PD.cutscene
    drawToggles()
    status(PD.cutscene and "cutscene ON" or "cutscene OFF - instant return")
end)
skeletonEspBtn.Activated:Connect(function()
    skeletonEspEnabled = not skeletonEspEnabled
    refreshButtons()
    status(skeletonEspEnabled and "skeleton ESP enabled" or "skeleton ESP disabled")
end)
placeBtn.Activated:Connect(placePortal)
goBtn.Activated:Connect(function()
    local hrp = myRoot()
    if not hrp or #portals == 0 then status("place a portal first") return end
    local best
    for _, P in ipairs(portals) do
        if P.part and not P.hidden then
            local rel = hrp.Position - P.part.Position
            local d = rel:Dot(P.part.CFrame.LookVector)
            if d >= -1.5 and d <= 8 and math.abs(rel:Dot(P.part.CFrame.RightVector)) <= PW and facingIn(P, hrp) then
                best = best or P
            end
        end
    end
    if not best then status("stand in front of a portal, facing it") return end
    task.spawn(useDoor, best)
end)
removeBtn.Activated:Connect(function() task.spawn(removeNearest) end)
unloadBtn.Activated:Connect(function() task.spawn(unloadDimension) end)
styleRow.Activated:Connect(function()
    if depth > 0 then status("exit to the real map first, then change style") return end
    styleIndex = styleIndex % #STYLES + 1
    drawStyle()
    for _, e in ipairs(active.parts) do
        if not e.dead then e.copy.Color = STYLES[styleIndex].recolor(e.color) end
    end
    for _, P in ipairs(level0List()) do task.spawn(buildViews, P) end
end)
do
    local min, max, step = 100, 500, 50
    local lbl = text("TextLabel", body, "", UDim2.new(1, -16, 0, 16), UDim2.fromOffset(8, 232))
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    local hit = el("Frame", body, { Size = UDim2.new(1, -16, 0, 26), Position = UDim2.fromOffset(8, 248),
        BackgroundTransparency = 1, Active = true, ZIndex = 50 })
    local track = el("Frame", hit, { Size = UDim2.new(1, 0, 0, 6), AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0), BackgroundColor3 = Color3.fromRGB(45, 45, 52), ZIndex = 50 })
    local fill = el("Frame", track, { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = GREEN, ZIndex = 50 })
    local knob = el("Frame", track, { Size = UDim2.fromOffset(12, 18), AnchorPoint = Vector2.new(0.5, 0.5),
        BackgroundColor3 = Color3.fromRGB(235, 235, 235), ZIndex = 50 })
    local function draw()
        local a = math.clamp((range - min) / (max - min), 0, 1)
        fill.Size = UDim2.new(a, 0, 1, 0)
        knob.Position = UDim2.new(a, 0, 0.5, 0)
        lbl.Text = string.format("range: %d studs", range)
    end
    local function apply(x)
        local a = math.clamp((x - hit.AbsolutePosition.X) / math.max(hit.AbsoluteSize.X, 1), 0, 1)
        range = math.clamp(math.floor((min + a * (max - min)) / step + 0.5) * step, min, max)
        draw()
    end
    local sdrag
    hit.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            sdrag = input
            if PD.scroll then PD.scroll.ScrollingEnabled = false end
            apply(input.Position.X)
        end
    end)
    keep(UIS.InputChanged:Connect(function(input)
        if sdrag and (input == sdrag or input.UserInputType == Enum.UserInputType.MouseMovement) then
            apply(input.Position.X)
        end
    end))
    keep(UIS.InputEnded:Connect(function(input)
        if sdrag and (input == sdrag or input.UserInputType == Enum.UserInputType.MouseButton1) then
            sdrag = nil
            if PD.scroll then PD.scroll.ScrollingEnabled = true end
            for _, P in ipairs(portals) do
                if P.part and (P.level > 0 or depth == 0) then task.spawn(buildViewsFor, P) end
            end
        end
    end))
    draw()
end
hint = text("TextLabel", body, "face a spot, place portal", UDim2.new(1, -16, 0, 16), UDim2.fromOffset(8, 280))
hint.TextXAlignment = Enum.TextXAlignment.Left
hint.TextColor3 = Color3.fromRGB(130, 130, 138)
hint.TextTruncate = Enum.TextTruncate.AtEnd
local tabMainBtn = text("TextButton", body, "[main]", UDim2.fromOffset(90, 22), UDim2.fromOffset(8, 2))
local tabGfxBtn = text("TextButton", body, "[graphics]", UDim2.fromOffset(90, 22), UDim2.fromOffset(102, 2))
local scroll = el("ScrollingFrame", body, { Size = UDim2.new(1, 0, 1, -26), Position = UDim2.fromOffset(0, 26),
    BackgroundTransparency = 1, ZIndex = 50, ScrollBarThickness = 4, ScrollBarImageColor3 = GREEN,
    CanvasSize = UDim2.fromOffset(0, 304), AutomaticCanvasSize = Enum.AutomaticSize.None,
    ScrollingDirection = Enum.ScrollingDirection.Y, ElasticBehavior = Enum.ElasticBehavior.Never })
PD.scroll = scroll
local gbody = el("Frame", scroll, { Size = UDim2.new(1, -6, 0, 306), Position = UDim2.fromOffset(0, 0),
    BackgroundTransparency = 1, ZIndex = 50, Visible = false })
PD.mainItems = {}
for _, c in ipairs(body:GetChildren()) do
    if c ~= scroll and c ~= tabMainBtn and c ~= tabGfxBtn then
        PD.mainItems[#PD.mainItems + 1] = c
        c.Parent = scroll
    end
end
function PD.panelH(small) return small and 22 or 236 end
function PD.showTab(gfx)
    PD.tabGfx = gfx
    gbody.Visible = gfx
    for _, c in ipairs(PD.mainItems) do c.Visible = not gfx end
    scroll.CanvasSize = UDim2.fromOffset(0, gfx and 310 or 304)
    scroll.CanvasPosition = Vector2.zero
    tabMainBtn.TextColor3 = gfx and GREY or GREEN
    tabGfxBtn.TextColor3 = gfx and GREEN or GREY
    if gfx then PD.gfxRedraw() end
end
tabMainBtn.Activated:Connect(function() PD.showTab(false) end)
tabGfxBtn.Activated:Connect(function() PD.showTab(true) end)
do
    local infoBtn = text("TextButton", body, "[info]", UDim2.new(1/3, -6, 0, 22), UDim2.new(2/3, 0, 0, 2))
    tabMainBtn.Size, tabMainBtn.Position = UDim2.new(1/3, -6, 0, 22), UDim2.new(0, 6, 0, 2)
    tabGfxBtn.Size, tabGfxBtn.Position = UDim2.new(1/3, -6, 0, 22), UDim2.new(1/3, 3, 0, 2)
    tabGfxBtn.TextSize = 12
    local function head(s) return '<font color="rgb(120,230,130)"><b>' .. s .. '</b></font>\n' end
    local info = text("TextLabel", scroll, "", UDim2.new(1, -16, 0, 0), UDim2.fromOffset(8, 4))
    info.AutomaticSize = Enum.AutomaticSize.Y
    info.RichText, info.TextWrapped, info.TextSize, info.Visible = true, true, 12, false
    info.TextXAlignment, info.TextYAlignment = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top
    info.TextTruncate = Enum.TextTruncate.None
    info.Text = head("QUICK START")
        .. "1. face open ground and tap [ place portal ]. the first one loads a copy of the map, wait for it to finish\n"
        .. "2. stand in front of the portal (within ~8 studs), facing it, then tap [ enter / exit ]\n"
        .. "3. inside, place another portal to get a way back out\n"
        .. "\n"
        .. head("PORTALS")
        .. "• place portal: put on the ground 2-8 studs ahead of you. it can't go in mid-air\n"
        .. "• max 24 portals at once\n"
        .. "• enter / exit: you must be close and facing the door, otherwise the hint line tells you\n"
        .. "• remove nearest: deletes the closest portal\n"
        .. "• unload all: removes every portal and the map copy\n"
        .. "• auto close: if you stay 150+ studs from every portal for 3 minutes in the real map, the dimension unloads itself\n"
        .. "• range (100-500): how far you can see through a door. the views rebuild when you let go of the slider\n"
        .. "\n"
        .. head("DIMENSION")
        .. "• level 1 is a copy of the real map 3000 studs above it\n"
        .. "• a portal placed inside leads one level deeper. every level is its own copy, stacked higher\n"
        .. "• style: exact / dream / noir / neon. changes the look of the copy. only works from the real map\n"
        .. "• monster: on / off. it can appear from level 3 down. turning it on again brings it back after ~8 s\n"
        .. "• backrooms: on / off. from level 3 the backrooms and their ambient sound start. when off, portals you place inside act as exits\n"
        .. "\n"
        .. head("FALLING")
        .. "• if you fall about 40 studs below your last safe spot with nothing under you, you get pulled out of the void\n"
        .. "• safe spot = the last solid ground you stood on, in the real map or in a level\n"
        .. "• cutscene: on = the full dream animation (fog, faint, \"it was just a dream\")\n"
        .. "• cutscene: off = skips the animation and puts you straight back in front of the nearest portal\n"
        .. "• both ways you end up in the real map and that portal closes\n"
        .. "• there is a 3 second cooldown after each rescue\n"
        .. "\n"
        .. head("PLAYERS")
        .. "• [ESP ON/OFF]: skeleton outlines of other players while you're inside the dimension\n"
        .. "• tap a skeleton to show that player's items for 3 seconds, then tap an item to copy it\n"
        .. "\n"
        .. head("GRAPHICS TAB")
        .. "• sliders: time, brightness, exposure, ambient, saturation, contrast, fog\n"
        .. "• [day] and [night] are quick presets, [reset] returns to the style's own look\n"
        .. "• only applies inside the dimension. in the real map your own lighting is left alone\n"
        .. "\n"
        .. head("WINDOW")
        .. "• drag the title bar to move the panel\n"
        .. "• - minimizes, + opens it again\n"
        .. "• X closes the script and puts everything back (lighting, portals, levels). if you're inside, you're moved back to the real map first\n"
        .. "• the line at the bottom of the main tab shows status messages\n"
    local showTab = PD.showTab
    local function canvas()
        if info.Visible then scroll.CanvasSize = UDim2.fromOffset(0, info.AbsoluteSize.Y + 12) end
    end
    keep(info:GetPropertyChangedSignal("AbsoluteSize"):Connect(canvas))
    function PD.showTab(gfx)
        info.Visible = false
        infoBtn.TextColor3 = GREY
        showTab(gfx)
    end
    infoBtn.Activated:Connect(function()
        showTab(false)
        for _, c in ipairs(PD.mainItems) do c.Visible = false end
        tabMainBtn.TextColor3 = GREY
        infoBtn.TextColor3 = GREEN
        info.Visible = true
        canvas()
    end)
end
function PD.slider(y, name, min, max, step, fmt, get, set)
    local lbl = text("TextLabel", gbody, "", UDim2.new(1, -16, 0, 16), UDim2.fromOffset(8, y))
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    local hit = el("Frame", gbody, { Size = UDim2.new(1, -16, 0, 20), Position = UDim2.fromOffset(8, y + 16),
        BackgroundTransparency = 1, Active = true, ZIndex = 50 })
    local track = el("Frame", hit, { Size = UDim2.new(1, 0, 0, 6), AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0), BackgroundColor3 = Color3.fromRGB(45, 45, 52), ZIndex = 50 })
    local fill = el("Frame", track, { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = GREEN, ZIndex = 50 })
    local knob = el("Frame", track, { Size = UDim2.fromOffset(12, 18), AnchorPoint = Vector2.new(0.5, 0.5),
        BackgroundColor3 = Color3.fromRGB(235, 235, 235), ZIndex = 50 })
    local function draw()
        local v = get()
        local a = math.clamp((v - min) / (max - min), 0, 1)
        fill.Size = UDim2.new(a, 0, 1, 0)
        knob.Position = UDim2.new(a, 0, 0.5, 0)
        lbl.Text = name .. ": " .. string.format(fmt, v)
    end
    local function apply(x)
        local a = math.clamp((x - hit.AbsolutePosition.X) / math.max(hit.AbsoluteSize.X, 1), 0, 1)
        local v = math.clamp(math.floor((min + a * (max - min)) / step + 0.5) * step, min, max)
        set(v)
        PD.applyGfx()
        draw()
    end
    local sdrag
    hit.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            sdrag = input
            if PD.scroll then PD.scroll.ScrollingEnabled = false end
            apply(input.Position.X)
            if depth < 1 then status("graphics apply inside the dimension") end
        end
    end)
    keep(UIS.InputChanged:Connect(function(input)
        if sdrag and (input == sdrag or input.UserInputType == Enum.UserInputType.MouseMovement) then
            apply(input.Position.X)
        end
    end))
    keep(UIS.InputEnded:Connect(function(input)
        if sdrag and (input == sdrag or input.UserInputType == Enum.UserInputType.MouseButton1) then
            sdrag = nil
            if PD.scroll then PD.scroll.ScrollingEnabled = true end
        end
    end))
    PD.redraws[#PD.redraws + 1] = draw
    draw()
end
do
    local g = PD.gfx
    PD.slider(4, "time", 0, 24, 0.25, "%.2f", function() return g.clock or Lighting.ClockTime end, function(v) g.clock = v end)
    PD.slider(42, "brightness", 0, 6, 0.1, "%.1f", function() return g.bright or Lighting.Brightness end, function(v) g.bright = v end)
    PD.slider(80, "exposure", -3, 3, 0.1, "%.1f", function() return g.exposure or Lighting.ExposureCompensation end, function(v) g.exposure = v end)
    PD.slider(118, "ambient", 0, 1, 0.05, "%.2f", function() return g.amb or Lighting.Ambient.R end, function(v) g.amb = v end)
    PD.slider(156, "saturation", -1, 1, 0.05, "%.2f", function() return g.sat or (fx and fx.Saturation) or 0 end, function(v) g.sat = v end)
    PD.slider(194, "contrast", -0.5, 1, 0.05, "%.2f", function() return g.contrast or (fx and fx.Contrast) or 0 end, function(v) g.contrast = v end)
    PD.slider(232, "fog", 100, 5000, 50, "%d", function() return math.min(g.fog or Lighting.FogEnd, 5000) end, function(v) g.fog = v end)
    local function btn(x, label, fn)
        local b = text("TextButton", gbody, label, UDim2.fromOffset(56, 26), UDim2.fromOffset(x, 274))
        b.TextColor3 = GREEN
        b.Activated:Connect(fn)
    end
    local function preset(t)
        for k in pairs(g) do g[k] = nil end
        for k, v in pairs(t) do g[k] = v end
        PD.applyGfx()
        PD.gfxRedraw()
    end
    btn(8, "[day]", function() preset({ clock = 14, bright = 2, exposure = 0, amb = 0.5 }) end)
    btn(70, "[night]", function() preset({ clock = 0, bright = 0.8, exposure = -0.3, amb = 0.1 }) end)
    btn(132, "[reset]", function()
        for k in pairs(g) do g[k] = nil end
        if depth >= 1 then applyLook() end
        PD.gfxRedraw()
    end)
end
local small = false
do
    local GuiService = game:GetService("GuiService")
    local HOLD, SLOT = 3, 40
    local hb = el("Frame", gui, { Size = UDim2.fromOffset(SLOT + 8, SLOT + 8), AnchorPoint = Vector2.new(0.5, 0),
        BackgroundColor3 = Color3.fromRGB(15, 15, 17), BackgroundTransparency = 0.1, BorderSizePixel = 1,
        BorderColor3 = Color3.fromRGB(55, 55, 60), Active = true, ZIndex = 70, Visible = false })
    local holder = el("Frame", hb, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 70 })
    new("UIListLayout", holder, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4),
        HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Center,
        SortOrder = Enum.SortOrder.LayoutOrder })
    local nameLbl = text("TextLabel", hb, "", UDim2.new(1, 0, 0, 14), UDim2.new(0, 0, 1, 2))
    nameLbl.TextSize = 12
    nameLbl.TextStrokeTransparency = 0.5
    local target, expires, sig
    local function items(plr)
        local out = {}
        local bp = plr:FindFirstChildOfClass("Backpack")
        if bp then
            for _, t in ipairs(bp:GetChildren()) do
                if t:IsA("Tool") then out[#out + 1] = { tool = t, eq = false } end
            end
        end
        if plr.Character then
            for _, t in ipairs(plr.Character:GetChildren()) do
                if t:IsA("Tool") then out[#out + 1] = { tool = t, eq = true } end
            end
        end
        return out
    end
    local function render(force)
        local its = items(target)
        local names = {}
        for _, e in ipairs(its) do names[#names + 1] = e.tool.Name .. (e.eq and "*" or "") end
        local now = table.concat(names, "|")
        if not force and now == sig then return end
        sig = now
        for _, c in ipairs(holder:GetChildren()) do
            if c:IsA("GuiObject") then c:Destroy() end
        end
        nameLbl.Text = target.DisplayName
        if #its == 0 then
            hb.Size = UDim2.fromOffset(120, SLOT + 8)
            local e = text("TextLabel", holder, "no items", UDim2.new(1, -8, 1, -8), UDim2.new())
            e.TextColor3 = Color3.fromRGB(130, 130, 138)
            return
        end
        hb.Size = UDim2.fromOffset(#its * (SLOT + 4) + 4, SLOT + 8)
        for i, e in ipairs(its) do
            local t = e.tool
            local hasIcon = t.TextureId ~= ""
            local b = el("TextButton", holder, { Size = UDim2.fromOffset(SLOT, SLOT), LayoutOrder = i,
                BackgroundColor3 = e.eq and Color3.fromRGB(30, 60, 36) or Color3.fromRGB(28, 28, 32),
                Font = Enum.Font.Code, TextSize = 10, TextWrapped = true, TextColor3 = e.eq and GREEN or GREY,
                Text = hasIcon and "" or t.Name, ZIndex = 71, AutoButtonColor = true })
            if hasIcon then
                el("ImageLabel", b, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1,
                    Image = t.TextureId, ZIndex = 72 })
            end
            b.Activated:Connect(function()
                expires = os.clock() + HOLD
                local ok = pcall(function()
                    local was = t.Archivable
                    t.Archivable = true
                    local c = t:Clone()
                    t.Archivable = was
                    c.Parent = lp:FindFirstChildOfClass("Backpack") or lp:WaitForChild("Backpack", 3)
                end)
                status(ok and ("copied " .. t.Name) or "couldn't copy that item")
            end)
        end
    end
    function PD.showHotbar(plr)
        target, expires, sig = plr, os.clock() + HOLD, nil
        render(true)
    end
    local lastCheck = 0
    keep(RunService.RenderStepped:Connect(function()
        if not target then return end
        local root = target.Character and target.Character:FindFirstChild("HumanoidRootPart")
        local cam = Workspace.CurrentCamera
        if not alive or depth < 1 or not root or not cam or target.Parent ~= Players or os.clock() > expires then
            hb.Visible = false
            target = nil
            return
        end
        local v = cam:WorldToViewportPoint(root.Position + levelOff(depth) - Vector3.new(0, 3.2, 0))
        if v.Z <= 0 then
            hb.Visible = false
            return
        end
        hb.Position = UDim2.fromOffset(v.X, v.Y + 6)
        hb.Visible = true
        if os.clock() - lastCheck > 0.3 then
            lastCheck = os.clock()
            pcall(render, false)
        end
    end))
    keep(UIS.InputBegan:Connect(function(input, gp)
        if gp or not alive or depth < 1 or not skeletonEspEnabled then return end
        local ut = input.UserInputType
        local pos
        if ut == Enum.UserInputType.MouseButton1 then
            pos = UIS:GetMouseLocation()
        elseif ut == Enum.UserInputType.Touch then
            pos = Vector2.new(input.Position.X, input.Position.Y) + GuiService:GetGuiInset()
        else
            return
        end
        local cam = Workspace.CurrentCamera
        if not cam then return end
        local off = levelOff(depth)
        local best, bestD = nil, 28
        for plr, s in pairs(dimEsp) do
            for _, l in ipairs(s.lines) do
                if l.box.Visible and l.a.Parent and l.b.Parent then
                    local va = cam:WorldToViewportPoint(l.a.Position + off)
                    local vb = cam:WorldToViewportPoint(l.b.Position + off)
                    if va.Z > 0 and vb.Z > 0 then
                        local A, B = Vector2.new(va.X, va.Y), Vector2.new(vb.X, vb.Y)
                        local ab = B - A
                        local len2 = ab:Dot(ab)
                        local k = len2 > 0 and math.clamp((pos - A):Dot(ab) / len2, 0, 1) or 0
                        local d = (pos - (A + ab * k)).Magnitude
                        if d < bestD then best, bestD = plr, d end
                    end
                end
            end
        end
        if best then PD.showHotbar(best) end
    end))
end
function PD.refit() panel.Size = UDim2.fromOffset(200, PD.panelH(small)) end
mini.Activated:Connect(function()
    small = not small
    mini.Text = small and "+" or "-"
    body.Visible = not small
    PD.refit()
end)
PD.showTab(false)
local drag, from, startPos
titleLabel.Active = true
titleLabel.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        drag, from, startPos = input, input.Position, panel.Position
    end
end)
keep(UIS.InputChanged:Connect(function(input)
    if drag and (input == drag or input.UserInputType == Enum.UserInputType.MouseMovement) then
        local d = input.Position - from
        panel.Position = startPos + UDim2.fromOffset(d.X, d.Y)
    end
end))
keep(UIS.InputEnded:Connect(function(input)
    if input == drag or input.UserInputType == Enum.UserInputType.MouseButton1 then drag = nil end
end))
keep(game.DescendantAdded:Connect(function(d)
    if PD.muteOn and d:IsA("Sound") then task.defer(PD.muteOne, d) end
end))
task.spawn(function()
    while alive do
        task.wait(0.5)
        if PD.muteOn then
            for s in pairs(PD.muted) do
                if not s.Parent then PD.muted[s] = nil
                elseif s.Volume ~= 0 then s.Volume = 0 end
            end
        end
    end
end)
do
    local pg = lp:WaitForChild("PlayerGui")
    local function bad(o)
        if not (o:IsA("LayerCollector") or o:IsA("GuiObject")) then return false end
        local n = o.Name:lower()
        return n:find("blizzard", 1, true) or n:find("sandui", 1, true) or n:find("sandstorm", 1, true)
    end
    local function kill(o)
        if o == gui or o:IsDescendantOf(gui) then return end
        if bad(o) then pcall(function() o:Destroy() end) end
    end
    for _, o in ipairs(pg:GetDescendants()) do kill(o) end
    keep(pg.DescendantAdded:Connect(function(o) task.defer(kill, o) end))
end
do
    local IDLE_CLOSE, NEAR_R = 180, 150
    local function nearPortal()
        local hrp = myRoot()
        if not hrp then return false end
        for _, P in ipairs(portals) do
            if P.part and not P.hidden and (P.part.Position - hrp.Position).Magnitude <= NEAR_R then return true end
        end
        return false
    end
    task.spawn(function()
        local since, count, toggled = os.clock(), 0, lastToggle
        while alive do
            task.wait(1)
            if (PD.sky.enabled and PD.sky.keepLoaded) or #portals ~= count or lastToggle ~= toggled or depth > 0 or building or busy or not ready or nearPortal() then
                since, count, toggled = os.clock(), #portals, lastToggle
            elseif count > 0 and not unloadingAll and os.clock() - since >= IDLE_CLOSE then
                unloadDimension()
            end
        end
    end)
end
do
    local atm = Lighting:FindFirstChildOfClass("Atmosphere")
    local fogS, fogE, fogC = Lighting.FogStart, Lighting.FogEnd, Lighting.FogColor
    local dens, haze, col, decay = 0, 0, nil, nil
    if atm then dens, haze, col, decay = atm.Density, atm.Haze, atm.Color, atm.Decay end
    keep(RunService.Heartbeat:Connect(function()
        if depth ~= 0 or PD.dreamFog then return end
        if Lighting.FogEnd < fogE - 1 then
            Lighting.FogStart, Lighting.FogEnd, Lighting.FogColor = fogS, fogE, fogC
        end
        local a = Lighting:FindFirstChildOfClass("Atmosphere")
        if a and (a.Density > dens + 0.01 or a.Haze > haze + 0.01) then
            a.Density, a.Haze = dens, haze
            if col then a.Color, a.Decay = col, decay end
        end
    end))
end

-- auto delete anything called UnderwaterVision
do
    local function isVision(o)
        local ok, hit = pcall(function()
            local n = o.Name:lower():gsub("[%s_%-]", "")
            return n:find("underwatervision", 1, true) ~= nil
        end)
        return ok and hit
    end
    local function zap(o)
        if isVision(o) then pcall(function() o:Destroy() end) end
    end
    keep(game.DescendantAdded:Connect(function(o)
        if isVision(o) then task.defer(zap, o) end
    end))
    task.spawn(function()
        for i, o in ipairs(game:GetDescendants()) do
            zap(o)
            if i % 4000 == 0 then task.wait() end
        end
        -- catches objects that get renamed after they're created
        while alive do
            task.wait(0.5)
            for _, root in ipairs({ lp:FindFirstChild("PlayerGui"), Lighting, Workspace.CurrentCamera, lp.Character }) do
                for _, o in ipairs(root:GetDescendants()) do zap(o) end
            end
        end
    end)
end

-- flood auto-escape (dimension above) + underwater visual strip
;(function()
    local CFG = PD.sky
    local pg = lp:WaitForChild("PlayerGui")
    local T = Workspace.Terrain
    local function hasKey(str, keys)
        str = str:lower()
        for _, k in ipairs(keys) do
            if str:find(k, 1, true) then return true end
        end
        return false
    end
    local function ours(o)
        return o == gui or o:IsDescendantOf(gui) or o:IsDescendantOf(portalFolder)
            or o:IsDescendantOf(levelRoot) or o:FindFirstAncestor("PocketCopy") ~= nil
    end

    -- signal 1: on-screen text
    local labels, floodParts = {}, {}
    local function trackLabel(d)
        if (d:IsA("TextLabel") or d:IsA("TextButton")) and not ours(d) then labels[d] = true end
    end
    for _, d in ipairs(pg:GetDescendants()) do trackLabel(d) end
    keep(pg.DescendantAdded:Connect(trackLabel))
    keep(pg.DescendantRemoving:Connect(function(d) labels[d] = nil end))
    local function shown(o)
        local p = o
        while p and p ~= pg do
            if p:IsA("GuiObject") and not p.Visible then return false end
            if p:IsA("LayerCollector") and not p.Enabled then return false end
            p = p.Parent
        end
        return p == pg
    end
    local function floodText()
        for l in pairs(labels) do
            if l.Parent and l.Text ~= "" and l.TextTransparency < 1 and hasKey(l.Text, CFG.keys) and shown(l) then
                return true
            end
        end
        return false
    end

    -- signal 2: a flood part whose top is reaching the player
    local function trackPart(d)
        if d:IsA("BasePart") and hasKey(d.Name, CFG.partKeys) and not ours(d) then floodParts[d] = true end
    end
    task.spawn(function()
        local n = 0
        for _, d in ipairs(Workspace:GetDescendants()) do
            trackPart(d)
            n = n + 1
            if n % 3000 == 0 then task.wait() end
        end
    end)
    keep(Workspace.DescendantAdded:Connect(trackPart))
    local function partThreat(p3)
        for p in pairs(floodParts) do
            if not p.Parent then
                floodParts[p] = nil
            elseif p.Transparency < 1 then
                local c, sz = p.Position, p.Size
                local over = math.abs(p3.X - c.X) <= sz.X / 2 + 20 and math.abs(p3.Z - c.Z) <= sz.Z / 2 + 20
                if over and c.Y + sz.Y / 2 > p3.Y - 8 then return true end
            end
        end
        return false
    end

    -- signal 3: already swimming (real map only)
    local function swimming()
        local _, char = myRoot()
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        return hum ~= nil and hum:GetState() == Enum.HumanoidStateType.Swimming
    end

    local function flooding()
        if floodText() then return true end
        local hrp = myRoot()
        if hrp and partThreat(hrp.Position - levelOff(depth)) then return true end
        return depth == 0 and swimming()
    end

    -- underwater visuals
    local saved = { T.WaterTransparency, T.WaterReflectance, T.WaterWaveSize, T.WaterWaveSpeed }
    local killed = {}
    local function strip(o)
        if o == fx or not hasKey(o.Name, CFG.waterKeys) or ours(o) then return end
        if o:IsA("PostEffect") then
            if killed[o] == nil then killed[o] = o.Enabled end
            o.Enabled = false
        elseif o:IsA("LayerCollector") then
            if killed[o] == nil then killed[o] = o.Enabled end
            o.Enabled = false
        elseif o:IsA("GuiObject") then
            if killed[o] == nil then killed[o] = o.Visible end
            o.Visible = false
        end
    end
    local function sweep()
        if not CFG.noWater then return end
        if T.WaterTransparency ~= 1 then T.WaterTransparency = 1 end
        if T.WaterReflectance ~= 0 then T.WaterReflectance = 0 end
        if T.WaterWaveSize ~= 0 then T.WaterWaveSize = 0 end
        if T.WaterWaveSpeed ~= 0 then T.WaterWaveSpeed = 0 end
        for _, o in ipairs(Lighting:GetDescendants()) do strip(o) end
        local cam = Workspace.CurrentCamera
        if cam then for _, o in ipairs(cam:GetChildren()) do strip(o) end end
    end
    for _, o in ipairs(pg:GetDescendants()) do if CFG.noWater then strip(o) end end
    keep(pg.DescendantAdded:Connect(function(o) if CFG.noWater then task.defer(strip, o) end end))
    keep(Lighting.DescendantAdded:Connect(function(o) if CFG.noWater then task.defer(strip, o) end end))
    function PD.skyRestore()
        pcall(function()
            T.WaterTransparency, T.WaterReflectance, T.WaterWaveSize, T.WaterWaveSpeed = saved[1], saved[2], saved[3], saved[4]
        end)
        for o, v in pairs(killed) do
            pcall(function()
                if o:IsA("GuiObject") and not o:IsA("LayerCollector") then o.Visible = v else o.Enabled = v end
            end)
        end
    end

    task.spawn(function()
        local lastTry, clearSince = 0, nil
        while alive do
            task.wait(0.4)
            sweep()
        end
    end)
end)()
-- anti fall damage (from Suit Hub): the engine sees zero velocity when it replicates, you keep your real one for rendering
PD.antiFall = true
keep(RunService.Heartbeat:Connect(function()
    if not alive then return end
    local hrp = myRoot()
    if not PD.antiFall or not hrp or hrp.Anchored then
        PD.realVel = nil
        return
    end
    local v = hrp.AssemblyLinearVelocity
    PD.realVel = v   -- the cutscene's fall trigger reads this, since the live value is zeroed here
    if v.Y > -35 then return end   -- only mask real falls; touching velocity while walking makes you slide
    hrp.AssemblyLinearVelocity = Vector3.zero
    RunService.RenderStepped:Wait()
    if alive and hrp.Parent and not hrp.Anchored then hrp.AssemblyLinearVelocity = v end
end))

-- cloud catch cutscene ("it was just a dream")
;(function()
    local SCENE = "faint"   -- "faint" or "cloud"
    local CLOUD_ID, EMOTE_ID = 14343104543, 116049125148533
    local CLOUD_WIDTH = 12
    local SINK = 1.3        -- how deep you sit in the cloud (bigger = deeper)
    local LIFT_TIME = 12    -- seconds for the ride up
    local DROP = 40         -- studs below your last safe spot before the cloud comes
    local TweenService = game:GetService("TweenService")
    local safe, running, abort, cooldown = {}, false, false, 0

    local template
    local function prepCloud()
        local m = Instance.new("Model")
        pcall(function()
            for _, o in ipairs(game:GetObjects("rbxassetid://" .. CLOUD_ID)) do o.Parent = m end
        end)
        if not m:FindFirstChildWhichIsA("BasePart", true) then
            for _, b in ipairs({ { 0, 0, 0, 7 }, { 4, -0.5, 1, 5 }, { -4, -0.5, -1, 5 }, { 1.5, -0.3, -3, 5 },
                { -1.5, -0.3, 3, 5 }, { 3, -0.8, -2, 4 }, { -3, -0.8, 2, 4 } }) do
                new("Part", m, { Shape = Enum.PartType.Ball, Size = Vector3.one * b[4], Position = Vector3.new(b[1], b[2], b[3]),
                    Color = Color3.fromRGB(245, 247, 255), Material = Enum.Material.SmoothPlastic, Transparency = 0.1 })
            end
        end
        for _, d in ipairs(m:GetDescendants()) do
            if d:IsA("LuaSourceContainer") or d:IsA("Sound") then
                d:Destroy()
            elseif d:IsA("BasePart") then
                d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch, d.CastShadow = true, false, false, false, false
            end
        end
        local _, size = m:GetBoundingBox()
        pcall(function() m:ScaleTo(CLOUD_WIDTH / math.max(size.X, size.Z, 0.1)) end)
        template = m
    end
    task.spawn(prepCloud)

    local function playEmote(hum)
        local animator = hum:FindFirstChildOfClass("Animator")
        local track
        pcall(function()
            local obj = game:GetObjects("rbxassetid://" .. EMOTE_ID)[1]
            local anim = obj:IsA("Animation") and obj or obj:FindFirstChildWhichIsA("Animation", true)
            track = animator:LoadAnimation(anim)
        end)
        if not track then
            pcall(function()
                local ok, t = hum:PlayEmoteAndGetAnimTrackById(EMOTE_ID)
                if ok then track = t end
            end)
        end
        if not track then warn("cloud: emote could not be loaded") return end
        track.Priority, track.Looped = Enum.AnimationPriority.Action4, true
        track:Play(0.4)
        return track
    end

    local function fullScreen(screen)
        pcall(function() screen.ScreenInsets = Enum.ScreenInsets.None end)
        pcall(function() screen.ClipToDeviceSafeArea = false end)
    end

    local function dreamText(screen)
        local str = "it was just a dream"
        local cam = Workspace.CurrentCamera
        local w = math.min(34, math.floor(cam.ViewportSize.X * 0.92 / #str))
        local row = new("Frame", screen, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.7), Size = UDim2.fromOffset(w * #str, w * 2), ZIndex = 5 })
        local letters = {}
        for i = 1, #str do
            if abort then break end
            local ch = str:sub(i, i)
            if ch ~= " " then
                local l = new("TextLabel", row, { BackgroundTransparency = 1, Text = ch, Font = Enum.Font.Code,
                    TextSize = math.floor(w * 1.6), TextColor3 = Color3.new(1, 1, 1), TextTransparency = 1,
                    TextStrokeTransparency = 1, Size = UDim2.fromOffset(w, w * 2),
                    Position = UDim2.fromOffset((i - 1) * w, w * 1.2) })
                TweenService:Create(l, TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
                    { Position = UDim2.fromOffset((i - 1) * w, 0), TextTransparency = 0, TextStrokeTransparency = 0.6 }):Play()
                letters[#letters + 1] = l
            end
            task.wait(ch == " " and 0.4 or 0.17)
        end
        task.wait(4)
        for _, l in ipairs(letters) do
            TweenService:Create(l, TweenInfo.new(0.8), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
        end
        task.wait(0.8)
    end

    local function stopEmote(hum, track)
        if not track then return end
        local id = track.Animation and track.Animation.AnimationId
        track.Looped = false
        track:Stop(0.25)
        local animator = hum:FindFirstChildOfClass("Animator")
        if animator then
            for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
                if t.Animation and t.Animation.AnimationId == id then t:Stop(0.25) end
            end
        end
    end

    local function enterDimension()
        depth = 1
        showLevel()
        applyLook()
        clearAllGhosts()
        placeAll()
        refreshAll()
        refreshButtons()
        setTitle()
    end

    local function cutscene(hrp, char, hum)
        running, abort, busy = true, false, true
        local cam = Workspace.CurrentCamera
        local oldType, oldFov, oldAnchored = cam.CameraType, cam.FieldOfView, hrp.Anchored
        local controls, cloud, track, screen, look
        local ok, err = pcall(function()
            pcall(function() controls = require(lp.PlayerScripts.PlayerModule):GetControls() controls:Disable() end)
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.Anchored = true

            local from = depth
            local spot = safe[from]
            local fall = hrp.Position - levelOff(from)
            if from == 0 and ready and firstL0() then enterDimension() end
            local off = levelOff(depth)
            local target = spot + off
            pcall(function() lp:RequestStreamAroundAsync(target, 5) end)

            if not template then prepCloud() end
            cloud = template:Clone()
            cloud.Name = "PocketCloud"
            cloud.Parent = levelRoot
            local bcf, size = cloud:GetBoundingBox()
            local pivot = cloud:GetPivot()
            local shift = pivot.Position - bcf.Position

            local rootH = hum.HipHeight + hrp.Size.Y / 2
            local face = hrp.CFrame.Rotation
            local start = fall + off - Vector3.new(0, rootH - SINK, 0)    -- cloud top, under you
            local goal = target - Vector3.new(0, rootH - 2.5, 0)          -- cloud top, over the safe spot
            local mid = (start + goal) / 2
            mid = Vector3.new(mid.X, math.max(start.Y, goal.Y) + 30, mid.Z)

            screen = new("ScreenGui", lp.PlayerGui, { Name = "PocketDream", IgnoreGuiInset = true,
                ResetOnSpawn = false, DisplayOrder = 200 })
            fullScreen(screen)
            for _, y in ipairs({ 0, 1 }) do
                local bar = new("Frame", screen, { BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0,
                    AnchorPoint = Vector2.new(0, y), Position = UDim2.fromScale(0, y), Size = UDim2.fromScale(1, 0) })
                TweenService:Create(bar, TweenInfo.new(1, Enum.EasingStyle.Sine), { Size = UDim2.fromScale(1, 0.1) }):Play()
            end
            gui.Enabled = false
            track = playEmote(hum)

            cam.CameraType = Enum.CameraType.Scriptable
            local began = os.clock()
            local eye = cam.CFrame.Position
            local focus = eye + cam.CFrame.LookVector * (start - eye).Magnitude
            look = face.LookVector * Vector3.new(1, 0, 1)
            look = look.Magnitude > 0.1 and look.Unit or Vector3.new(0, 0, -1)
            local a0 = math.atan2(-look.Z, -look.X)
            -- shots as (angle, distance, height): behind you, wide side view, close from above
            local k0, k1, k2 = Vector3.new(a0, 16, 3), Vector3.new(a0 + 1.7, 27, 8), Vector3.new(a0 + 3.3, 8, 11)
            RunService:BindToRenderStep("PocketCloudCam", Enum.RenderPriority.Camera.Value + 5, function(dt)
                local t = os.clock() - began
                local p = math.clamp(t / LIFT_TIME, 0, 1)
                local a = p * p * (3 - 2 * p)
                local top = start:Lerp(mid, a):Lerp(mid:Lerp(goal, a), a) + Vector3.new(0, math.sin(t * 1.6) * 0.25, 0)
                cloud:PivotTo(pivot.Rotation + (top - Vector3.new(0, size.Y / 2, 0) + shift))
                hrp.CFrame = face + top + Vector3.new(0, rootH - SINK, 0)

                local shot = k0:Lerp(k1, a):Lerp(k1:Lerp(k2, a), a)
                local ang = shot.X + math.max(t - LIFT_TIME, 0) * 0.08
                local want = top + Vector3.new(math.cos(ang) * shot.Y, shot.Z, math.sin(ang) * shot.Y)
                eye = eye:Lerp(want, 1 - math.exp(-dt * 4))
                focus = focus:Lerp(top + Vector3.new(0, 0.6, 0), 1 - math.exp(-dt * 8))
                local sway = Vector3.new(math.noise(t * 0.5, 1), math.noise(t * 0.5, 2), math.noise(t * 0.5, 3)) * 0.35
                cam.CFrame = CFrame.lookAt(eye + sway, focus) * CFrame.Angles(0, 0, math.sin(t * 0.55) * math.rad(2))
                cam.FieldOfView += (70 - 22 * a - cam.FieldOfView) * (1 - math.exp(-dt * 3))
            end)

            local function wait(sec)
                local t0 = os.clock()
                while os.clock() - t0 < sec do
                    if abort or not alive or not hrp.Parent or hum.Health <= 0 then error("cloud stopped", 0) end
                    task.wait()
                end
            end
            wait(LIFT_TIME - 1.5)
            dreamText(screen)
            wait(0.5)
            RunService:UnbindFromRenderStep("PocketCloudCam")
            hrp.CFrame = face + target
            stopEmote(hum, track)

            -- glide back behind you while the cloud sinks away
            for _, bar in ipairs(screen:GetChildren()) do
                if bar:IsA("Frame") then
                    TweenService:Create(bar, TweenInfo.new(1.2), { Size = UDim2.fromScale(1, 0) }):Play()
                end
            end
            local from_, fovFrom, cloudFrom = cam.CFrame, cam.FieldOfView, cloud:GetPivot()
            local to = CFrame.lookAt(target - look * 12 + Vector3.new(0, 4, 0), target + Vector3.new(0, 1.5, 0))
            local t0 = os.clock()
            while true do
                local p = math.clamp((os.clock() - t0) / 1.3, 0, 1)
                local a = p * p * (3 - 2 * p)
                cam.CFrame = from_:Lerp(to, a)
                cam.FieldOfView = fovFrom + (oldFov - fovFrom) * a
                cloud:PivotTo(cloudFrom - Vector3.new(0, 8 * a, 0))
                for _, d in ipairs(cloud:GetDescendants()) do
                    if d:IsA("BasePart") then d.LocalTransparencyModifier = a end
                end
                if p >= 1 then break end
                task.wait()
                if abort or not alive or not hrp.Parent then error("cloud stopped", 0) end
            end
        end)

        pcall(function() RunService:UnbindFromRenderStep("PocketCloudCam") end)
        stopEmote(hum, track)
        if hrp.Parent then
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.Anchored = oldAnchored
        end
        cam.CameraType, cam.FieldOfView = oldType, oldFov
        if controls then controls:Enable() end
        if cloud then cloud:Destroy() end
        if screen then screen:Destroy() end
        gui.Enabled = true
        lastPocketPos = (depth > 0 and hrp.Parent) and hrp.Position or nil
        if depth > 0 then lastSafe = safe[depth] or safe[0] or lastSafe end
        lastToggle, lastRestoreAt = os.clock(), os.clock()
        cooldown = os.clock() + 3
        busy, running = false, false
        if not ok then warn("cloud: " .. tostring(err)) end
    end

    -- faint cutscene: cloud ride, fog, look around, faint, blinks + dream text, white, wake at the portal
    local LOOK_EMOTE, SLEEP_EMOTE = 92939480539367, 111823934839518
    local END_SOUND = 172905796
    local animIds = {}

    local function animId(id)
        if not animIds[id] then
            pcall(function()
                local obj = game:GetObjects("rbxassetid://" .. id)[1]
                local anim = obj:IsA("Animation") and obj or obj:FindFirstChildWhichIsA("Animation", true)
                animIds[id] = anim.AnimationId
            end)
        end
        return animIds[id]
    end
    task.spawn(function() animId(LOOK_EMOTE) animId(SLEEP_EMOTE) end)

    local function emote(hum, id)
        local track
        pcall(function()
            local anim = Instance.new("Animation")
            anim.AnimationId = animId(id)
            track = hum:FindFirstChildOfClass("Animator"):LoadAnimation(anim)
        end)
        if not track then
            pcall(function()
                local ok, t = hum:PlayEmoteAndGetAnimTrackById(id)
                if ok then track = t end
            end)
        end
        if not track then warn("cutscene: emote " .. id .. " could not be loaded") return end
        track.Priority = Enum.AnimationPriority.Action4
        track:Play(0.35)
        return track
    end

    local function faintScene(hrp, char, hum)
        running, abort, busy = true, false, true
        local cam = Workspace.CurrentCamera
        local oldType, oldFov, oldAnchored = cam.CameraType, cam.FieldOfView, hrp.Anchored
        local controls, screen, blur, atm, madeAtm, restoreFog, track, closing, cloud, ride
        local sounds, tweens = {}, {}
        local color
        local function shake(amp)
            local t = os.clock() * 14
            local function n(i) return math.noise(t, i) * amp end
            return CFrame.new(n(1), n(2), n(3)) * CFrame.Angles(n(4) * 0.05, n(5) * 0.05, n(6) * 0.08)
        end
        local function beat(phase)    -- lub-dub pulse, one per whole number of phase
            local x = phase % 1
            return math.exp(-(x * 9) ^ 2) + math.exp(-((1 - x) * 9) ^ 2) + 0.6 * math.exp(-((x - 0.25) * 9) ^ 2)
        end

        local function tween(obj, sec, props)
            local t = TweenService:Create(obj, TweenInfo.new(sec, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), props)
            tweens[#tweens + 1] = t
            t:Play()
        end
        local function check()
            if abort or not alive or not hrp.Parent or hum.Health <= 0 then error("cutscene stopped", 0) end
        end
        local function wait(sec)
            local t0 = os.clock()
            repeat task.wait() check() until os.clock() - t0 >= sec
        end
        -- calls fn(progress 0..1, dt) every frame and returns when done
        local function animate_(sec, fn)
            local t0, failed = os.clock(), nil
            RunService:BindToRenderStep("PocketCloudCam", Enum.RenderPriority.Camera.Value + 5, function(dt)
                local ok, e = pcall(fn, math.clamp((os.clock() - t0) / sec, 0, 1), dt)
                if not ok then failed = e end
            end)
            wait(sec)
            RunService:UnbindFromRenderStep("PocketCloudCam")
            if failed then error(failed, 0) end
        end
        local function ease(p) return p * p * (3 - 2 * p) end
        local function sound(id, volume)
            local s = new("Sound", game:GetService("SoundService"), { Name = "PocketCutsceneSound",
                SoundId = "rbxassetid://" .. id, Volume = volume })
            sounds[#sounds + 1] = s
            return s
        end
        local function hideBody(v)
            for _, d in ipairs(char:GetDescendants()) do
                if d:IsA("BasePart") or d:IsA("Decal") then d.LocalTransparencyModifier = v end
            end
        end

        local ok, err = pcall(function()
            pcall(function() controls = require(lp.PlayerScripts.PlayerModule):GetControls() controls:Disable() end)
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.Anchored = true
            gui.Enabled = false

            local chime = sound(END_SOUND, 0.8)
            screen = new("ScreenGui", lp.PlayerGui, { Name = "PocketDream", IgnoreGuiInset = true,
                ResetOnSpawn = false, DisplayOrder = 200 })
            fullScreen(screen)
            local function lid(y)
                return new("Frame", screen, { BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0,
                    AnchorPoint = Vector2.new(0, y), Position = UDim2.new(0, -200, y, y == 0 and -200 or 200),
                    Size = UDim2.new(1, 400, 0, 200), ZIndex = 2 })
            end
            local top, bottom = lid(0), lid(1)
            local white = new("Frame", screen, { BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
                BackgroundTransparency = 1, Position = UDim2.fromOffset(-200, -200), Size = UDim2.new(1, 400, 1, 400), ZIndex = 3 })

            -- 1. drag up to the last safe spot
            local from = depth
            local spot = safe[from]
            local fall = hrp.Position - levelOff(from)
            if from == 0 and ready and firstL0() then enterDimension() end
            local off = levelOff(depth)
            local start, target = fall + off, spot + off
            local face = hrp.CFrame.Rotation
            local look = face.LookVector * Vector3.new(1, 0, 1)
            look = look.Magnitude > 0.1 and look.Unit or Vector3.new(0, 0, -1)
            face = CFrame.lookAt(Vector3.zero, look)
            pcall(function() lp:RequestStreamAroundAsync(target, 5) end)

            -- fog setup (made after the level switch so it sits on top of that level's lighting)
            local saved = { Lighting.FogStart, Lighting.FogEnd, Lighting.FogColor }
            atm = Lighting:FindFirstChildOfClass("Atmosphere")
            local atmSaved
            if atm then
                atmSaved = { atm.Density, atm.Haze, atm.Color, atm.Decay }
            else
                atm, madeAtm = new("Atmosphere", Lighting, { Density = 0, Haze = 0 }), true
            end
            blur = new("BlurEffect", Lighting, { Name = "PocketDreamBlur", Size = 0 })
            color = new("ColorCorrectionEffect", Lighting, { Name = "PocketDreamColor" })
            PD.dreamFog = true
            restoreFog = function()
                for _, t in ipairs(tweens) do t:Cancel() end
                Lighting.FogStart, Lighting.FogEnd, Lighting.FogColor = saved[1], saved[2], saved[3]
                if madeAtm then
                    atm:Destroy()
                elseif atm.Parent then
                    atm.Density, atm.Haze, atm.Color, atm.Decay = atmSaved[1], atmSaved[2], atmSaved[3], atmSaved[4]
                end
                blur:Destroy()
                color:Destroy()
                PD.dreamFog = false
                restoreFog = nil
            end
            local mist = Color3.fromRGB(195, 200, 210)
            tween(atm, LIFT_TIME, { Density = 0.5, Haze = 2.5, Color = mist, Decay = mist })
            tween(Lighting, LIFT_TIME, { FogStart = 0, FogEnd = 140, FogColor = mist })

            if not template then prepCloud() end
            cloud = template:Clone()
            cloud.Name = "PocketCloud"
            cloud.Parent = levelRoot
            local bcf, size = cloud:GetBoundingBox()
            local pivot = cloud:GetPivot()
            local shift = pivot.Position - bcf.Position
            local rootH = hum.HipHeight + hrp.Size.Y / 2
            local under = Vector3.new(0, rootH - SINK, 0)
            local low, high = start - under, target - under    -- top of the cloud
            local mid = (low + high) / 2
            mid = Vector3.new(mid.X, math.max(low.Y, high.Y) + 30, mid.Z)
            cam.CameraType = Enum.CameraType.Scriptable
            local camStart = cam.CFrame
            animate_(2.6, function(p)
                local body = start + Vector3.new(0, 14 * (1 - p) ^ 2, 0)
                hrp.CFrame = CFrame.new(body) * face * CFrame.Angles(math.rad(70) * (1 - p * p), 0, math.sin(p * 4) * 0.3)
                cloud:PivotTo(pivot.Rotation + (low - Vector3.new(0, 45 * (1 - p * p * p) + size.Y / 2, 0) + shift))
                local goal = CFrame.lookAt(body - look * 9 + Vector3.new(0, 9, 0), body)
                cam.CFrame = camStart:Lerp(goal, ease(math.min(p * 2, 1))) * shake(0.25 * p)
                cam.FieldOfView = oldFov + 20 * p
            end)
            ride = playEmote(hum)
            animate_(0.5, function(p)
                local dip = Vector3.new(0, math.sin(math.pi * p) * 2.5, 0)
                cloud:PivotTo(pivot.Rotation + (low - dip - Vector3.new(0, size.Y / 2, 0) + shift))
                hrp.CFrame = face + low - dip + under
                cam.CFrame = CFrame.lookAt(low - look * 11 + Vector3.new(0, 8, 0), low - dip) * shake(1.2 * (1 - p))
                cam.FieldOfView = oldFov + 20 - 20 * p
            end)
            local eye = cam.CFrame.Position
            local focus = eye + cam.CFrame.LookVector * (start - eye).Magnitude
            local back = math.atan2(-look.Z, -look.X)
            local k0, k1, k2 = Vector3.new(back, 16, 3), Vector3.new(back + 1.7, 25, 8), Vector3.new(back + 3.3, 9, 10)
            local began = os.clock()
            animate_(LIFT_TIME, function(p, dt)
                local t = os.clock() - began
                local a = ease(p)
                local top_ = low:Lerp(mid, a):Lerp(mid:Lerp(high, a), a) + Vector3.new(0, math.sin(t * 1.6) * 0.25, 0)
                cloud:PivotTo(pivot.Rotation + (top_ - Vector3.new(0, size.Y / 2, 0) + shift))
                hrp.CFrame = face + top_ + under
                local shot = k0:Lerp(k1, a):Lerp(k1:Lerp(k2, a), a)
                local want = top_ + Vector3.new(math.cos(shot.X) * shot.Y, shot.Z, math.sin(shot.X) * shot.Y)
                eye = eye:Lerp(want, 1 - math.exp(-dt * 4))
                focus = focus:Lerp(top_ + Vector3.new(0, 0.6, 0), 1 - math.exp(-dt * 8))
                local sway = Vector3.new(math.noise(t * 0.5, 1), math.noise(t * 0.5, 2), math.noise(t * 0.5, 3)) * 0.35
                cam.CFrame = CFrame.lookAt(eye + sway, focus)
                cam.FieldOfView = oldFov - 15 * math.sin(math.pi / 2 * a)
            end)
            stopEmote(hum, ride)
            hrp.CFrame = CFrame.new(target) * face
            local cloudFrom = cloud:GetPivot()

            -- 2. look around
            hrp.CFrame = CFrame.new(target - Vector3.new(0, 1, 0)) * face    -- 1 stud lower, no floating
            track = emote(hum, LOOK_EMOTE)
            if track then track.Looped = true end
            local camFrom = cam.CFrame
            local a0 = math.atan2(-look.Z, -look.X)
            animate_(5, function(p)
                local gone = math.min(p * 5, 1)
                cloud:PivotTo(cloudFrom - Vector3.new(0, 8 * gone, 0))
                for _, d in ipairs(cloud:GetDescendants()) do
                    if d:IsA("BasePart") then d.LocalTransparencyModifier = gone end
                end
                local ang = a0 + ease(p) * 2.4
                local goal = CFrame.lookAt(target + Vector3.new(math.cos(ang) * 8, 2.5, math.sin(ang) * 8),
                    target + Vector3.new(0, 1, 0))
                local pulse = beat(p * 5 * (0.9 + 0.4 * p))
                cam.CFrame = camFrom:Lerp(goal, ease(math.min(p * 8, 1))) * shake(0.08 + 0.2 * p)
                cam.FieldOfView = oldFov - 15 + 7 * ease(p) - 4 * pulse
                color.Saturation, color.Contrast = -0.9 * p, 0.25 * p
                blur.Size = 6 * pulse * p
            end)
            if track then track:Stop(0.3) end

            -- 3. faint (1 second)
            track = emote(hum, SLEEP_EMOTE)
            camFrom = cam.CFrame
            animate_(2.5, function(p)
                cam.CFrame = camFrom * CFrame.Angles(0, 0, math.sin(p * 18) * 0.22 * p) * shake(0.3 * p)
                blur.Size = 16 * p
            end)

            -- 4. the view falls backwards while the fog closes in
            tween(atm, 4.5, { Density = 0.75, Haze = 6 })
            tween(Lighting, 4.5, { FogEnd = 30 })
            tween(blur, 4.5, { Size = 14 })
            local head = char:FindFirstChild("Head")
            local eyes = head and head.Position or target + Vector3.new(0, 1.5, 0)
            local feet = target.Y - (hum.HipHeight + hrp.Size.Y / 2)
            local stand = CFrame.lookAt(eyes, eyes + look)
            local lie = Vector3.new(eyes.X, feet + 0.8, eyes.Z) - look * 2.5
            camFrom = cam.CFrame
            animate_(4.5, function(p)
                hideBody(1)
                local a = p * p
                local goal = CFrame.new(eyes:Lerp(lie, a)) * stand.Rotation
                    * CFrame.Angles(math.rad(75) * a, 0, math.rad(9) * ease(p))
                cam.CFrame = camFrom:Lerp(goal, ease(math.min(p * 3, 1))) * shake(0.15 * (1 - p))
                cam.FieldOfView = oldFov - 10 * beat(p * 4.5 * (1.4 - 0.5 * p))
            end)
            if track then track:Stop(0.2) end

            -- 5. blinking out
            local function lids(h, sec)
                tween(top, sec, { Size = UDim2.new(1, 400, h, 200) })
                tween(bottom, sec, { Size = UDim2.new(1, 400, h, 200) })
                wait(sec)
            end
            local typed = false
            task.spawn(function()
                pcall(dreamText, screen)
                typed = true
            end)
            lids(0.5, 0.5) wait(0.6)
            lids(0, 0.8) wait(1)
            lids(0.5, 0.45) wait(0.8)
            lids(0.08, 0.9) wait(0.8)
            lids(0.5, 0.6) wait(1)
            lids(0.25, 1.1) wait(0.6)
            lids(0.5, 0.4) wait(1.2)
            lids(0.3, 0.6) wait(0.3)

            -- 6. once the text is done: sound, white out
            while not typed do task.wait() check() end
            chime:Play()
            white.BackgroundTransparency = 0
            top.Size, bottom.Size = UDim2.new(1, 400, 0, 200), UDim2.new(1, 400, 0, 200)
            wait(0.5)
            tween(chime, 1, { Volume = 0 })
            wait(1)
            chime:Stop()

            -- 7. wake up in the real map in front of your portal (all hidden behind the white)
            restoreFog()
            hideBody(0)
            if depth ~= 0 then
                depth = 0
                showLevel()
                applyLook()
                clearAllGhosts()
                placeAll()
                refreshAll()
                refreshButtons()
                setTitle()
                lastSafe = nil
            end
            local door, bestD
            local near = safe[0] or fall
            for _, P in ipairs(level0List()) do
                local d = (P.home - near).Magnitude
                if P.part and (not bestD or d < bestD) then door, bestD = P, d end
            end
            local stand2, facing = near, look
            if door then
                facing = -door.part.CFrame.LookVector
                stand2 = door.part.Position - facing * 8
                local rp = RaycastParams.new()
                rp.FilterType = Enum.RaycastFilterType.Exclude
                rp.FilterDescendantsInstances = { char, portalFolder }
                rp.RespectCanCollide = true
                local hit = Workspace:Raycast(stand2 + Vector3.new(0, 4, 0), Vector3.new(0, -40, 0), rp)
                if hit then stand2 = Vector3.new(stand2.X, hit.Position.Y + hum.HipHeight + hrp.Size.Y / 2, stand2.Z) end
            end
            pcall(function() lp:RequestStreamAroundAsync(stand2, 5) end)
            hrp.CFrame = CFrame.lookAt(stand2, stand2 + facing)
            local from_ = CFrame.lookAt(stand2 - facing * 9 + Vector3.new(0, 3.5, 0), stand2 + facing * 6)
            local to = CFrame.lookAt(stand2 - facing * 5 + Vector3.new(0, 2, 0), stand2 + facing * 8)
            cam.CFrame, cam.FieldOfView = from_, oldFov
            tween(white, 3, { BackgroundTransparency = 1 })
            wait(3.5)

            -- 8. watch the portal close
            if door and door.part and not building then
                closing = door
                startUnload(door)
                door.pauseUntil = math.huge    -- the cutscene sets the progress itself
                local t0 = os.clock()
                RunService:BindToRenderStep("PocketCloudCam", Enum.RenderPriority.Camera.Value + 5, function()
                    local k = math.clamp((os.clock() - t0) / 7, 0, 1)
                    door.display = 1 - ease(k)
                    local closed = 1 - door.display
                    cam.CFrame = from_:Lerp(to, ease(k)) * shake(0.05 + 0.5 * closed * closed)
                    cam.FieldOfView = oldFov - 18 * closed
                end)
                while door.part and os.clock() - t0 < 7 do
                    task.wait()
                    check()
                end
                wait(0.8)
                destroyPortal(door)
                scanCache, closing = nil, nil
                RunService:UnbindFromRenderStep("PocketCloudCam")
                white.BackgroundTransparency = 0.1
                tween(white, 0.8, { BackgroundTransparency = 1 })
                camFrom = cam.CFrame
                animate_(1, function(p)
                    cam.CFrame = camFrom * shake(1.5 * (1 - p) ^ 2)
                    cam.FieldOfView = oldFov - 18 * (1 - ease(p))
                end)
            end

        end)

        pcall(function() RunService:UnbindFromRenderStep("PocketCloudCam") end)
        if restoreFog then pcall(restoreFog) end
        if closing then pcall(destroyPortal, closing) end
        if cloud then cloud:Destroy() end
        stopEmote(hum, ride)
        if track then track:Stop(0.2) end
        for _, s in ipairs(sounds) do s:Destroy() end
        hideBody(0)
        if hrp.Parent then
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.Anchored = oldAnchored
        end
        cam.CameraType, cam.FieldOfView = oldType, oldFov
        if controls then controls:Enable() end
        if screen then screen:Destroy() end
        gui.Enabled = true
        lastPocketPos = (depth > 0 and hrp.Parent) and hrp.Position or nil
        if depth > 0 then lastSafe = safe[depth] or safe[0] or lastSafe end
        lastToggle, lastRestoreAt = os.clock(), os.clock()
        cooldown = os.clock() + 3
        busy, running = false, false
        if not ok then warn("cutscene: " .. tostring(err)) end
    end

    -- solid ground here and 3 studs to every side, so you don't get dropped back on a ledge
    local function solid(pos, params)
        for _, d in ipairs({ Vector3.zero, Vector3.new(3, 0, 0), Vector3.new(-3, 0, 0), Vector3.new(0, 0, 3), Vector3.new(0, 0, -3) }) do
            if not Workspace:Raycast(pos + d, Vector3.new(0, -8, 0), params) then return false end
        end
        return true
    end

    -- cutscene OFF: same outcome as faintScene (wake at the nearest portal, it closes) with no animation
    local function quickWake(hrp, char, hum)
        running, abort, busy = true, false, true
        local cam = Workspace.CurrentCamera
        local ok, err = pcall(function()
            local from = depth
            local near = safe[from] or safe[0]
            if not near then return end
            hrp.AssemblyLinearVelocity = Vector3.zero
            if depth ~= 0 then
                depth = 0
                showLevel()
                applyLook()
                clearAllGhosts()
                placeAll()
                refreshAll()
                refreshButtons()
                setTitle()
                lastSafe = nil
            end
            if from ~= 0 then near = safe[0] or near end
            local door, bestD
            for _, P in ipairs(level0List()) do
                local d = (P.home - near).Magnitude
                if P.part and (not bestD or d < bestD) then door, bestD = P, d end
            end
            local stand, facing = near, hrp.CFrame.LookVector * Vector3.new(1, 0, 1)
            facing = facing.Magnitude > 0.1 and facing.Unit or Vector3.new(0, 0, -1)
            if door then
                facing = -door.part.CFrame.LookVector
                stand = door.part.Position - facing * 8
                local rp = RaycastParams.new()
                rp.FilterType = Enum.RaycastFilterType.Exclude
                rp.FilterDescendantsInstances = { char, portalFolder }
                rp.RespectCanCollide = true
                local hit = Workspace:Raycast(stand + Vector3.new(0, 4, 0), Vector3.new(0, -40, 0), rp)
                if hit then stand = Vector3.new(stand.X, hit.Position.Y + hum.HipHeight + hrp.Size.Y / 2, stand.Z) end
            end
            pcall(function() lp:RequestStreamAroundAsync(stand, 5) end)
            hrp.CFrame = CFrame.lookAt(stand, stand + facing)
            hrp.AssemblyLinearVelocity = Vector3.zero
            if cam then cam.CFrame = CFrame.lookAt(stand - facing * 9 + Vector3.new(0, 3.5, 0), stand + facing * 6) end
            if door and door.part and not building then
                pcall(startUnload, door)
                pcall(destroyPortal, door)
                scanCache = nil
            end
        end)
        lastPocketPos = nil
        lastToggle, lastRestoreAt = os.clock(), os.clock()
        cooldown = os.clock() + 3
        busy, running = false, false
        if not ok then warn("cutscene skip: " .. tostring(err)) end
    end

    keep(RunService.Heartbeat:Connect(function()
        local hrp, char = myRoot()
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if not hrp or not hum or hum.Health <= 0 or running or busy or respawning or unloadingAll then return end
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = { char, portalFolder }
        params.RespectCanCollide = true
        if hum.FloorMaterial ~= Enum.Material.Air then
            if solid(hrp.Position, params) then safe[depth] = hrp.Position - levelOff(depth) end
            return
        end
        local spot = safe[depth]
        if spot and os.clock() > cooldown and (PD.realVel or hrp.AssemblyLinearVelocity).Y < -40
            and hrp.Position.Y < spot.Y + levelOff(depth).Y - DROP
            and not Workspace:Raycast(hrp.Position, Vector3.new(0, -400, 0), params) then
            task.spawn(not PD.cutscene and quickWake or SCENE == "cloud" and cutscene or faintScene, hrp, char, hum)
        end
    end))

    keep(lp.CharacterAdded:Connect(function()
        abort = true
        table.clear(safe)
    end))
    function PD.cloudStop()
        abort = true
        pcall(function() RunService:UnbindFromRenderStep("PocketCloudCam") end)
    end
end)()
local function cleanup()
    alive = false
    if PD.cloudStop then PD.cloudStop() end
    if PD.skyRestore then pcall(PD.skyRestore) end
    updateBackroomsSound()
    PD.updateDimSound()
    PD.applyMute()
    PD.clearDream()
    clearDimEsp()
    pcall(function() RunService:UnbindFromRenderStep("PocketPortalView") end)
    if depth > 0 then
        local _, char = myRoot()
        if char then char:PivotTo(char:GetPivot() - levelOff(depth)) end
        depth = 0
        showLevel()
        applyLook()
    end
    removeAllPortals()
    portalFolder:Destroy()
    levelRoot:Destroy()
    for _, c in ipairs(conns) do c:Disconnect() end
    gui:Destroy()
    env.__PocketCleanup = nil
end
close.Activated:Connect(cleanup)
env.__PocketCleanup = cleanup
