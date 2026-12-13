--[[
=================================================================================
  MONSTER VISUAL & ANIMATION SUITE  v4.0  (Mobile + Full State Machine)
=================================================================================
  SỬA SO VỚI v3.0:
    1. Hỗ trợ khớp mới AnimationConstraint (nhân vật R15 đời mới) lẫn Motor6D.
    2. Sửa góc Thân/Eo/Đầu bị ngược (Bò rình, Quái thú, Gầm, Nhện...).
    3. R6 dùng đúng trục khớp (tay/chân không còn vung ngang).
    4. Không đụng HipHeight, không chỉnh weight animation của game:
       Tắt là trả lại nguyên trạng.
    5. Ngồi / leo / bơi / chết / ragdoll: tự nhường cho animation của game.
    6. Emote chồng lên chuyển động, vừa chạy vừa Gầm/Cào không trượt chân.
    7. Cảm ứng: kéo menu không còn bị ngón tay điều khiển joystick kéo theo.
    8. Chạy lại script tự gỡ bản v4 cũ, không chồng 2 bộ máy.
=================================================================================
]]

--=====================================================================
-- 1. SERVICES & DỌN BẢN CŨ
--=====================================================================
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS        = game:GetService("UserInputService")
local CoreGui    = game:GetService("CoreGui")

local LP     = Players.LocalPlayer
local GLOBAL = (getgenv and getgenv()) or _G

if type(GLOBAL.MonsterSuiteCleanup) == "function" then
    pcall(GLOBAL.MonsterSuiteCleanup)
end

local alive      = true
local coreConns  = {}   -- sống suốt script
local charConns  = {}   -- sống theo từng nhân vật

local function track(list, signal, fn)
    local c = signal:Connect(fn)
    list[#list + 1] = c
    return c
end

local function disconnectAll(list)
    for i = #list, 1, -1 do
        pcall(function() list[i]:Disconnect() end)
        list[i] = nil
    end
end

--=====================================================================
-- 2. STATE
--=====================================================================
local S = {
    moveMode   = nil,     -- "crawl" | "zombie" | "beast" | "ghost" | nil
    emoteMode  = nil,     -- "roar" | "slash" | "twitch" | "spider" | nil
    lastPreset = "beast",
    auraOn     = false,
    camFX      = true,
    speedMult  = 1.0,

    char = nil, hum = nil, hrp = nil,
    isR15     = true,
    joints    = {},       -- tên chuẩn R15 -> { inst, fix, fixInv, cur, w, rate }
    jointNum  = 0,
    jointKind = "?",
    rigDirty  = false,
    generation = 0,

    fxObjects = {},
    highlight = nil,

    -- State machine
    master = 0,           -- độ "chiếm quyền" toàn cục 0..1
    t = 0, emoteT = 0, gait = 0, moveAlpha = 0,
    airTime = 0, landTimer = 0, hitTimer = 0,
    lastHealth = 100,
    camApplied = nil,
    twitchTimer = 0, twitchBurst = 0, twitchPose = nil,
}

--=====================================================================
-- 3. RIG (Motor6D + AnimationConstraint, R15 + R6)
--=====================================================================
local R15_NAMES = {
    "Root", "Waist", "Neck",
    "LeftShoulder", "LeftElbow", "LeftWrist",
    "RightShoulder", "RightElbow", "RightWrist",
    "LeftHip", "LeftKnee", "LeftAnkle",
    "RightHip", "RightKnee", "RightAnkle",
}

-- tên khớp R6 -> tên chuẩn
local R6_MAP = {
    ["RootJoint"]      = "Root",
    ["Neck"]           = "Neck",
    ["Left Shoulder"]  = "LeftShoulder",
    ["Right Shoulder"] = "RightShoulder",
    ["Left Hip"]       = "LeftHip",
    ["Right Hip"]      = "RightHip",
}

local R15_SET = {}
for _, n in ipairs(R15_NAMES) do R15_SET[n] = true end

local BODY_PARTS = {
    Head = true, Torso = true, UpperTorso = true, LowerTorso = true,
    ["Left Arm"] = true, ["Right Arm"] = true, ["Left Leg"] = true, ["Right Leg"] = true,
    LeftHand = true, RightHand = true,
}

local function scanRig()
    local char, hum = S.char, S.hum
    if not (char and hum) then return end

    S.isR15 = (hum.RigType == Enum.HumanoidRigType.R15)

    local old, found, count, kind = S.joints, {}, 0, "?"
    for _, d in ipairs(char:GetDescendants()) do
        local isConstraint = d:IsA("AnimationConstraint")
        if isConstraint or d:IsA("Motor6D") then
            local key
            if S.isR15 then
                key = R15_SET[d.Name] and d.Name or nil
            else
                key = R6_MAP[d.Name]
            end
            -- Ưu tiên AnimationConstraint nếu cả hai cùng tồn tại
            if key and (not found[key] or isConstraint) then
                local fix = CFrame.new()
                -- Khớp R6 bị xoay trục sẵn -> cần đổi hệ trục
                if not S.isR15 then
                    pcall(function() fix = d.C0 - d.C0.Position end)
                end
                if not found[key] then count = count + 1 end
                local prev = old[key]
                found[key] = {
                    inst   = d,
                    fix    = fix,
                    fixInv = fix:Inverse(),
                    cur    = prev and prev.cur or CFrame.new(),
                    w      = prev and prev.w or 0,
                    rate   = 13,
                }
                kind = isConstraint and "AnimationConstraint" or "Motor6D"
            end
        end
    end
    S.joints, S.jointNum, S.jointKind = found, count, kind
end

--=====================================================================
-- 4. AURA
--=====================================================================
local function clearAura()
    S.highlight = nil
    for _, obj in ipairs(S.fxObjects) do
        pcall(function() obj:Destroy() end)
    end
    S.fxObjects = {}
end

local function addFx(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    S.fxObjects[#S.fxObjects + 1] = o
    return o
end

local function addHandTrail(part, yOffset)
    if not (part and part:IsA("BasePart")) then return end
    local a0 = addFx("Attachment", { Name = "MonsterTrailA0", Position = Vector3.new(0, yOffset + 0.2, 0) }, part)
    local a1 = addFx("Attachment", { Name = "MonsterTrailA1", Position = Vector3.new(0, yOffset - 0.2, 0) }, part)
    addFx("Trail", {
        Name = "MonsterHandTrail",
        Attachment0 = a0,
        Attachment1 = a1,
        Lifetime = 0.28,
        MinLength = 0.05,
        LightEmission = 0.7,
        FaceCamera = true,
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 55, 80)),
            ColorSequenceKeypoint.new(0.6, Color3.fromRGB(160, 20, 95)),
            ColorSequenceKeypoint.new(1, Color3.fromRGB(20, 5, 25)),
        }),
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.25),
            NumberSequenceKeypoint.new(1, 1),
        }),
        WidthScale = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.9),
            NumberSequenceKeypoint.new(1, 0),
        }),
    }, part)
end

local function applyAura()
    clearAura()
    local char = S.char
    if not (S.auraOn and char) then return end

    S.highlight = addFx("Highlight", {
        Name = "MonsterAura_v4",
        FillColor = Color3.fromRGB(180, 20, 45),
        FillTransparency = 0.92,
        OutlineColor = Color3.fromRGB(255, 55, 85),
        OutlineTransparency = 0.15,
        DepthMode = Enum.HighlightDepthMode.Occluded,
    }, char)

    if S.isR15 then
        addHandTrail(char:FindFirstChild("LeftHand"), 0)
        addHandTrail(char:FindFirstChild("RightHand"), 0)
    else
        addHandTrail(char:FindFirstChild("Left Arm"), -0.8)
        addHandTrail(char:FindFirstChild("Right Arm"), -0.8)
    end

    local head = char:FindFirstChild("Head")
    if head and head:IsA("BasePart") then
        addFx("PointLight", {
            Name = "MonsterGlow_v4",
            Color = Color3.fromRGB(255, 45, 70),
            Brightness = 1.4,
            Range = 7.5,
        }, head)
    end

    if S.hrp then
        addFx("ParticleEmitter", {
            Name = "MonsterSparks_v4",
            Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 70, 95)),
                ColorSequenceKeypoint.new(1, Color3.fromRGB(140, 20, 180)),
            }),
            Size = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.14),
                NumberSequenceKeypoint.new(0.5, 0.08),
                NumberSequenceKeypoint.new(1, 0),
            }),
            Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.15),
                NumberSequenceKeypoint.new(1, 1),
            }),
            LightEmission = 0.85,
            Lifetime = NumberRange.new(0.6, 1.1),
            Rate = 18,
            Speed = NumberRange.new(1.2, 2.8),
            SpreadAngle = Vector2.new(180, 180),
        }, S.hrp)
    end
end

--=====================================================================
-- 5. POSE LIBRARY
--    Quy ước (hệ trục thân R15), đơn vị độ:
--      Thân/Eo/Đầu : X âm = cúi ra trước, X dương = ngửa ra sau
--      Tay/Đùi     : X dương = đưa ra trước
--      Cẳng tay    : X dương = gập khuỷu   |  Cẳng chân: X âm = gập gối
--      Z           : âm = sang trái, dương = sang phải
--=====================================================================
local function rad(x, y, z)
    return CFrame.Angles(math.rad(x or 0), math.rad(y or 0), math.rad(z or 0))
end

local function lifted(y, x, ry, z)
    return CFrame.new(0, y, 0) * rad(x, ry, z)
end

local FAST, MED = 20, 13

-- Trả về: pose (tên khớp -> CFrame), rate, camOffset
local Stance = {}

function Stance.crawl(c)
    local sw, cw = math.sin(S.gait) * c.m, math.cos(S.gait) * c.m
    local br = math.sin(c.t * 2.8)
    if not S.isR15 then
        -- R6 không gập được khuỷu/gối: chống tay thẳng, duỗi chân ra sau
        return {
            Root          = lifted(-1.8 + br * 0.03, -74, 0, sw * 5),
            Neck          = rad(62 + br * 3, -sw * 10, 0),
            LeftShoulder  = rad(101 + sw * 22, 0, -10),
            RightShoulder = rad(101 - sw * 22, 0, 10),
            LeftHip       = rad(12 - sw * 22, 0, -8),
            RightHip      = rad(12 + sw * 22, 0, 8),
        }, MED, Vector3.new(0, -1.8, 0)
    end
    return {
        Root          = lifted((-0.72 + br * 0.03) * c.k, -74, 0, sw * 6),
        Waist         = rad(-8 + br * 3, sw * 12, 0),
        Neck          = rad(66 + br * 3, -sw * 10, 0),
        LeftShoulder  = rad(95 + sw * 28, 0, -16),
        RightShoulder = rad(95 - sw * 28, 0, 16),
        LeftElbow     = rad(14 + math.max(0, -cw) * 30, 0, 0),
        RightElbow    = rad(14 + math.max(0, cw) * 30, 0, 0),
        LeftWrist     = rad(55, 0, 0),
        RightWrist    = rad(55, 0, 0),
        LeftHip       = rad(128 - sw * 26, 0, -14),
        RightHip      = rad(128 + sw * 26, 0, 14),
        LeftKnee      = rad(-106 - math.max(0, -cw) * 20, 0, 0),
        RightKnee     = rad(-106 - math.max(0, cw) * 20, 0, 0),
        LeftAnkle     = rad(40, 0, 0),
        RightAnkle    = rad(40, 0, 0),
    }, MED, Vector3.new(0, -1.3 * c.k, 0)
end

function Stance.zombie(c)
    local sw, cw = math.sin(S.gait) * c.m, math.cos(S.gait) * c.m
    local sway = math.sin(c.t * 2.1)
    local jerk = (math.sin(c.t * 5.7) > 0.92) and 14 or 0
    return {
        Root          = rad(-6 - c.m * 6, 0, cw * 7 + sway * 3),
        Waist         = rad(-12 + sway * 3, sw * 10, -cw * 5 + 4),
        Neck          = rad(-6, -14 + jerk, 26 + sway * 5),
        LeftShoulder  = rad(106 + sw * 10, 0, -8),
        RightShoulder = rad(94 - sw * 8, 0, 12),
        LeftElbow     = rad(14, 0, 0),
        RightElbow    = rad(24, 0, 0),
        LeftWrist     = rad(-30, 0, 0),
        RightWrist    = rad(-35, 0, 0),
        LeftHip       = rad(6 + c.m * 6 + sw * 36, 0, -4),
        RightHip      = rad(6 - sw * 20, 0, 6),
        LeftKnee      = rad(-6 - math.max(0, cw) * 42, 0, 0),
        RightKnee     = rad(-10 - math.max(0, -cw) * 16, 0, 0),
    }, MED, Vector3.zero
end

function Stance.beast(c)
    local sw, cw = math.sin(S.gait) * c.m, math.cos(S.gait) * c.m
    local br = math.sin(c.t * 3.4)
    local lean = 20 + 18 * c.m
    return {
        Root          = lifted(((S.isR15 and -0.3 or -0.05) + math.abs(cw) * 0.1) * c.k, -lean, 0, sw * 5),
        Waist         = rad(-18 - br * 3, sw * 16, 0),
        Neck          = rad(30 + 16 * c.m + br * 3, -sw * 10, 0),
        LeftShoulder  = rad(55 - sw * 50, 0, -26),
        RightShoulder = rad(55 + sw * 50, 0, 26),
        LeftElbow     = rad(55 + math.max(0, sw) * 22, 0, 0),
        RightElbow    = rad(55 + math.max(0, -sw) * 22, 0, 0),
        LeftWrist     = rad(-30, 0, 0),
        RightWrist    = rad(-30, 0, 0),
        LeftHip       = rad(lean + 26 + sw * 46, 0, -10),
        RightHip      = rad(lean + 26 - sw * 46, 0, 10),
        LeftKnee      = rad(-54 - math.max(0, -cw) * 36, 0, 0),
        RightKnee     = rad(-54 - math.max(0, cw) * 36, 0, 0),
        LeftAnkle     = rad(26, 0, 0),
        RightAnkle    = rad(26, 0, 0),
    }, MED, Vector3.new(0, -0.3 * c.k, 0)
end

function Stance.ghost(c)
    local w1, w2 = math.sin(c.t * 2.2), math.cos(c.t * 1.5)
    local lean = 6 + 24 * c.m
    local float = (0.9 + w1 * 0.22) * c.k
    return {
        Root          = lifted(float, -lean, 0, w1 * 5),
        Waist         = rad(-8 - w2 * 4, 0, -w1 * 3),
        Neck          = rad(-18 + 30 * c.m + w1 * 5, w2 * 14, w1 * 8),
        LeftShoulder  = rad(14 + w1 * 12 - c.m * 30, 0, -20 - c.m * 10),
        RightShoulder = rad(14 - w1 * 12 - c.m * 30, 0, 20 + c.m * 10),
        LeftElbow     = rad(22 + w2 * 8, 0, 0),
        RightElbow    = rad(22 - w2 * 8, 0, 0),
        LeftWrist     = rad(-18, 0, 0),
        RightWrist    = rad(-18, 0, 0),
        LeftHip       = rad(6 - c.m * 14 + w1 * 7, 0, -4),
        RightHip      = rad(6 - c.m * 14 - w1 * 7, 0, 4),
        LeftKnee      = rad(-22, 0, 0),
        RightKnee     = rad(-22, 0, 0),
        LeftAnkle     = rad(-30, 0, 0),
        RightAnkle    = rad(-30, 0, 0),
    }, MED, Vector3.new(0, float, 0)
end

-- Emote: chỉ thêm khớp chân khi đang đứng yên (c.still),
-- để lúc chạy animation chân của game vẫn hoạt động.
local Emote = {}

function Emote.roar(c)
    local cycle = S.emoteT % 2.4
    local p, rate, cam = {}, MED, Vector3.zero
    if cycle < 0.32 then
        local a = cycle / 0.32
        p.Waist         = rad(-24 * a, 0, 0)
        p.Neck          = rad(-22 * a, 0, 0)
        p.LeftShoulder  = rad(30 * a, 0, -15 * a)
        p.RightShoulder = rad(30 * a, 0, 15 * a)
        p.LeftElbow     = rad(70 * a, 0, 0)
        p.RightElbow    = rad(70 * a, 0, 0)
        if c.still then
            p.Root     = lifted(-0.25 * a * c.k, -10 * a, 0, 0)
            p.LeftHip  = rad(36 * a, 0, -6)
            p.RightHip = rad(36 * a, 0, 6)
            p.LeftKnee  = rad(-52 * a, 0, 0)
            p.RightKnee = rad(-52 * a, 0, 0)
        end
    elseif cycle < 1.85 then
        local shake = math.sin(c.t * 36) * 5.5
        rate = FAST
        cam = Vector3.new(math.sin(c.t * 42) * 0.12, math.cos(c.t * 38) * 0.12, 0)
        p.Waist         = rad(16 + math.sin(c.t * 14) * 4, 0, 0)
        p.Neck          = rad(32 + shake, math.cos(c.t * 25) * 7, 0)
        p.LeftShoulder  = rad(-12, -15, -76 + shake)
        p.RightShoulder = rad(-12, 15, 76 - shake)
        p.LeftElbow     = rad(42, 0, 0)
        p.RightElbow    = rad(42, 0, 0)
        p.LeftWrist     = rad(-20, 0, -15)
        p.RightWrist    = rad(-20, 0, 15)
        if c.still then
            p.Root      = rad(8, 0, shake * 0.3)
            p.LeftHip   = rad(-2, 0, -12)
            p.RightHip  = rad(-2, 0, 12)
            p.LeftKnee  = rad(-12, 0, 0)
            p.RightKnee = rad(-12, 0, 0)
        end
    else
        local pant = math.sin(c.t * 8) * 6
        p.Waist         = rad(-16 - pant, 0, 0)
        p.Neck          = rad(10 + pant * 0.6, 0, 0)
        p.LeftShoulder  = rad(10, 0, -24)
        p.RightShoulder = rad(10, 0, 24)
        p.LeftElbow     = rad(20, 0, 0)
        p.RightElbow    = rad(20, 0, 0)
    end
    return p, rate, cam
end

function Emote.slash(c)
    local w = c.t * 9.5
    local s1, s2 = math.sin(w), math.sin(w + math.pi)
    local p = {
        Waist         = rad(-16, s1 * 32, 0),
        Neck          = rad(14, -s1 * 20, 0),
        RightShoulder = rad(88 + s1 * 66, -28, 24 - s1 * 30),
        RightElbow    = rad(48 + s1 * 28, 0, 0),
        RightWrist    = rad(-25 + math.cos(w) * 24, 0, 0),
        LeftShoulder  = rad(88 + s2 * 66, 28, -24 + s2 * 30),
        LeftElbow     = rad(48 + s2 * 28, 0, 0),
        LeftWrist     = rad(-25 + math.cos(w + math.pi) * 24, 0, 0),
    }
    if c.still then
        p.Root      = lifted(-0.15 * c.k, -8, s1 * 12, 0)
        p.LeftHip   = rad(34, 0, -8)
        p.RightHip  = rad(-6, 0, 8)
        p.LeftKnee  = rad(-36, 0, 0)
        p.RightKnee = rad(-14, 0, 0)
    end
    return p, FAST, Vector3.zero
end

function Emote.twitch(c)
    S.twitchBurst = (S.twitchBurst + c.dt) % 0.85
    local inBurst = S.twitchBurst < 0.48
    if inBurst then
        S.twitchTimer = S.twitchTimer - c.dt
        if S.twitchTimer <= 0 or not S.twitchPose then
            S.twitchTimer = 0.05 + math.random() * 0.06
            S.twitchPose = {
                nx = math.random(-36, 36), ny = math.random(-50, 50), nz = math.random(-42, 42),
                wx = math.random(-26, 22), wz = math.random(-22, 22),
                la = math.random(-20, 125), ra = math.random(-20, 125),
                lz = math.random(-48, 8),   rz = math.random(-8, 48),
            }
        end
    else
        S.twitchPose = { nx = -18, ny = -14, nz = 22, wx = -12, wz = -6, la = 35, ra = 25, lz = -14, rz = 14 }
    end
    local q = S.twitchPose
    return {
        Waist         = rad(q.wx, 0, q.wz),
        Neck          = rad(q.nx, q.ny, q.nz),
        LeftShoulder  = rad(q.la, 0, q.lz),
        RightShoulder = rad(q.ra, 0, q.rz),
        LeftElbow     = rad(55, 0, 0),
        RightElbow    = rad(55, 0, 0),
    }, inBurst and 32 or 8, Vector3.zero
end

-- Nhện: uốn ngửa, chống tay ra sau, có nhịp bò khi di chuyển
function Emote.spider(c)
    local sw, cw = math.sin(S.gait) * c.m, math.cos(S.gait) * c.m
    local sway = math.sin(c.t * 4.2) * 10
    if not S.isR15 then
        return {
            Root          = lifted(-1.8, 74, 0, sway * 0.3),
            Neck          = rad(-62, sway * 1.4, 0),
            LeftShoulder  = rad(-101 + sw * 22, 0, -12),
            RightShoulder = rad(-101 - sw * 22, 0, 12),
            LeftHip       = rad(-12 - sw * 22, 0, -12),
            RightHip      = rad(-12 + sw * 22, 0, 12),
        }, MED, Vector3.new(0, -1.8, 0)
    end
    return {
        Root          = lifted(-0.6 * c.k, 74, 0, sway * 0.3),
        Waist         = rad(20, 0, 0),
        Neck          = rad(-62, sway * 1.4, math.cos(c.t * 4.2) * 10),
        LeftShoulder  = rad(-108 + sw * 26, 0, -22),
        RightShoulder = rad(-108 - sw * 26, 0, 22),
        LeftElbow     = rad(14 + math.max(0, cw) * 28, 0, 0),
        RightElbow    = rad(14 + math.max(0, -cw) * 28, 0, 0),
        LeftWrist     = rad(-50, 0, 0),
        RightWrist    = rad(-50, 0, 0),
        LeftHip       = rad(-6 - sw * 24, 0, -22),
        RightHip      = rad(-6 + sw * 24, 0, 22),
        LeftKnee      = rad(-92 - math.max(0, -cw) * 20, 0, 0),
        RightKnee     = rad(-92 - math.max(0, cw) * 20, 0, 0),
        LeftAnkle     = rad(30, 0, 0),
        RightAnkle    = rad(30, 0, 0),
    }, MED, Vector3.new(0, -1.3 * c.k, 0)
end

local function poseAir(rising)
    if rising then
        return {
            Root          = rad(-12, 0, 0),
            Waist         = rad(-10, 0, 0),
            Neck          = rad(16, 0, 0),
            LeftShoulder  = rad(138, 0, -28),
            RightShoulder = rad(138, 0, 28),
            LeftElbow     = rad(25, 0, 0),
            RightElbow    = rad(25, 0, 0),
            LeftHip       = rad(60, 0, -10),
            RightHip      = rad(24, 0, 10),
            LeftKnee      = rad(-78, 0, 0),
            RightKnee     = rad(-30, 0, 0),
        }, FAST
    end
    return {
        Root          = rad(-6, 0, 0),
        Waist         = rad(-8, 0, 0),
        Neck          = rad(-12, 0, 0),
        LeftShoulder  = rad(70, 0, -55),
        RightShoulder = rad(70, 0, 55),
        LeftElbow     = rad(35, 0, 0),
        RightElbow    = rad(35, 0, 0),
        LeftHip       = rad(30, 0, -12),
        RightHip      = rad(30, 0, 12),
        LeftKnee      = rad(-46, 0, 0),
        RightKnee     = rad(-46, 0, 0),
    }, MED
end

local function poseLand(a, k)
    return {
        Root          = lifted(-0.55 * a * k, -16 * a, 0, 0),
        Waist         = rad(-22 * a, 0, 0),
        Neck          = rad(20 * a, 0, 0),
        LeftShoulder  = rad(38 * a, 0, -35 * a),
        RightShoulder = rad(38 * a, 0, 35 * a),
        LeftHip       = rad(66 * a, 0, -10 * a),
        RightHip      = rad(66 * a, 0, 10 * a),
        LeftKnee      = rad(-92 * a, 0, 0),
        RightKnee     = rad(-92 * a, 0, 0),
        LeftAnkle     = rad(30 * a, 0, 0),
        RightAnkle    = rad(30 * a, 0, 0),
    }
end

-- Giật mình: lớp CỘNG THÊM lên mọi dáng
local function poseHit(a)
    return {
        Root          = rad(8 * a, 10 * a, 0),
        Waist         = rad(18 * a, -14 * a, 8 * a),
        Neck          = rad(20 * a, 16 * a, 0),
        LeftShoulder  = rad(18 * a, 0, -30 * a),
        RightShoulder = rad(18 * a, 0, 30 * a),
    }
end

-- R6 không có eo/khuỷu/gối -> gộp vào khớp cha
local function toR6(p)
    local waist = p.Waist and p.Waist.Rotation or CFrame.new()
    local out = { Root = p.Root }
    if p.Neck then out.Neck = waist * p.Neck end
    for _, side in ipairs({ "Left", "Right" }) do
        local sh, el = p[side .. "Shoulder"], p[side .. "Elbow"]
        local hip, knee = p[side .. "Hip"], p[side .. "Knee"]
        if sh then
            out[side .. "Shoulder"] = waist * sh * (el and CFrame.new():Lerp(el, 0.4) or CFrame.new())
        end
        if hip then
            out[side .. "Hip"] = hip * (knee and CFrame.new():Lerp(knee, 0.4) or CFrame.new())
        end
    end
    return out
end

--=====================================================================
-- 6. ENGINE
--=====================================================================
local function dampAlpha(rate, dt)
    return 1 - math.exp(-rate * dt)
end

-- Các trạng thái phải nhường cho animation của game
local PASS_STATES = {}
for _, n in ipairs({ "Seated", "Climbing", "Swimming", "Dead", "Physics",
                     "Ragdoll", "FallingDown", "GettingUp", "PlatformStanding" }) do
    PASS_STATES[Enum.HumanoidStateType[n]] = true
end

local function setCamera(target, dt)
    local hum = S.hum
    if not hum then return end
    local old = S.camApplied or Vector3.zero
    local new = old:Lerp(target, dampAlpha(12, dt))
    if new.Magnitude < 0.002 and target.Magnitude == 0 then new = Vector3.zero end
    if (new - old).Magnitude > 0 then
        -- Cộng thêm, không ghi đè CameraOffset của game (shift-lock...)
        hum.CameraOffset = hum.CameraOffset - old + new
    end
    S.camApplied = new
end

local function resetCamera()
    local old = S.camApplied
    if old and S.hum then
        pcall(function() S.hum.CameraOffset = S.hum.CameraOffset - old end)
    end
    S.camApplied = nil
end

-- Trước khi Animator tính: xoá phần mình đã ghi, để "base" là animation thật
local function preAnimation()
    for _, j in pairs(S.joints) do
        if j.dirty then
            j.dirty = false
            pcall(function() j.inst.Transform = CFrame.new() end)
        end
    end
end

local function step(dt)
    local hum, hrp = S.hum, S.hrp
    if not (hum and hum.Parent and hrp and hrp.Parent) then return end
    dt = math.min(dt, 0.05)

    if S.rigDirty then
        S.rigDirty = false
        scanRig()
        if S.auraOn then applyAura() end
    end

    if S.hitTimer > 0 then S.hitTimer = math.max(0, S.hitTimer - dt) end
    if S.landTimer > 0 then S.landTimer = math.max(0, S.landTimer - dt) end

    local hl = S.highlight
    if hl and hl.Parent then
        local hit = S.hitTimer > 0
        hl.OutlineColor = hit and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(255, 55, 85)
        hl.FillTransparency = hit and 0.72 or 0.92
    end

    local active = (S.moveMode or S.emoteMode) ~= nil
    local state  = hum:GetState()
    local passed = hum.Health <= 0 or hum.Sit or PASS_STATES[state] == true
    local drive  = active and not passed

    -- Trạng thái trên không (tính cả khi đang tắt để không bị "đáp đất" giả)
    local vel = hrp.AssemblyLinearVelocity
    local airborne = not passed and (state == Enum.HumanoidStateType.Jumping
        or state == Enum.HumanoidStateType.Freefall
        or hum.FloorMaterial == Enum.Material.Air)
    if airborne then
        S.airTime = S.airTime + dt
    else
        if S.airTime > 0.25 and not passed then S.landTimer = 0.24 end
        S.airTime = 0
    end

    S.master = S.master + ((drive and 1 or 0) - S.master) * dampAlpha(14, dt)

    local pose, rate, camTarget = {}, MED, Vector3.zero
    local sdt = dt * S.speedMult

    if drive then
        S.t = S.t + sdt
        S.emoteT = S.emoteT + sdt

        local speed = Vector3.new(vel.X, 0, vel.Z).Magnitude
        local moving = hum.MoveDirection.Magnitude > 0.06 and speed > 1.2
        local goal = moving and math.clamp(speed / 16, 0.35, 1.4) or 0
        S.moveAlpha = S.moveAlpha + (goal - S.moveAlpha) * dampAlpha(11, dt)

        -- Pha bước chân được cộng dồn -> đổi tốc độ không bị giật
        local freq = (S.emoteMode == "spider" and 7.0)
            or (S.moveMode == "crawl" and 7.8)
            or (S.moveMode == "zombie" and 6.2) or 9.0
        S.gait = (S.gait + sdt * freq * math.max(1, S.moveAlpha)) % (math.pi * 2)

        local k = 1
        if S.isR15 then k = math.clamp(hum.HipHeight / 2, 0.5, 2) end

        local c = {
            t = S.t, dt = sdt, k = k,
            m = math.clamp(S.moveAlpha, 0, 1),
            still = not moving and not airborne,
        }

        if S.emoteMode then
            pose, rate, camTarget = Emote[S.emoteMode](c)
        elseif airborne and S.airTime > 0.08 and S.moveMode ~= "ghost" then
            pose, rate = poseAir(vel.Y > 1.5)
        elseif S.landTimer > 0 and S.moveMode ~= "ghost" then
            pose, rate = poseLand(math.sin((S.landTimer / 0.24) * math.pi), k), FAST
        else
            pose, rate, camTarget = Stance[S.moveMode](c)
        end

        if not S.isR15 then pose = toR6(pose) end
    end

    local hitAmp = 0
    if S.hitTimer > 0 and drive then
        hitAmp = math.sin((S.hitTimer / 0.28) * math.pi)
    end
    local hitPose = nil
    if hitAmp > 0 then
        hitPose = poseHit(hitAmp)
        if not S.isR15 then hitPose = toR6(hitPose) end
        if S.camFX then
            camTarget = camTarget + Vector3.new((math.random() - 0.5) * 0.6 * hitAmp, 0, 0)
        end
    end

    setCamera((S.camFX and drive) and camTarget or Vector3.zero, dt)

    if not active and S.master < 0.002 then
        S.master = 0
        for _, j in pairs(S.joints) do j.w, j.cur = 0, CFrame.new() end
        return
    end

    local wAlpha = dampAlpha(14, dt)
    for name, j in pairs(S.joints) do
        local inst = j.inst
        local base = inst.Transform
        local target = pose[name]

        if target then
            if j.w < 0.01 then j.cur = j.fix * base * j.fixInv end
            j.cur = j.cur:Lerp(target, dampAlpha(rate, dt))
            j.w = j.w + (1 - j.w) * wAlpha
        elseif drive then
            j.w = j.w * (1 - wAlpha) -- khớp không dùng: trả dần cho game
        end

        local weight = j.w * S.master
        local extra = hitPose and hitPose[name]
        if weight > 0.001 or extra then
            local out = base:Lerp(j.fixInv * j.cur * j.fix, weight)
            if extra then out = out * (j.fixInv * extra * j.fix) end
            inst.Transform = out
            j.dirty = true
        end
    end
end

--=====================================================================
-- 7. GẮN NHÂN VẬT
--=====================================================================
local function unbindChar()
    S.generation = S.generation + 1
    disconnectAll(charConns)
    preAnimation()
    resetCamera()
    clearAura()
    S.char, S.hum, S.hrp = nil, nil, nil
    S.joints, S.jointNum, S.jointKind = {}, 0, "?"
end

local UI = { open = false, buttons = {}, refresh = function() end }

local function bindChar(char)
    unbindChar()
    local gen = S.generation
    local hum = char:WaitForChild("Humanoid", 10)
    local hrp = char:WaitForChild("HumanoidRootPart", 10)
    -- Đã respawn lần nữa trong lúc chờ -> bỏ
    if not alive or gen ~= S.generation or not (hum and hrp) then return end

    S.char, S.hum, S.hrp = char, hum, hrp
    S.lastHealth = hum.Health
    S.master, S.moveAlpha, S.airTime = 0, 0, 0
    S.landTimer, S.hitTimer = 0, 0

    scanRig()
    applyAura()

    local function onTreeChange(d)
        if d:IsA("Motor6D") or d:IsA("AnimationConstraint")
            or (d:IsA("BasePart") and BODY_PARTS[d.Name]) then
            S.rigDirty = true
        end
    end
    track(charConns, char.DescendantAdded, onTreeChange)
    track(charConns, char.DescendantRemoving, onTreeChange)

    track(charConns, hum:GetPropertyChangedSignal("Health"), function()
        local cur = hum.Health
        if cur < S.lastHealth and cur > 0 then S.hitTimer = 0.28 end
        S.lastHealth = cur
    end)
    UI.refresh()
end

--=====================================================================
-- 8. ĐIỀU KHIỂN
--=====================================================================
local function toggleMove(mode)
    if S.emoteMode then
        -- Đang emote: bấm dáng nào thì chuyển sang dáng đó (không tắt nhầm)
        S.emoteMode = nil
        S.moveMode = mode
    elseif S.moveMode == mode then
        S.moveMode = nil
    else
        S.moveMode = mode
    end
    if S.moveMode then S.lastPreset = S.moveMode end
end

local function toggleEmote(mode)
    if S.emoteMode == mode then
        S.emoteMode = nil
    else
        S.emoteMode = mode
        S.emoteT, S.twitchBurst, S.twitchPose = 0, 0, nil
    end
end

local function isAnyOn()
    return S.moveMode ~= nil or S.emoteMode ~= nil or S.auraOn
end

local function stopAll()
    S.moveMode, S.emoteMode = nil, nil
    S.auraOn = false
    S.hitTimer, S.landTimer = 0, 0
    clearAura()
end

local function quickToggle()
    if isAnyOn() then
        stopAll()
    else
        S.moveMode = S.lastPreset
        S.auraOn = true
        applyAura()
    end
end

--=====================================================================
-- 9. MOBILE UI
--=====================================================================
local COLORS = {
    bg      = Color3.fromRGB(15, 13, 19),
    row     = Color3.fromRGB(32, 28, 40),
    rowOn   = Color3.fromRGB(150, 32, 52),
    accent  = Color3.fromRGB(245, 72, 95),
    text    = Color3.fromRGB(244, 240, 244),
    subtext = Color3.fromRGB(172, 158, 168),
}

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end

local function corner(obj, r)
    mk("UICorner", { CornerRadius = UDim.new(0, r) }, obj)
end

local function mountGui(gui)
    local candidates = {}
    if type(gethui) == "function" then
        local ok, h = pcall(gethui)
        if ok and h then candidates[#candidates + 1] = h end
    end
    candidates[#candidates + 1] = CoreGui
    candidates[#candidates + 1] = LP:FindFirstChildOfClass("PlayerGui") or LP:WaitForChild("PlayerGui", 5)

    for _, parent in ipairs(candidates) do
        local ok = pcall(function()
            local old = parent:FindFirstChild(gui.Name)
            if old then old:Destroy() end
            gui.Parent = parent
        end)
        if ok and gui.Parent == parent then return true end
    end
    return false
end

local function clampToScreen(frame)
    local vp = UI.gui.AbsoluteSize
    if vp.X <= 0 or vp.Y <= 0 then return end
    local sz, p = frame.Size, frame.Position
    frame.Position = UDim2.fromOffset(
        math.clamp(p.X.Offset, 0, math.max(0, vp.X - sz.X.Offset)),
        math.clamp(p.Y.Offset, 0, math.max(0, vp.Y - sz.Y.Offset))
    )
end

-- Một bộ kéo-thả duy nhất, bám đúng ngón tay đã chạm
local drag = nil

local function attachDrag(frame, handle, onTap)
    track(coreConns, handle.InputBegan, function(input)
        -- Lượt kéo cũ bị mất sự kiện kết thúc thì bỏ, tránh kẹt menu
        if drag then
            local st = drag.input.UserInputState
            if st ~= Enum.UserInputState.End and st ~= Enum.UserInputState.Cancel then return end
        end
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            drag = {
                frame = frame, input = input, onTap = onTap,
                from = input.Position, start = frame.Position, moved = 0,
            }
        end
    end)
end

local function initDragEvents()
    track(coreConns, UIS.InputChanged, function(input)
        if not drag then return end
        local mine
        if drag.input.UserInputType == Enum.UserInputType.Touch then
            mine = (input == drag.input)
        else
            mine = (input.UserInputType == Enum.UserInputType.MouseMovement)
        end
        if not mine then return end

        local d = input.Position - drag.from
        drag.moved = math.max(drag.moved, d.Magnitude)
        if drag.moved > 10 then
            drag.frame.Position = UDim2.fromOffset(
                drag.start.X.Offset + d.X, drag.start.Y.Offset + d.Y)
        end
    end)

    track(coreConns, UIS.InputEnded, function(input)
        if not drag then return end
        local mine = (input == drag.input)
            or (drag.input.UserInputType == Enum.UserInputType.MouseButton1
                and input.UserInputType == Enum.UserInputType.MouseButton1)
        if not mine then return end

        local done = drag
        drag = nil
        clampToScreen(done.frame)
        if done.moved <= 10 and done.onTap then
            done.onTap()
            UI.refresh()
        end
    end)
end

local function buildUI()
    local gui = mk("ScreenGui", {
        Name = "MonsterAnimUI_v4",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 9998,
    })
    if not mountGui(gui) then
        warn("[MonsterSuite] Không tạo được UI")
        return
    end
    UI.gui = gui

    local dock = mk("Frame", {
        Name = "ActivationDock",
        Size = UDim2.fromOffset(162, 46),
        Position = UDim2.fromOffset(18, 72),
        BackgroundColor3 = COLORS.bg,
        BackgroundTransparency = 0.06,
        BorderSizePixel = 0,
        Active = true,
    }, gui)
    corner(dock, 23)
    mk("UIStroke", { Color = COLORS.accent, Transparency = 0.25, Thickness = 1.6 }, dock)

    local function dockBtn(text, x, w, textColor, bg)
        local b = mk("TextButton", {
            Size = UDim2.fromOffset(w, 36),
            Position = UDim2.fromOffset(x, 5),
            BackgroundColor3 = bg,
            BorderSizePixel = 0,
            Font = Enum.Font.GothamBold,
            Text = text,
            TextSize = 11,
            TextColor3 = textColor,
            AutoButtonColor = false,
        }, dock)
        corner(b, 18)
        return b
    end

    local btnMenu  = dockBtn("MENU", 5, 52, COLORS.accent, COLORS.row)
    local btnQuick = dockBtn("BẬT", 61, 62, COLORS.text, COLORS.row)
    local btnStop  = dockBtn("X", 127, 30, Color3.fromRGB(255, 160, 170), Color3.fromRGB(58, 24, 32))

    local W, MAX_H = 232, 372
    local panel = mk("Frame", {
        Name = "MonsterPanel",
        Size = UDim2.fromOffset(W, MAX_H),
        Position = UDim2.fromOffset(18, 124),
        BackgroundColor3 = COLORS.bg,
        BackgroundTransparency = 0.05,
        BorderSizePixel = 0,
        Visible = false,
        Active = true,
    }, gui)
    corner(panel, 12)
    mk("UIStroke", { Color = COLORS.accent, Transparency = 0.3, Thickness = 1.4 }, panel)

    local title = mk("TextLabel", {
        Size = UDim2.fromOffset(185, 26),
        Position = UDim2.fromOffset(12, 3),
        BackgroundTransparency = 1,
        Font = Enum.Font.GothamBold,
        Text = "MONSTER  VISUAL  v4.0",
        TextSize = 12,
        TextColor3 = COLORS.accent,
        TextXAlignment = Enum.TextXAlignment.Left,
        Active = true,
    }, panel)
    attachDrag(panel, title, nil)

    local closeBtn = mk("TextButton", {
        Size = UDim2.fromOffset(26, 20),
        Position = UDim2.fromOffset(W - 32, 6),
        BackgroundColor3 = COLORS.row,
        BorderSizePixel = 0,
        Font = Enum.Font.GothamBold,
        Text = "–",
        TextSize = 16,
        TextColor3 = COLORS.text,
    }, panel)
    corner(closeBtn, 5)

    local scroll = mk("ScrollingFrame", {
        Size = UDim2.fromOffset(W - 12, MAX_H - 36),
        Position = UDim2.fromOffset(6, 30),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = COLORS.accent,
        CanvasSize = UDim2.fromOffset(0, 342),
    }, panel)

    local function secLabel(text, y)
        mk("TextLabel", {
            Size = UDim2.fromOffset(W - 24, 14),
            Position = UDim2.fromOffset(4, y),
            BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold,
            Text = text,
            TextSize = 10,
            TextColor3 = COLORS.subtext,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, scroll)
    end

    local function btn(text, x, y, w, h, cb)
        local b = mk("TextButton", {
            Size = UDim2.fromOffset(w, h),
            Position = UDim2.fromOffset(x, y),
            BackgroundColor3 = COLORS.row,
            BorderSizePixel = 0,
            Font = Enum.Font.Gotham,
            Text = text,
            TextSize = 11,
            TextColor3 = COLORS.text,
            AutoButtonColor = true,
        }, scroll)
        corner(b, 6)
        track(coreConns, b.Activated, function()
            cb()
            UI.refresh()
        end)
        return b
    end

    local B = UI.buttons

    secLabel("CHUYỂN ĐỘNG (CHẠY/NHẢY/RƠI/ĐÁP)", 2)
    B.crawl  = btn("1 · Bò rình (Crawl)",    4,  20, 102, 30, function() toggleMove("crawl") end)
    B.zombie = btn("2 · Thây ma (Zombie)", 112,  20, 102, 30, function() toggleMove("zombie") end)
    B.beast  = btn("3 · Quái thú (Beast)",   4,  56, 102, 30, function() toggleMove("beast") end)
    B.ghost  = btn("4 · Bóng ma (Ghost)",  112,  56, 102, 30, function() toggleMove("ghost") end)

    secLabel("HÀNH ĐỘNG / EMOTE", 94)
    B.roar   = btn("Gầm rú (Roar)",      4, 112, 102, 30, function() toggleEmote("roar") end)
    B.slash  = btn("Cào xé (Slash)",   112, 112, 102, 30, function() toggleEmote("slash") end)
    B.twitch = btn("Co giật (Twitch)",   4, 148, 102, 30, function() toggleEmote("twitch") end)
    B.spider = btn("Dáng nhện (Bend)", 112, 148, 102, 30, function() toggleEmote("spider") end)

    secLabel("HIỆU ỨNG HÌNH ẢNH & TỐC ĐỘ", 186)
    B.aura = btn("", 4, 204, 210, 28, function()
        S.auraOn = not S.auraOn
        applyAura()
    end)
    B.cam = btn("", 4, 238, 210, 26, function()
        S.camFX = not S.camFX
    end)
    btn("Tốc độ −", 4, 270, 66, 26, function()
        S.speedMult = math.max(0.4, math.floor((S.speedMult - 0.2) * 10 + 0.5) / 10)
    end)
    B.spdLbl = btn("1.0x", 76, 270, 66, 26, function()
        S.speedMult = 1.0
    end)
    btn("Tốc độ +", 148, 270, 66, 26, function()
        S.speedMult = math.min(3.0, math.floor((S.speedMult + 0.2) * 10 + 0.5) / 10)
    end)

    B.info = mk("TextLabel", {
        Size = UDim2.fromOffset(210, 34),
        Position = UDim2.fromOffset(4, 304),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        TextSize = 10,
        TextColor3 = COLORS.subtext,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextWrapped = true,
        Text = "Rig: Đang kiểm tra...",
    }, scroll)

    -- Chiều cao bảng co theo màn hình; hết chỗ bên dưới thì đặt sang bên phải
    local function layoutPanel()
        local vp = gui.AbsoluteSize
        if vp.X <= 0 or vp.Y <= 0 then return end
        local h = math.min(MAX_H, math.max(160, vp.Y - 16))
        panel.Size = UDim2.fromOffset(W, h)
        scroll.Size = UDim2.fromOffset(W - 12, h - 36)
        local dx, dy = dock.Position.X.Offset, dock.Position.Y.Offset
        if dy + 52 + h <= vp.Y then
            panel.Position = UDim2.fromOffset(dx, dy + 52)
        else
            local x = dx + 170
            if x + W > vp.X then x = dx - W - 8 end
            panel.Position = UDim2.fromOffset(x, dy)
        end
        clampToScreen(panel)
    end

    function UI.setOpen(open)
        UI.open = open
        if open then layoutPanel() end
        panel.Visible = open
    end

    function UI.refresh()
        local function paint(b, on)
            b.BackgroundColor3 = on and COLORS.rowOn or COLORS.row
        end
        paint(btnMenu, UI.open)
        paint(btnQuick, isAnyOn())
        btnQuick.Text = isAnyOn() and "ĐANG BẬT" or "BẬT"

        for _, m in ipairs({ "crawl", "zombie", "beast", "ghost" }) do
            paint(B[m], S.moveMode == m)
        end
        for _, e in ipairs({ "roar", "slash", "twitch", "spider" }) do
            paint(B[e], S.emoteMode == e)
        end

        B.aura.Text = "AURA (Viền + Vệt tay + Hạt): " .. (S.auraOn and "ON" or "OFF")
        paint(B.aura, S.auraOn)
        B.cam.Text = "Rung / Góc nhìn (Gầm/Đáp/Bò): " .. (S.camFX and "ON" or "OFF")
        paint(B.cam, S.camFX)
        B.spdLbl.Text = string.format("%.1fx", S.speedMult)

        if S.jointNum > 0 then
            B.info.Text = string.format("Rig: %s | %d khớp %s",
                S.isR15 and "R15" or "R6", S.jointNum, S.jointKind)
        else
            B.info.Text = "CHƯA TÌM THẤY KHỚP nhân vật (game dùng rig riêng?)"
        end
    end

    attachDrag(dock, btnMenu, function() UI.setOpen(not UI.open) end)
    attachDrag(dock, btnQuick, quickToggle)
    attachDrag(dock, btnStop, stopAll)

    track(coreConns, closeBtn.Activated, function()
        UI.setOpen(false)
        UI.refresh()
    end)

    -- Xoay màn hình / đổi kích thước
    track(coreConns, gui:GetPropertyChangedSignal("AbsoluteSize"), function()
        clampToScreen(dock)
        if UI.open then layoutPanel() end
    end)

    initDragEvents()
end

--=====================================================================
-- 10. KEYBINDS & BOOT
--=====================================================================
local KEYS = {
    [Enum.KeyCode.One]   = function() toggleMove("crawl") end,
    [Enum.KeyCode.Two]   = function() toggleMove("zombie") end,
    [Enum.KeyCode.Three] = function() toggleMove("beast") end,
    [Enum.KeyCode.Four]  = function() toggleMove("ghost") end,
    [Enum.KeyCode.R]     = stopAll,
    [Enum.KeyCode.RightShift] = function()
        if UI.setOpen then UI.setOpen(not UI.open) end
    end,
}

track(coreConns, UIS.InputBegan, function(input, processed)
    if processed or UIS:GetFocusedTextBox() then return end
    local fn = KEYS[input.KeyCode]
    if fn then
        fn()
        UI.refresh()
    end
end)

GLOBAL.MonsterSuiteCleanup = function()
    alive = false
    stopAll()
    unbindChar()
    disconnectAll(coreConns)
    if UI.gui then pcall(function() UI.gui:Destroy() end) end
    GLOBAL.MonsterSuiteCleanup = nil
end

buildUI()
UI.refresh()

track(coreConns, RunService.PreAnimation, preAnimation)
track(coreConns, RunService.PreSimulation, step)

track(coreConns, LP.CharacterAdded, function(char)
    task.wait(0.35)
    if alive and LP.Character == char then bindChar(char) end
end)
track(coreConns, LP.CharacterRemoving, unbindChar)

if LP.Character then task.spawn(bindChar, LP.Character) end
