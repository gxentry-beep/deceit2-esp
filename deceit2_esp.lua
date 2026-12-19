-- Deceit 2 ESP | chams + tags + item esp | re-execute to unload
-- repo: https://github.com/gxentry-beep/deceit2-esp

local REPO_RAW = "https://raw.githubusercontent.com/gxentry-beep/deceit2-esp/main"
local LIB_URL  = REPO_RAW .. "/ui/ZyronX.lua"

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local UserInputService  = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui           = game:GetService("CoreGui")

local LP     = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- // kill the previous build before the new one wakes up
local previous = getgenv().DECEIT2_ESP
if type(previous) == "table" and type(previous.Unload) == "function" then
    pcall(previous.Unload)
end

local Library = loadstring(game:HttpGet(LIB_URL))()

-- // ============================================================
-- CONFIG
-- ============================================================
local CFG = {
    PlayerChams   = true,
    NameTags      = true,
    Tracers       = false,
    MedkitESP     = true,
    AmmoESP       = true,
    ItemLabels    = true,
    Fullbright    = true,
    SilentAim     = true,
    AimManip      = true,
    AimFOV        = 150,
    AimBlue       = Color3.fromRGB(60, 140, 255),
    MaxDistance   = 250,
    InnocentColor = Color3.fromRGB(255, 255, 255),
    InfectedColor = Color3.fromRGB(255, 32, 32),
    MedkitColor   = Color3.fromRGB(70, 255, 130),
    AmmoColor     = Color3.fromRGB(255, 200, 40),
    BloodColor    = Color3.fromRGB(225, 35, 50),
    GlowColor     = Color3.fromRGB(60, 255, 120),
}

-- // passive blood bag feature — always on, no toggle
local BLOOD_TAG          = "BloodBagStand"
local BLOOD_BAG_CHILD    = "blood_bag_together"   -- PickupsConfig BLOOD_STAND.OUTLINE_NEEDS
local BLOOD_HL_NAME      = "__D2ESP_BAG_HL"
local DRINK_GLOW_TIME    = 3                      -- seconds the drinker glows green
local DRINK_NEAR_RADIUS  = 15                     -- a drink happens within prompt range (~10), guard for map resets
local BLOOD_SCAN_RATE    = 0.25                   -- stand state poll, seconds

-- // ============================================================
-- FULLBRIGHT — the blackout killer. Client-side Lighting only; the
-- values are enforced every frame because the game's own lighting
-- scripts keep writing their night values. Originals are snapshotted
-- at load and put back on toggle-off / unload.
-- ============================================================
local Lighting = game:GetService("Lighting")

local FB_TARGET = {
    Brightness = 3,
    Ambient = Color3.fromRGB(225, 225, 225),
    OutdoorAmbient = Color3.fromRGB(225, 225, 225),
    FogStart = 0,
    FogEnd = 100000,
    FogColor = Color3.fromRGB(225, 225, 225),
    ClockTime = 14,
    ExposureCompensation = 0.3,
}

local lightOrig = {
    Brightness = Lighting.Brightness,
    Ambient = Lighting.Ambient,
    OutdoorAmbient = Lighting.OutdoorAmbient,
    FogStart = Lighting.FogStart,
    FogEnd = Lighting.FogEnd,
    FogColor = Lighting.FogColor,
    ClockTime = Lighting.ClockTime,
    ExposureCompensation = Lighting.ExposureCompensation,
}
local atmosOrig = nil
do
    local atm = Lighting:FindFirstChildOfClass("Atmosphere")
    if atm then
        atmosOrig = { Density = atm.Density, Haze = atm.Haze }
    end
end

local function applyFullbright()
    local L = Lighting
    if L.Brightness ~= FB_TARGET.Brightness then L.Brightness = FB_TARGET.Brightness end
    if L.Ambient ~= FB_TARGET.Ambient then L.Ambient = FB_TARGET.Ambient end
    if L.OutdoorAmbient ~= FB_TARGET.OutdoorAmbient then L.OutdoorAmbient = FB_TARGET.OutdoorAmbient end
    if L.FogStart ~= FB_TARGET.FogStart then L.FogStart = FB_TARGET.FogStart end
    if L.FogEnd ~= FB_TARGET.FogEnd then L.FogEnd = FB_TARGET.FogEnd end
    if L.FogColor ~= FB_TARGET.FogColor then L.FogColor = FB_TARGET.FogColor end
    if L.ClockTime ~= FB_TARGET.ClockTime then L.ClockTime = FB_TARGET.ClockTime end
    if L.ExposureCompensation ~= FB_TARGET.ExposureCompensation then L.ExposureCompensation = FB_TARGET.ExposureCompensation end
    local atm = L:FindFirstChildOfClass("Atmosphere")
    if atm then
        if atm.Density > 0.1 then atm.Density = 0.1 end
        if atm.Haze > 0.1 then atm.Haze = 0.1 end
    end
end

local function restoreLighting()
    local L = Lighting
    for k, v in pairs(lightOrig) do
        pcall(function() L[k] = v end)
    end
    local atm = L:FindFirstChildOfClass("Atmosphere")
    if atm and atmosOrig then
        pcall(function()
            atm.Density = atmosOrig.Density
            atm.Haze = atmosOrig.Haze
        end)
    end
end

-- // ============================================================
-- ammo hacks dropped — the server validates every shot against its
-- own magazine counter, nothing client-side moves real bullets.
-- ============================================================

local HL_NAME      = "__D2ESP_HL"
local ITEM_HL_NAME = "__D2ESP_ITEM_HL"
local ITEM_TAGS    = {
    MedkitPickup = { label = "Medkit", colorKey = "MedkitColor", toggleKey = "MedkitESP" },
    BulletsPickup = { label = "Ammo",  colorKey = "AmmoColor",   toggleKey = "AmmoESP" },
}
-- model names straight out of PickupsConfig (MEDKIT.MODEL_NAME / BULLETS.MODEL_NAME)
local ITEM_MODEL_NAME = {
    MedkitPickup = "medkit_roblox",
    BulletsPickup = "bullets_box",
}

-- // ============================================================
-- INFECTED DETECTION
-- The server sends AssignRoles(isInfected, infectedUserIds) to every client.
-- Backup signals that replicate anyway: character attribute "Transformed"
-- (monster form), player attribute "CanTransform" (infected with full bags),
-- and the game's own "InfectedHighlight" child it puts on infected teammates.
-- ============================================================
local infectedIds = {}   -- userId -> true, from AssignRoles payload

local function isInfected(plr)
    if infectedIds[plr.UserId] then return true end
    if plr:GetAttribute("CanTransform") == true then return true end
    local bags = plr:GetAttribute("BloodBags")
    if type(bags) == "number" and bags > 0 then return true end
    local char = plr.Character
    if char then
        if char:GetAttribute("Transformed") == true then return true end
        if char:FindFirstChild("InfectedHighlight") then return true end
        if char:FindFirstChild("monster_test") then return true end
    end
    return false
end

local conns = {}
local function connect(sig, fn)
    local c = sig:Connect(fn)
    table.insert(conns, c)
    return c
end

-- // incoming remote listener — read only, never fires anything
local remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
if remotes then
    local assignRoles = remotes:WaitForChild("AssignRoles", 10)
    if assignRoles then
        connect(assignRoles.OnClientEvent, function(...)
            local args = table.pack(...)
            for i = 1, args.n do
                local v = args[i]
                if type(v) == "table" then
                    local fresh = {}
                    for _, entry in ipairs(v) do
                        local uid = nil
                        if type(entry) == "number" then
                            uid = entry
                        elseif typeof(entry) == "Instance" and entry:IsA("Player") then
                            uid = entry.UserId
                        end
                        if uid then fresh[uid] = true end
                    end
                    infectedIds = fresh
                end
            end
        end)
    end
end

-- // round over — drop the carried-over infected list so it never leaks into
-- the next match's colours
local gameValuesFolder = ReplicatedStorage:FindFirstChild("GameValues")
if gameValuesFolder then
    connect(gameValuesFolder:GetAttributeChangedSignal("PhaseStage"), function()
        local stage = gameValuesFolder:GetAttribute("PhaseStage")
        if stage == nil or stage == "" then
            infectedIds = {}
        end
    end)
    connect(gameValuesFolder:GetAttributeChangedSignal("MatchActive"), function()
        if gameValuesFolder:GetAttribute("MatchActive") ~= true then
            infectedIds = {}
        end
    end)
end

-- // ============================================================
-- DRAWING HELPERS
-- ============================================================
local hasDrawing = Drawing ~= nil and Drawing.new ~= nil

local function newDraw(kind)
    if not hasDrawing then return nil end
    local ok, obj = pcall(Drawing.new, kind)
    if not ok then return nil end
    obj.Visible = false
    return obj
end

local function killDraw(obj)
    if not obj then return end
    pcall(function()
        obj.Visible = false
        obj:Destroy()
    end)
end

local function w2s(pos)
    if not Camera then return nil, false end
    local sp, onScreen = Camera:WorldToViewportPoint(pos)
    return Vector2.new(sp.X, sp.Y), onScreen
end

-- // ============================================================
-- PLAYER STATE (per-character highlight + per-player drawings)
-- ============================================================
local hlForChar = {}     -- character Model -> Highlight

local function dropCharHighlight(char)
    local hl = hlForChar[char]
    if hl then
        pcall(hl.Destroy, hl)
        hlForChar[char] = nil
    end
end

local function ensureCharHighlight(char)
    local hl = hlForChar[char]
    if hl and hl.Parent == char then return hl end
    hl = char:FindFirstChild(HL_NAME)
    if not hl then
        hl = Instance.new("Highlight")
        hl.Name = HL_NAME
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Parent = char
    end
    hlForChar[char] = hl
    return hl
end

local function dropAllCharHighlights()
    for char, hl in pairs(hlForChar) do
        pcall(hl.Destroy, hl)
        hlForChar[char] = nil
    end
end

local drawForPlayer = setmetatable({}, { __mode = "k" })

local function ensurePlayerDrawings(plr)
    local d = drawForPlayer[plr]
    if d then return d end
    d = {
        name   = newDraw("Text"),
        tracer = newDraw("Line"),
    }
    if d.name then
        d.name.Size = 14
        d.name.Center = true
        d.name.Outline = true
        d.name.OutlineColor = Color3.fromRGB(0, 0, 0)
    end
    if d.tracer then
        d.tracer.Thickness = 1
        d.tracer.Transparency = 0.35
    end
    drawForPlayer[plr] = d
    return d
end

local function dropPlayerDrawings(plr)
    local d = drawForPlayer[plr]
    if d then
        killDraw(d.name)
        killDraw(d.tracer)
        drawForPlayer[plr] = nil
    end
end

-- // ============================================================
-- ITEM STATE
-- ============================================================
local itemState = {}   -- model -> { hl, text, tag, top, center }
local anchorCache = setmetatable({}, { __mode = "k" })   -- model -> { top, center }, pickups never move
local itemFrame = 0

-- bounding box is the expensive call — once per model, cached forever
local function itemAnchor(model)
    local c = anchorCache[model]
    if c then return c.top, c.center end
    local ok, cf, size = pcall(function()
        if model:IsA("Model") then
            return model:GetBoundingBox()
        elseif model:IsA("BasePart") then
            return model.CFrame, model.Size
        end
    end)
    if ok and cf and size then
        c = { top = cf.Position + Vector3.new(0, size.Y / 2 + 1.2, 0), center = cf.Position }
        anchorCache[model] = c
        return c.top, c.center
    end
    return nil, nil
end

local function dropItem(model)
    local st = itemState[model]
    if not st then return end
    if st.hl then pcall(st.hl.Destroy, st.hl) end
    killDraw(st.text)
    itemState[model] = nil
end

local function ensureItem(model, tag)
    local st = itemState[model]
    if st and st.hl and st.hl.Parent == model then return st end
    if st then dropItem(model) end

    local hl = model:FindFirstChild(ITEM_HL_NAME)
    if not hl then
        hl = Instance.new("Highlight")
        hl.Name = ITEM_HL_NAME
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Parent = model
    end
    local top, center = itemAnchor(model)
    st = { hl = hl, text = newDraw("Text"), tag = tag, top = top, center = center, dist = math.huge }
    if st.text then
        st.text.Size = 13
        st.text.Center = true
        st.text.Outline = true
        st.text.OutlineColor = Color3.fromRGB(0, 0, 0)
    end
    itemState[model] = st
    return st
end

-- // pickups leaving the tag (consumed / delisted) — prune their visuals
for tag in pairs(ITEM_TAGS) do
    connect(CollectionService:GetInstanceRemovedSignal(tag), function(model)
        dropItem(model)
    end)
end

-- // ============================================================
-- BLOOD BAGS (passive)
-- Chams on every blood bag stand that still holds a bag. When a bag
-- disappears from a stand while a player is standing next to it, the
-- nearest player glows green for DRINK_GLOW_TIME seconds.
-- ============================================================
local bloodState = setmetatable({}, { __mode = "k" })   -- stand -> { hasBag, hl }
local greenUntil = {}                                   -- Player -> os.clock() deadline
local handsBusyUntil = {}                               -- Player -> os.clock() deadline (drinker's HandsBusy is replicated)
local standCenterCache = setmetatable({}, { __mode = "k" })

local function standCenter(stand)
    local c = standCenterCache[stand]
    if c then return c end
    local ok, cf = pcall(function() return stand:GetBoundingBox() end)
    if ok and cf then
        standCenterCache[stand] = cf.Position
        return cf.Position
    end
    return nil
end

local function dropBloodHighlight(stand)
    local st = bloodState[stand]
    if st and st.hl then
        pcall(st.hl.Destroy, st.hl)
        st.hl = nil
    end
end

local function dropAllBloodHighlights()
    for stand in pairs(bloodState) do
        dropBloodHighlight(stand)
    end
end

-- who actually drank? scoring instead of pure distance:
--   busy   — the game's replicated HandsBusy flag up (drink/payphone/place)
--   facing — torso pointed at the stand
--   still  — standing still (the drink locks the character in place)
-- one busy candidate wins outright; otherwise the drinker is whoever is
-- facing the stand while standing still. no discriminator + more than one
-- body around -> no mark at all (never guess a bystander).
local function onDrink(stand)
    local center = standCenter(stand)
    if not center then return end
    local now = os.clock()

    local cands, busyCands, faceCands = {}, {}, {}
    for _, plr in ipairs(Players:GetPlayers()) do
        local char = plr.Character
        local root = char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart or char:FindFirstChild("Torso"))
        if root then
            -- horizontal distance — the stand bbox centre sits up the pole
            local to = center - root.Position
            local flat = Vector3.new(to.X, 0, to.Z)
            local d = flat.Magnitude
            if d <= DRINK_NEAR_RADIUS then
                local look = root.CFrame.LookVector
                local lookFlat = Vector3.new(look.X, 0, look.Z)
                local facing = 0
                if d > 0.05 and lookFlat.Magnitude > 0.05 then
                    facing = lookFlat.Unit:Dot(flat.Unit)
                end
                local speed = root.AssemblyLinearVelocity.Magnitude
                local busy = (handsBusyUntil[plr] and handsBusyUntil[plr] >= now)
                    or char:GetAttribute("HandsBusy") == true
                local entry = { plr = plr, dist = d, facing = facing, speed = speed, busy = busy }
                table.insert(cands, entry)
                if busy then table.insert(busyCands, entry) end
                if not busy and facing >= 0.45 and speed <= 4 then
                    table.insert(faceCands, entry)
                end
            end
        end
    end

    local pool = nil
    if #busyCands > 0 then
        pool = busyCands
    elseif #faceCands > 0 then
        pool = faceCands
    elseif #cands == 1 then
        pool = cands
    end
    if not pool then return end

    local pick, best = nil, math.huge
    for _, c in ipairs(pool) do
        if c.dist < best then
            best = c.dist
            pick = c.plr
        end
    end
    if not pick then return end

    greenUntil[pick] = now + DRINK_GLOW_TIME
    -- only infected can drink — the drinker is marked infected from now on
    -- (stays red after the 3 s green tell, cleared at round end)
    infectedIds[pick.UserId] = true
end

local function scanBlood()
    if not Camera then return end
    local camPos = Camera.CFrame.Position
    local now = os.clock()

    -- keep a short memory of who had HandsBusy raised — the drink lives ~1-3 s
    -- and the flag can drop right as the bag vanishes
    for _, plr in ipairs(Players:GetPlayers()) do
        local char = plr.Character
        if char and char:GetAttribute("HandsBusy") == true then
            handsBusyUntil[plr] = now + 2.5
        end
    end

    local transitions = {}

    for _, stand in ipairs(CollectionService:GetTagged(BLOOD_TAG)) do
        local bag = stand:FindFirstChild(BLOOD_BAG_CHILD)
        local hasBag = bag ~= nil and #bag:GetChildren() > 0
        local st = bloodState[stand]
        if not st then
            bloodState[stand] = { hasBag = hasBag }
            st = bloodState[stand]
        else
            if st.hasBag and not hasBag then table.insert(transitions, stand) end
            st.hasBag = hasBag
        end

        if hasBag and bag then
            local center = standCenter(stand)
            local inRange = center ~= nil and (camPos - center).Magnitude <= CFG.MaxDistance
            if inRange then
                local hl = st.hl
                if not hl or hl.Parent ~= bag then
                    dropBloodHighlight(stand)
                    hl = bag:FindFirstChild(BLOOD_HL_NAME)
                    if not hl then
                        hl = Instance.new("Highlight")
                        hl.Name = BLOOD_HL_NAME
                        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                        hl.Parent = bag
                    end
                    st.hl = hl
                end
                local col = CFG.BloodColor
                st.hl.FillColor = col
                st.hl.OutlineColor = col
                st.hl.FillTransparency = 0.45
                st.hl.OutlineTransparency = 0
            else
                dropBloodHighlight(stand)
            end
        else
            dropBloodHighlight(stand)
        end
    end

    -- one or two stands losing a bag between two polls = a drink. a pile of
    -- stands flipping at once is the map resetting them (no drink involved).
    if #transitions > 0 and #transitions <= 2 then
        for _, stand in ipairs(transitions) do
            onDrink(stand)
        end
    end

    for stand in pairs(bloodState) do
        if not stand.Parent then
            dropBloodHighlight(stand)
            bloodState[stand] = nil
        end
    end
end

-- // ============================================================
-- INSTANT PROMPTS (passive)
-- E stops being a hold — HoldDuration is zeroed (client-side only) on
-- every ProximityPrompt within reach of the local player, so a tap
-- triggers at once. No remote is touched, the prompt fires natively.
-- ============================================================
local promptList = {}
local promptSeen = setmetatable({}, { __mode = "k" })

local function trackPrompt(inst)
    if inst:IsA("ProximityPrompt") and not promptSeen[inst] then
        promptSeen[inst] = true
        promptList[#promptList + 1] = inst
    end
end

for _, d in ipairs(workspace:GetDescendants()) do
    trackPrompt(d)
end
connect(workspace.DescendantAdded, trackPrompt)

local function promptPos(p)
    local par = p.Parent
    if not par then return nil end
    if par:IsA("BasePart") then return par.Position end
    if par:IsA("Attachment") then return par.WorldPosition end
    return nil
end

local function zeroPrompts()
    local root = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
    local pp = root and root.Position
    if not pp then return end
    for i = #promptList, 1, -1 do
        local p = promptList[i]
        if not p or not p.Parent then
            table.remove(promptList, i)
        else
            local pos = promptPos(p)
            if pos and (pos - pp).Magnitude <= (p.MaxActivationDistance + 2) then
                if p.HoldDuration ~= 0 then
                    p.HoldDuration = 0
                end
            end
        end
    end
end

-- // ============================================================
-- SILENT AIM + MANIPULATION
-- Deceit's shots are computed fully client-side: BlasterController
-- casts the rays, then fires Shoot:FireServer(timestamp, blaster,
-- aimCFrame, humans, { spread, parts, points }). We hook __namecall
-- and, for the player locked inside the FOV circle, rewrite the
-- claims to them: aim cframe faces them, humans/parts/points name
-- their Humanoid + hit point. Camera never moves — the shot just
-- lands on whoever is in the circle.
-- MANIPULATED = the locked target has no line of sight (wall between),
-- the bullet is bent through it. Label sits under the FOV circle.
-- ============================================================
local aimState = {
    targetPlr = nil, targetChar = nil, targetHum = nil, targetPart = nil, point = nil,
    manipulated = false, visible = false,
}
local manipulatedUntil = 0

-- shot feedback: beam from the muzzle towards the redirected point,
-- hitmark on the crosshair when a redirect is going to land
local fxBeam = newDraw("Line")
if fxBeam then
    fxBeam.Thickness = 1.6
    fxBeam.Transparency = 0.1
    fxBeam.Color = Color3.fromRGB(160, 255, 190)
end
local fxHit = newDraw("Text")
if fxHit then
    fxHit.Text = "✕"
    fxHit.Size = 26
    fxHit.Center = true
    fxHit.Outline = true
    fxHit.OutlineColor = Color3.fromRGB(0, 0, 0)
    fxHit.Color = Color3.fromRGB(255, 255, 255)
end
local beamUntil, hitUntil, beamFrom, beamTo = 0, 0, nil, nil

local aimCircle = newDraw("Circle")
if aimCircle then
    aimCircle.Thickness = 1
    aimCircle.NumSides = 64
    aimCircle.Filled = false
    aimCircle.Transparency = 0.35
    aimCircle.Color = Color3.fromRGB(255, 255, 255)
end

local aimLabel = newDraw("Text")
if aimLabel then
    aimLabel.Text = "MANIPULATED"
    aimLabel.Size = 12
    aimLabel.Center = true
    aimLabel.Outline = true
    aimLabel.OutlineColor = Color3.fromRGB(0, 0, 0)
    aimLabel.Color = Color3.fromRGB(255, 60, 60)
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local function hasLineOfSight(char, point)
    if not Camera then return true end
    rayParams.FilterDescendantsInstances = { LP.Character, char }
    local hit = workspace:Raycast(Camera.CFrame.Position, point - Camera.CFrame.Position, rayParams)
    return hit == nil
end

-- body parts in order of preference — the aim point is the first visible
-- part: head if it's exposed, otherwise any limb peeking round a wall edge
local AIM_PART_ORDER = {
    "Head", "Torso", "UpperTorso", "LowerTorso",
    "Left Arm", "Right Arm", "Left Leg", "Right Leg", "HumanoidRootPart",
}

local function pickAimTarget()
    if not Camera then return nil end
    local vp = Camera.ViewportSize
    local center = Vector2.new(vp.X / 2, vp.Y / 2)
    local best, bestDist = nil, CFG.AimFOV
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP then
            local char = plr.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            local head = char and (char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart"))
            if char and hum and head and hum.Health > 0 then
                local sp, onScreen = w2s(head.Position)
                if onScreen and sp then
                    local d = (sp - center).Magnitude
                    if d <= bestDist then
                        bestDist = d
                        best = { plr = plr, char = char, hum = hum, part = head, point = head.Position, visible = false }
                    end
                end
            end
        end
    end
    if not best then return nil end

    -- choose the aim point: head first, else the visible part nearest the
    -- crosshair — a target half-hidden behind a wall edge gets hit in
    -- whatever is actually exposed
    local visPart, visPoint, visDist = nil, nil, math.huge
    for _, pname in ipairs(AIM_PART_ORDER) do
        local part = best.char:FindFirstChild(pname)
        if part and part:IsA("BasePart") then
            if hasLineOfSight(best.char, part.Position) then
                local sp2, on2 = w2s(part.Position)
                if on2 and sp2 then
                    if pname == "Head" then
                        visPart, visPoint = part, part.Position
                        break
                    end
                    local dd = (sp2 - center).Magnitude
                    if dd < visDist then
                        visDist = dd
                        visPart, visPoint = part, part.Position
                    end
                end
            end
        end
    end
    if visPart then
        best.part = visPart
        best.point = visPoint
        best.visible = true
    end
    return best
end

local function updateAim()
    if not Camera then return end
    local target = nil
    if CFG.SilentAim then target = pickAimTarget() end

    if target then
        aimState.targetPlr = target.plr
        aimState.targetChar = target.char
        aimState.targetHum = target.hum
        aimState.targetPart = target.part
        aimState.point = target.point
        aimState.visible = target.visible
        -- no exposed part at all = fully behind cover
        aimState.manipulated = CFG.AimManip and not target.visible
    else
        aimState.targetPlr = nil
        aimState.targetChar = nil
        aimState.targetHum = nil
        aimState.targetPart = nil
        aimState.point = nil
        aimState.visible = false
        aimState.manipulated = false
    end

    local vp = Camera.ViewportSize
    local cx, cy = vp.X / 2, vp.Y / 2

    if aimCircle then
        aimCircle.Visible = CFG.SilentAim
        if CFG.SilentAim then
            aimCircle.Position = Vector2.new(cx, cy)
            aimCircle.Radius = CFG.AimFOV
        end
    end

    if aimLabel then
        local show = CFG.SilentAim and CFG.AimManip and (aimState.manipulated or os.clock() < manipulatedUntil)
        aimLabel.Visible = show
        if show then
            aimLabel.Position = Vector2.new(cx, cy + CFG.AimFOV + 10)
        end
    end

    -- shot feedback: beam towards the redirected point + crosshair hitmark
    local now = os.clock()
    if fxBeam then
        if now < beamUntil and beamFrom and beamTo then
            local s1 = w2s(beamFrom)
            local s2, on2 = w2s(beamTo)
            if s2 and on2 then
                fxBeam.From = s1 or Vector2.new(vp.X * 0.72, vp.Y * 0.8)
                fxBeam.To = s2
                fxBeam.Color = aimState.manipulated and Color3.fromRGB(255, 90, 90) or Color3.fromRGB(160, 255, 190)
                fxBeam.Visible = true
            else
                fxBeam.Visible = false
            end
        else
            fxBeam.Visible = false
        end
    end
    if fxHit then
        if now < hitUntil then
            fxHit.Position = Vector2.new(cx, cy)
            fxHit.Visible = true
        else
            fxHit.Visible = false
        end
    end

    local rt = getgenv().__deceit_aim
    if rt then
        local dbg = rt.dbg
        if not dbg then
            dbg = {}
            rt.dbg = dbg
        end
        dbg.upd = (dbg.upd or 0) + 1
        dbg.target = aimState.targetPlr and aimState.targetPlr.Name or "nil"
        dbg.manip = aimState.manipulated
    end
end

-- shoot hook v3 — state lives in getgenv(), nothing is captured as an
-- upvalue inside the C closure (v1 threw because it wasn't a C closure;
-- v2 lost its upvalues after newcclosure so oldNamecall read as nil).
-- The closure does one getgenv() lookup + identity compare per namecall
-- and passes straight through; only a FireServer on the Shoot remote
-- goes through the pcall'd rewrite.
local shootRemote = nil
do
    local blaster = ReplicatedStorage:FindFirstChild("Blaster")
    local remotes = blaster and blaster:FindFirstChild("Remotes")
    shootRemote = remotes and remotes:FindFirstChild("Shoot")
end

local function rewriteAimCall(old, self, ...)
    local args = table.pack(...)
    local dbg = getgenv().__deceit_aim and getgenv().__deceit_aim.dbg
    if dbg then
        dbg.shots = (dbg.shots or 0) + 1
        if not dbg.shapes then
            local sh = {}
            for i = 1, math.min(args.n, 6) do
                local v = args[i]
                local t = typeof(v)
                local extra = ""
                if type(v) == "table" then
                    local ks = {}
                    for k, vv in pairs(v) do
                        ks[#ks + 1] = tostring(k) .. "=" .. typeof(vv)
                    end
                    extra = "{" .. table.concat(ks, ","):sub(1, 90) .. "}"
                elseif t == "Instance" then
                    extra = "(" .. v.Name .. ")"
                elseif t == "number" then
                    extra = "=" .. tostring(v):sub(1, 10)
                end
                sh[#sh + 1] = i .. ":" .. t .. extra
            end
            dbg.shapes = table.concat(sh, " | ")
        end
    end
    local ok2, err2 = pcall(function()
        if CFG.SilentAim and aimState.targetHum and aimState.targetPart and Camera then
            local origin = Camera.CFrame.Position
            local point = aimState.point
            if aimState.manipulated then
                -- wall between shooter and target: the server re-casts the
                -- shot from the cframe we send and the camera ray dies on the
                -- wall. So stand the ray on the target's side of the wall:
                -- cast from the head outwards towards the shooter, take the
                -- first obstruction (the wall's inner face), back off 0.75
                -- studs from it, and shoot from there into the head. Line of
                -- sight from origin -> head is clear by construction.
                local toCam = origin - point
                if toCam.Magnitude > 0.05 then
                    local dirOut = toCam.Unit
                    rayParams.FilterDescendantsInstances = { LP.Character, aimState.targetChar }
                    local wall = workspace:Raycast(point, dirOut * 60, rayParams)
                    local standDist
                    if wall then
                        standDist = math.clamp(wall.Distance - 0.75, 0.4, 3.5)
                    else
                        standDist = 2
                    end
                    origin = point + dirOut * standDist
                end
            end
            args[3] = CFrame.lookAt(origin, point)
            local keys = {}
            if type(args[4]) == "table" then
                for k in pairs(args[4]) do
                    keys[#keys + 1] = k
                end
            end
            if #keys == 0 then keys = { "1" } end
            local humans = {}
            for _, k in ipairs(keys) do
                humans[k] = aimState.targetHum
            end
            args[4] = humans
            if type(args[5]) == "table" then
                local parts, points = {}, {}
                for _, k in ipairs(keys) do
                    parts[k] = aimState.targetPart
                    points[k] = aimState.point
                end
                args[5].parts = parts
                args[5].points = points
            end
            if aimState.manipulated then
                manipulatedUntil = os.clock() + 1.2
            end
            -- shot feedback: beam towards the redirected point; the
            -- crosshair hitmark only when the aim point is a visible part
            -- (that's the shot the server accepts and applies)
            local camC = Camera.CFrame
            beamFrom = camC.Position + camC.RightVector * 0.45 - camC.UpVector * 0.35 + camC.LookVector * 1.1
            beamTo = aimState.point
            beamUntil = os.clock() + 0.09
            if not aimState.manipulated then
                hitUntil = os.clock() + 0.14
            end
        end
    end)
    if not ok2 and dbg then
        dbg.lastErr = tostring(err2)
    end
    if dbg then
        dbg.rewrote = (CFG.SilentAim and aimState.targetHum ~= nil and aimState.targetPart ~= nil) and true or false
        if dbg.rewrote then
            local n = 0
            if type(args[4]) == "table" then
                for _ in pairs(args[4]) do n = n + 1 end
            end
            dbg.humKeys = n
            dbg.sentPart = aimState.targetPart and aimState.targetPart.Name
            dbg.sentPoint = tostring(aimState.point)
            dbg.sentCf = typeof(args[3])
            if typeof(args[3]) == "CFrame" then
                dbg.sentOrigin = tostring(args[3].Position)
            end
        end
    end
    return old(self, table.unpack(args, 1, args.n))
end

do
    local mt = getrawmetatable(game)
    -- always rewrite from the TRUE original namecall, never from a previous
    -- hook: chaining hooks through a replaced getgenv slot turned the old
    -- hook into a self-loop on reload and took the client's namecalls down.
    local real = getgenv().__deceit_nc_orig
    if not real then
        real = mt.__namecall
        getgenv().__deceit_nc_orig = real
    end
    getgenv().__deceit_aim = { alive = true, remote = shootRemote, old = real, rewrite = rewriteAimCall }
    setreadonly(mt, false)
    mt.__namecall = newcclosure(function(self, ...)
        local rt = getgenv().__deceit_aim
        if rt and rt.alive and rt.remote and self == rt.remote and getnamecallmethod() == "FireServer" then
            local ok, res = pcall(rt.rewrite, rt.old, self, ...)
            if ok then return res end
        end
        return rt.old(self, ...)
    end)
    setreadonly(mt, true)
end

-- // ============================================================
-- UPDATE LOOP
-- ============================================================
local unloaded = false
local itemScanAt = 0
local bloodScanAt = 0
local promptScanAt = 0

local function hidePlayerDrawings(d)
    if not d then return end
    if d.name then d.name.Visible = false end
    if d.tracer then d.tracer.Visible = false end
end

local function updatePlayers()
    if not Camera then return end
    local camPos = Camera.CFrame.Position

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP then
            local char = plr.Character
            local root = char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart or char:FindFirstChild("Torso"))

            if char and root then
                local dist = (camPos - root.Position).Magnitude
                local inRange = dist <= CFG.MaxDistance
                local infected = isInfected(plr)

                -- green drink tell — overrides the normal cham colour while it runs
                local glowUntil = greenUntil[plr]
                local glowing = glowUntil ~= nil and os.clock() < glowUntil
                if glowUntil ~= nil and not glowing then greenUntil[plr] = nil end

                -- silent aim lock — the player inside the FOV circle turns blue
                local aimed = aimState.targetPlr == plr

                local col = glowing and CFG.GlowColor
                    or (aimed and CFG.AimBlue
                    or (infected and CFG.InfectedColor or CFG.InnocentColor))

                if CFG.PlayerChams and inRange then
                    local hl = ensureCharHighlight(char)
                    hl.FillColor = col
                    hl.OutlineColor = col
                    hl.FillTransparency = (glowing or aimed) and 0.3 or (infected and 0.35 or 0.5)
                    hl.OutlineTransparency = 0
                elseif hlForChar[char] then
                    dropCharHighlight(char)
                end

                local d = drawForPlayer[plr]

                if inRange and (CFG.NameTags or CFG.Tracers) then
                    local screen, onScreen = w2s(root.Position + Vector3.new(0, 3, 0))
                    d = ensurePlayerDrawings(plr)

                    if onScreen and screen then
                        if CFG.NameTags and d.name then
                            d.name.Text = (infected and "[INF] " or "") .. plr.DisplayName
                            d.name.Color = col
                            d.name.Position = screen
                            d.name.Visible = true
                        elseif d.name then
                            d.name.Visible = false
                        end

                        if CFG.Tracers and d.tracer then
                            local vp = Camera.ViewportSize
                            d.tracer.From = Vector2.new(vp.X / 2, vp.Y)
                            d.tracer.To = Vector2.new(screen.X, screen.Y - 14)
                            d.tracer.Color = col
                            d.tracer.Visible = true
                        elseif d.tracer then
                            d.tracer.Visible = false
                        end
                    else
                        hidePlayerDrawings(d)
                    end
                else
                    hidePlayerDrawings(d)
                end
            else
                if char and hlForChar[char] then dropCharHighlight(char) end
                hidePlayerDrawings(drawForPlayer[plr])
            end
        end
    end
end

-- pickups by tag, plus the game's own MODEL_NAME match as a fallback — the
-- server does not always tag the map pickups, the game's PickupOutline does
-- the same name match for itself
local function collectPickups()
    local list = {}
    for tag in pairs(ITEM_TAGS) do
        for _, m in ipairs(CollectionService:GetTagged(tag)) do
            list[m] = tag
        end
    end
    for _, top in ipairs(workspace:GetChildren()) do
        local pk = top:FindFirstChild("Pickups")
        if pk then
            for _, d in ipairs(pk:GetDescendants()) do
                if d:IsA("Model") then
                    local tag = nil
                    for t, name in pairs(ITEM_MODEL_NAME) do
                        if d.Name == name then tag = t break end
                    end
                    if tag and not list[d] then list[d] = tag end
                end
            end
        end
    end
    return list
end

-- scan is throttled (1s): finds pickups, gates them by range, owns Highlight
-- creation/destruction. Anchors come from the cache — no GetBoundingBox churn.
local function scanItems()
    if not Camera then return end
    local camPos = Camera.CFrame.Position
    local pickups = collectPickups()

    for model, tag in pairs(pickups) do
        local spec = ITEM_TAGS[tag]
        local enabled = CFG[spec.toggleKey]
        if enabled and model.Parent then
            local st = itemState[model]
            local _, center = itemAnchor(model)
            local dist = center and (camPos - center).Magnitude or math.huge
            if dist <= CFG.MaxDistance then
                st = ensureItem(model, tag)
                if st.hl then
                    local col = CFG[spec.colorKey]
                    st.hl.FillColor = col
                    st.hl.OutlineColor = col
                    st.hl.FillTransparency = 0.6
                    st.hl.OutlineTransparency = 0
                end
            elseif st then
                dropItem(model)
            end
        elseif itemState[model] then
            dropItem(model)
        end
    end

    -- pickups that vanished/consumed — prune
    for model in pairs(itemState) do
        if not pickups[model] or not model.Parent then
            dropItem(model)
        end
    end
end

-- runs every frame: text follows the anchor smoothly, label text (distance,
-- ammo count) refreshes at ~5 Hz so we are not rebuilding strings per frame
local function animateItems()
    if not Camera then return end
    local camPos = Camera.CFrame.Position

    itemFrame = itemFrame + 1
    local refreshLabel = (itemFrame % 12) == 0

    for model, st in pairs(itemState) do
        if st.text then
            if CFG.ItemLabels and st.top then
                if refreshLabel or not st.labeled then
                    st.labeled = true
                    local spec = ITEM_TAGS[st.tag]
                    local label = spec.label
                    if st.tag == "BulletsPickup" then
                        local left = model:GetAttribute("BulletsLeft")
                        if type(left) == "number" then
                            label = label .. " x" .. tostring(left)
                        end
                    end
                    st.dist = st.center and (camPos - st.center).Magnitude or math.huge
                    st.text.Text = label .. " · " .. math.floor(st.dist) .. "m"
                    st.text.Color = CFG[spec.colorKey]
                end
                local screen, onScreen = w2s(st.top)
                if onScreen and screen then
                    st.text.Position = screen
                    st.text.Visible = true
                else
                    st.text.Visible = false
                end
            else
                st.text.Visible = false
            end
        end
    end
end

local renderConn = RunService.RenderStepped:Connect(function(dt)
    if unloaded then return end
    pcall(updateAim)
    pcall(updatePlayers)
    pcall(animateItems)
    if CFG.Fullbright then pcall(applyFullbright) end

    itemScanAt = itemScanAt + dt
    if itemScanAt >= 1 then
        itemScanAt = 0
        pcall(scanItems)
    end

    bloodScanAt = bloodScanAt + dt
    if bloodScanAt >= BLOOD_SCAN_RATE then
        bloodScanAt = 0
        pcall(scanBlood)
    end

    promptScanAt = promptScanAt + dt
    if promptScanAt >= 0.25 then
        promptScanAt = 0
        pcall(zeroPrompts)
    end
end)

-- // players who leave — prune their drawings
connect(Players.PlayerRemoving, function(plr)
    dropPlayerDrawings(plr)
end)

-- // ============================================================
-- UNLOAD
-- ============================================================
local unload

local function teardown()
    if unloaded then return end
    unloaded = true

    pcall(function() renderConn:Disconnect() end)
    for _, c in ipairs(conns) do pcall(c.Disconnect, c) end
    table.clear(conns)

    dropAllCharHighlights()
    dropAllBloodHighlights()
    table.clear(greenUntil)
    table.clear(handsBusyUntil)
    for model in pairs(itemState) do dropItem(model) end
    for plr in pairs(drawForPlayer) do dropPlayerDrawings(plr) end
    pcall(restoreLighting)
    pcall(function()
        if getgenv().__deceit_aim then
            getgenv().__deceit_aim.alive = false
            getgenv().__deceit_aim.remote = nil
        end
    end)
    killDraw(aimCircle)
    killDraw(aimLabel)
    killDraw(fxBeam)
    killDraw(fxHit)

    pcall(function()
        for _, g in ipairs(CoreGui:GetChildren()) do
            if g.Name:sub(1, 10) == "ZyronX_UI_" then g:Destroy() end
        end
    end)
    pcall(function()
        local pg = LP:FindFirstChild("PlayerGui")
        if pg then
            for _, g in ipairs(pg:GetChildren()) do
                if g.Name:sub(1, 10) == "ZyronX_UI_" then g:Destroy() end
            end
        end
    end)

    getgenv().DECEIT2_ESP = nil
end

unload = teardown

-- // ============================================================
-- UI — ZyronX library, loaded from the repo
-- ============================================================
local Window = Library:CreateWindow({
    Title = "Deceit 2 ESP",
    Subtitle = "chams · tags · items",
    SubtitleColor = Color3.fromRGB(255, 70, 70),
    SphereText = true,
    SphereWords = "D2",
})

local VisualsTab = Window:CreateTab("Visuals", true, false)
local V_Page = VisualsTab:CreatePage("ESP")

local WorldSection = V_Page:CreateSection("World")
WorldSection:AddToggle("Fullbright", CFG.Fullbright, function(state)
    CFG.Fullbright = state
    if not state then restoreLighting() end
end)

local PlayersSection = V_Page:CreateSection("Players")
PlayersSection:AddToggle("Player Chams", CFG.PlayerChams, function(state)
    CFG.PlayerChams = state
    if not state then dropAllCharHighlights() end
end)
PlayersSection:AddColorPicker("Innocent Color", CFG.InnocentColor, function(color)
    CFG.InnocentColor = color
end)
PlayersSection:AddColorPicker("Infected Color", CFG.InfectedColor, function(color)
    CFG.InfectedColor = color
end)
PlayersSection:AddToggle("Name Tags", CFG.NameTags, function(state)
    CFG.NameTags = state
end)
PlayersSection:AddToggle("Tracers", CFG.Tracers, function(state)
    CFG.Tracers = state
end)

local ItemsSection = V_Page:CreateSection("Items")
ItemsSection:AddToggle("Medkit ESP", CFG.MedkitESP, function(state)
    CFG.MedkitESP = state
end)
ItemsSection:AddColorPicker("Medkit Color", CFG.MedkitColor, function(color)
    CFG.MedkitColor = color
end)
ItemsSection:AddToggle("Ammo ESP", CFG.AmmoESP, function(state)
    CFG.AmmoESP = state
end)
ItemsSection:AddColorPicker("Ammo Color", CFG.AmmoColor, function(color)
    CFG.AmmoColor = color
end)
ItemsSection:AddToggle("Item Labels", CFG.ItemLabels, function(state)
    CFG.ItemLabels = state
end)

local RangeSection = V_Page:CreateSection("Range")
RangeSection:AddSlider("Range Limit", 50, 500, CFG.MaxDistance, function(val)
    CFG.MaxDistance = val
end)

local SettingsTab = Window:CreateTab("Settings", false, false)
local S_Page = SettingsTab:CreatePage("Session")
local SessionSection = S_Page:CreateSection("Cheat")
SessionSection:AddButton("Unload Everything", function()
    unload()
end)
SessionSection:AddCopyButton("Unload Keybind", "K", {
    Title = "Unload Keybind",
    Description = "Press K at any time to tear down every ESP feature and the UI. Re-executing the script also unloads the old build first.",
})
SessionSection:AddCopyButton("Hide UI Keybind", "RightShift", {
    Title = "Hide UI Keybind",
    Description = "Press RightShift to hide the menu. Press it again to bring it back. ESP keeps running while hidden.",
})

local AimTab = Window:CreateTab("Silent Aim", false, false)
local A_Page = AimTab:CreatePage("Aim")

local AimSection = A_Page:CreateSection("Silent Aim")
AimSection:AddToggle("Silent Aim", CFG.SilentAim, function(state)
    CFG.SilentAim = state
end)
AimSection:AddSlider("FOV", 30, 600, CFG.AimFOV, function(val)
    CFG.AimFOV = val
end)
AimSection:AddToggle("Manipulation (Walls)", CFG.AimManip, function(state)
    CFG.AimManip = state
end)
AimSection:AddColorPicker("Target Color", CFG.AimBlue, function(color)
    CFG.AimBlue = color
end)

-- // hide / show the window — the library repositions its bottom bar off
-- MainFrame.Visible on its own, so flipping the frame is the whole toggle
local uiHidden = false
local function toggleUI()
    local mainFrame = Window and Window.MainFrame
    if not mainFrame then return end
    uiHidden = not uiHidden
    mainFrame.Visible = not uiHidden
end

connect(UserInputService.InputBegan, function(input, processed)
    if processed then return end
    if input.KeyCode == Enum.KeyCode.K then
        unload()
    elseif input.KeyCode == Enum.KeyCode.RightShift then
        toggleUI()
    end
end)

getgenv().DECEIT2_ESP = { Unload = unload, ToggleUI = toggleUI, Version = "1.0", IsInfected = isInfected, IsGlowing = function(plr) local t = greenUntil[plr] return t ~= nil and os.clock() < t end }

Library:Notify({
    Title = "Deceit 2 ESP loaded",
    Description = "White = innocent, Red = infected. K unloads, RightShift hides the UI.",
    Duration = 4,
})




