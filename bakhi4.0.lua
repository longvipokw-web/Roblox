--[[
=================================================================================
  MONSTER VISUAL & ANIMATION SUITE  v5.0   (Mobile + PC)
=================================================================================
  • 11 dáng di chuyển, 18 hành động
  • Animation riêng cho: đứng, đi, chạy, nhảy, rơi, đáp nhẹ, đáp mạnh, bơi,
    leo, ngồi, dùng đồ, bị đánh, nghiêng người khi cua, đầu nhìn theo camera
  • 12 hiệu ứng + 7 bảng màu
  • Camera góc nhìn 1 / góc nhìn 3 tùy chỉnh
  • R15 (Motor6D + AnimationConstraint), R6, rig đổi tên khớp
  Mọi thứ chạy phía người chơi: người khác KHÔNG thấy dáng và hiệu ứng.

  Phím PC: RightShift mở menu (phím số 1-9 và R: bật trong tab CÀI ĐẶT)
=================================================================================
]]

--=====================================================================
-- 1. SERVICES & DỌN BẢN CŨ
--=====================================================================
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS        = game:GetService("UserInputService")
local CoreGui    = game:GetService("CoreGui")
local Workspace  = game:GetService("Workspace")
local Http       = game:GetService("HttpService")

local LP     = Players.LocalPlayer
local GLOBAL = (getgenv and getgenv()) or _G

if type(GLOBAL.MonsterSuiteCleanup) == "function" then
    pcall(GLOBAL.MonsterSuiteCleanup)
end

local alive     = true
local coreConns = {}
local charConns = {}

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
-- 2. CẤU HÌNH (được lưu) & TRẠNG THÁI
--=====================================================================
local CFG = {
    -- animation
    speed = 1.0, react = true, stateAnims = true, lean = true, look = true,
    jumpFlip = false, toolSwing = true, toolFriendly = true, keys = false,
    -- hiệu ứng
    theme = 1, quality = 2,
    fx = {
        outline = true, trails = true, sparks = true, wings = false, halo = false,
        horns = false, orbs = false, circle = false, ghosts = true, dust = true,
        shock = true, wind = true,
    },
    -- camera
    dist = 12, shoulder = 0, height = 0, fov = 0, fpBody = true, fpFollow = true,
    fpForward = 0.8, shake = true, sprintFov = false, forceCam = false,
    -- UI
    scale = 1.0,
}

local SAVE_FILE = "MonsterSuite_v5.json"

local function mergeInto(dst, src)
    for k, v in pairs(src) do
        if type(dst[k]) == "table" and type(v) == "table" then
            mergeInto(dst[k], v)
        elseif dst[k] ~= nil and type(v) == type(dst[k]) then
            dst[k] = v
        end
    end
end

local function loadConfig()
    if not (isfile and readfile) then return end
    pcall(function()
        if isfile(SAVE_FILE) then mergeInto(CFG, Http:JSONDecode(readfile(SAVE_FILE))) end
    end)
end

local function saveConfig()
    if not writefile then return end
    pcall(function() writefile(SAVE_FILE, Http:JSONEncode(CFG)) end)
end

loadConfig()

local S = {
    stance = nil, action = nil, lastStance = "beast", fxOn = false,
    camMode = "game",        -- "game" | "first" | "third"

    char = nil, hum = nil, hrp = nil,
    isR15 = true, joints = {}, jointNum = 0, jointKind = "?",
    rigDirty = false, generation = 0, tool = nil,

    master = 0, addW = 0,
    t = 0, actionT = 0, gait = 0, climbPhase = 0, moveAlpha = 0, stillTime = 0,
    airTime = 0, fallSpeed = 0, landTimer = 0, heavyTimer = 0, hitTimer = 0,
    flipTimer = 0, swingTimer = 0, swingSide = 1,
    roll = 0, pitch = 0, lastLook = nil, lastFwd = 0,
    twitchTimer = 0, twitchBurst = 0, twitchPose = nil,
    lastHealth = 100, moveState = "Đứng", watchdog = 0, uiDirty = false,
    camApplied = nil, shakeAmp = 0, actionCam = nil,
    viewOff = false, isFirst = false, jumped = false, rescan = false,
}

--=====================================================================
-- 3. TOÁN
--=====================================================================
local sin, cos, abs, max, min, floor, pi = math.sin, math.cos, math.abs, math.max, math.min, math.floor, math.pi

local function clamp(v, a, b) return v < a and a or (v > b and b or v) end

local function rad(x, y, z)
    return CFrame.Angles(math.rad(x or 0), math.rad(y or 0), math.rad(z or 0))
end

local function lifted(y, x, ry, z)
    return CFrame.new(0, y, 0) * rad(x, ry, z)
end

local function damp(rate, dt) return 1 - math.exp(-rate * dt) end

--=====================================================================
-- 4. RIG
--=====================================================================
local R15_NAMES = {
    "Root", "Waist", "Neck",
    "LeftShoulder", "LeftElbow", "LeftWrist",
    "RightShoulder", "RightElbow", "RightWrist",
    "LeftHip", "LeftKnee", "LeftAnkle",
    "RightHip", "RightKnee", "RightAnkle",
}
local R15_SET = {}
for _, n in ipairs(R15_NAMES) do R15_SET[n] = true end

local R6_MAP = {
    ["RootJoint"] = "Root", ["Neck"] = "Neck",
    ["Left Shoulder"] = "LeftShoulder", ["Right Shoulder"] = "RightShoulder",
    ["Left Hip"] = "LeftHip", ["Right Hip"] = "RightHip",
}

-- Dự phòng cho game đổi tên khớp: nhận theo tên phần thân mà khớp điều khiển
local PART_MAP_R15 = {
    LowerTorso = "Root", UpperTorso = "Waist", Head = "Neck",
    LeftUpperArm = "LeftShoulder", LeftLowerArm = "LeftElbow", LeftHand = "LeftWrist",
    RightUpperArm = "RightShoulder", RightLowerArm = "RightElbow", RightHand = "RightWrist",
    LeftUpperLeg = "LeftHip", LeftLowerLeg = "LeftKnee", LeftFoot = "LeftAnkle",
    RightUpperLeg = "RightHip", RightLowerLeg = "RightKnee", RightFoot = "RightAnkle",
}
local PART_MAP_R6 = {
    Torso = "Root", Head = "Neck",
    ["Left Arm"] = "LeftShoulder", ["Right Arm"] = "RightShoulder",
    ["Left Leg"] = "LeftHip", ["Right Leg"] = "RightHip",
}

local BODY_PARTS = { Torso = true, ["Left Arm"] = true, ["Right Arm"] = true,
                     ["Left Leg"] = true, ["Right Leg"] = true }
for name in pairs(PART_MAP_R15) do BODY_PARTS[name] = true end

local function childPartName(joint, isConstraint)
    local ok, name = pcall(function()
        if isConstraint then return joint.Attachment1.Parent.Name end
        return joint.Part1.Name
    end)
    return ok and name or nil
end

local function scanRig()
    local char, hum = S.char, S.hum
    if not (char and hum) then return end
    S.isR15 = (hum.RigType == Enum.HumanoidRigType.R15)

    local old, found, count, kind = S.joints, {}, 0, "?"
    local byName = {}
    for _, d in ipairs(char:GetDescendants()) do
        local isConstraint = d:IsA("AnimationConstraint")
        if isConstraint or d:IsA("Motor6D") then
            local key
            if S.isR15 then key = R15_SET[d.Name] and d.Name or nil
            else key = R6_MAP[d.Name] end
            local exact = key ~= nil
            if not key then
                local part = childPartName(d, isConstraint)
                key = part and (S.isR15 and PART_MAP_R15 or PART_MAP_R6)[part]
            end
            -- ưu tiên: đúng tên > AnimationConstraint > còn lại
            local score = (exact and 2 or 0) + (isConstraint and 1 or 0)
            if key and (not found[key] or score > byName[key]) then
                local fix = CFrame.new()
                if not S.isR15 then pcall(function() fix = d.C0 - d.C0.Position end) end
                if not found[key] then count = count + 1 end
                byName[key] = score
                local prev = old[key]
                found[key] = {
                    inst = d, fix = fix, fixInv = fix:Inverse(),
                    cur = prev and prev.cur or CFrame.new(), w = prev and prev.w or 0,
                }
                kind = isConstraint and "AnimationConstraint" or "Motor6D"
            end
        end
    end
    S.joints, S.jointNum, S.jointKind = found, count, kind
end

--=====================================================================
-- 5. THƯ VIỆN DÁNG
--    Đơn vị độ, hệ trục thân R15:
--      Thân/Eo/Đầu : X âm = cúi ra trước, X dương = ngửa ra sau
--      Tay/Đùi     : X dương = đưa ra trước
--      Cẳng tay    : X dương = gập khuỷu   |  Cẳng chân: X âm = gập gối
--      Z           : âm = sang trái, dương = sang phải
--    Viết tắt: LS/RS vai, LE/RE khuỷu, LW/RW cổ tay,
--              LH/RH hông, LK/RK gối, LA/RA cổ chân
--=====================================================================
local ALIAS = {
    LS = "LeftShoulder", LE = "LeftElbow", LW = "LeftWrist",
    RS = "RightShoulder", RE = "RightElbow", RW = "RightWrist",
    LH = "LeftHip", LK = "LeftKnee", LA = "LeftAnkle",
    RH = "RightHip", RK = "RightKnee", RA = "RightAnkle",
}

local function expand(p)
    local out = {}
    for k, v in pairs(p) do out[ALIAS[k] or k] = v end
    return out
end

-- Tư thế đối xứng: gương trái -> phải
local function both(p, shoulder, elbow, hip, knee)
    if shoulder then
        p.LS = rad(shoulder[1], shoulder[2], -(shoulder[3] or 0))
        p.RS = rad(shoulder[1], -(shoulder[2] or 0), shoulder[3])
    end
    if elbow then p.LE, p.RE = rad(elbow), rad(elbow) end
    if hip then
        p.LH = rad(hip[1], 0, -(hip[2] or 0))
        p.RH = rad(hip[1], 0, hip[2])
    end
    if knee then p.LK, p.RK = rad(knee), rad(knee) end
    return p
end

local function swing(c) return sin(S.gait) * c.m, cos(S.gait) * c.m end

------------------------------ DÁNG DI CHUYỂN ------------------------------
local STANCES = {}
local STANCE_BY_ID = {}

local function stance(id, label, freq, opts)
    opts.id, opts.label, opts.freq = id, label, freq
    STANCES[#STANCES + 1] = opts
    STANCE_BY_ID[id] = opts
end

stance("natural", "Tự nhiên+", 9, {
    pose = function() return {} end,
})

stance("crawl", "Bò rình", 7.8, {
    pose = function(c)
        local sw, cw = swing(c)
        local br = sin(c.t * 2.8)
        if not c.r15 then
            return {
                Root = lifted(-1.8 + br * 0.03, -74, 0, sw * 5),
                Neck = rad(62 + br * 3, -sw * 10, 0),
                LS = rad(101 + sw * 22, 0, -10), RS = rad(101 - sw * 22, 0, 10),
                LH = rad(12 - sw * 22, 0, -8), RH = rad(12 + sw * 22, 0, 8),
            }, Vector3.new(0, -1.8, 0)
        end
        return {
            Root = lifted((-0.72 + br * 0.03) * c.k, -74, 0, sw * 6),
            Waist = rad(-8 + br * 3, sw * 12, 0),
            Neck = rad(66 + br * 3, -sw * 10, 0),
            LS = rad(95 + sw * 28, 0, -16), RS = rad(95 - sw * 28, 0, 16),
            LE = rad(14 + max(0, -cw) * 30), RE = rad(14 + max(0, cw) * 30),
            LW = rad(55), RW = rad(55),
            LH = rad(128 - sw * 26, 0, -14), RH = rad(128 + sw * 26, 0, 14),
            LK = rad(-106 - max(0, -cw) * 20), RK = rad(-106 - max(0, cw) * 20),
            LA = rad(40), RA = rad(40),
        }, Vector3.new(0, -1.3 * c.k, 0)
    end,
})

stance("zombie", "Thây ma", 6.2, {
    pose = function(c)
        local sw, cw = swing(c)
        local sway = sin(c.t * 2.1)
        local jerk = (sin(c.t * 5.7) > 0.92) and 14 or 0
        return {
            Root = rad(-6 - c.m * 6, 0, cw * 8 + sway * 3),
            Waist = rad(-12 + sway * 3, sw * 10, -cw * 6 + 5),
            Neck = rad(-8, -14 + jerk, 28 + sway * 5),
            LS = rad(106 + sw * 10, 0, -8), RS = rad(92 - sw * 8, 0, 12),
            LE = rad(14), RE = rad(24), LW = rad(-35), RW = rad(-40),
            LH = rad(6 + c.m * 6 + sw * 36, 0, -4), RH = rad(6 - sw * 20, 0, 7),
            LK = rad(-6 - max(0, cw) * 42), RK = rad(-10 - max(0, -cw) * 16),
        }
    end,
})

stance("beast", "Quái thú", 9, {
    pose = function(c)
        local sw, cw = swing(c)
        local br = sin(c.t * 3.4)
        local lean = 20 + 18 * c.m
        return {
            Root = lifted(((c.r15 and -0.3 or -0.05) + abs(cw) * 0.14) * c.k, -lean, 0, sw * 6),
            Waist = rad(-18 - br * 4, sw * 18, 0),
            Neck = rad(30 + 16 * c.m + br * 3, -sw * 10, 0),
            LS = rad(55 - sw * 55, 0, -28), RS = rad(55 + sw * 55, 0, 28),
            LE = rad(55 + max(0, sw) * 25), RE = rad(55 + max(0, -sw) * 25),
            LW = rad(-30), RW = rad(-30),
            LH = rad(lean + 26 + sw * 50, 0, -10), RH = rad(lean + 26 - sw * 50, 0, 10),
            LK = rad(-54 - max(0, -cw) * 40), RK = rad(-54 - max(0, cw) * 40),
            LA = rad(26), RA = rad(26),
        }, Vector3.new(0, -0.3 * c.k, 0)
    end,
})

stance("ghost", "Bóng ma", 9, {
    float = true,
    pose = function(c)
        local w1, w2 = sin(c.t * 2.2), cos(c.t * 1.5)
        local y = (0.9 + w1 * 0.25) * c.k
        return {
            Root = lifted(y, -6 - 24 * c.m, 0, w1 * 6),
            Waist = rad(-8 - w2 * 4, 0, -w1 * 3),
            Neck = rad(-18 + 30 * c.m + w1 * 5, w2 * 16, w1 * 10),
            LS = rad(14 + w1 * 14 - c.m * 34, 0, -24 - c.m * 12),
            RS = rad(14 - w1 * 14 - c.m * 34, 0, 24 + c.m * 12),
            LE = rad(22 + w2 * 10), RE = rad(22 - w2 * 10), LW = rad(-18), RW = rad(-18),
            LH = rad(6 - c.m * 14 + w1 * 8, 0, -4), RH = rad(6 - c.m * 14 - w1 * 8, 0, 4),
            LK = rad(-22), RK = rad(-30), LA = rad(-30), RA = rad(-30),
        }, Vector3.new(0, y, 0)
    end,
})

stance("ninja", "Ninja", 13, {
    pose = function(c)
        local sw, cw = swing(c)
        local br = sin(c.t * 2.4)
        if c.m > 0.12 then -- chạy kiểu ninja: người đổ, hai tay duỗi ra sau
            return {
                Root = lifted((-0.3 + abs(cw) * 0.14) * c.k, -34, 0, sw * 3),
                Waist = rad(-16, sw * 10, 0), Neck = rad(44, 0, 0),
                LS = rad(-44 + sw * 5, 0, -18), RS = rad(-44 - sw * 5, 0, 18),
                LE = rad(8), RE = rad(8),
                LH = rad(50 + sw * 62, 0, -4), RH = rad(50 - sw * 62, 0, 4),
                LK = rad(-46 - max(0, -cw) * 70), RK = rad(-46 - max(0, cw) * 70),
            }
        end
        return { -- đứng: thủ ấn trước ngực, hơi hạ người
            Root = lifted((-0.28 + br * 0.02) * c.k, -8, -14, 0),
            Waist = rad(-6, 8, 0), Neck = rad(8, 8, 0),
            LS = rad(48 + br * 2, 0, 18), RS = rad(48 + br * 2, 0, -18),
            LE = rad(92), RE = rad(92),
            LH = rad(34, 0, -12), RH = rad(2, 0, 14),
            LK = rad(-46), RK = rad(-30), LA = rad(16), RA = rad(22),
        }
    end,
})

stance("hero", "Siêu nhân bay", 6, {
    float = true,
    pose = function(c)
        local w = sin(c.t * 2)
        local y = (1.1 + w * 0.18) * c.k
        local m = clamp(c.m * 1.4, 0, 1)
        local p = {
            Root = lifted(y, -76 * m, 0, sin(c.t * 1.3) * 3),
            Waist = rad(8 - 4 * m, 0, 0),
            Neck = rad(2 + 62 * m, 0, 0),
            LS = rad(-6 - 6 * m, 0, -30 + 20 * m), LE = rad(52 - 44 * m),
            RS = rad(-6 + 180 * m, 0, 30 - 24 * m), RE = rad(52 - 50 * m),
            LH = rad(4 - 4 * m, 0, -3), RH = rad(14 - 14 * m, 0, 3),
            LK = rad(-6), RK = rad(-34 + 28 * m), LA = rad(-35), RA = rad(-35),
        }
        return p, Vector3.new(0, y, 0)
    end,
})

stance("gorilla", "Khỉ đột", 7, {
    pose = function(c)
        local sw, cw = swing(c)
        local br = sin(c.t * 2.6)
        if not c.r15 then
            return {
                Root = lifted(-0.4, -42, 0, sw * 8),
                Neck = rad(38 + br * 3, 0, 0),
                LS = rad(46 + sw * 34, 0, -26), RS = rad(46 - sw * 34, 0, 26),
                LH = rad(36 - sw * 30, 0, -16), RH = rad(36 + sw * 30, 0, 16),
            }, Vector3.new(0, -0.8, 0)
        end
        return {
            Root = lifted((-0.62 + abs(cw) * 0.16) * c.k, -56, 0, sw * 9),
            Waist = rad(-20 - br * 3, sw * 12, 0), Neck = rad(64 + br * 3, 0, 0),
            LS = rad(80 + sw * 40, 0, -22), RS = rad(80 - sw * 40, 0, 22),
            LE = rad(12 + max(0, -cw) * 40), RE = rad(12 + max(0, cw) * 40),
            LW = rad(20), RW = rad(20),
            LH = rad(98 - sw * 34, 0, -22), RH = rad(98 + sw * 34, 0, 22),
            LK = rad(-94 - max(0, -cw) * 20), RK = rad(-94 - max(0, cw) * 20),
            LA = rad(36), RA = rad(36),
        }, Vector3.new(0, -0.8 * c.k, 0)
    end,
})

stance("robot", "Người máy", 6, {
    pose = function(c)
        -- làm tròn pha theo nấc để chuyển động giật cục kiểu máy
        local step = pi / 4
        local g = floor(S.gait / step) * step
        local sw = sin(g) * c.m
        local tick = floor(c.t * 2.5) % 4
        local turn = ({ 0, 32, 0, -32 })[tick + 1]
        return {
            Root = rad(0, sw * 10, 0), Waist = rad(0, -sw * 14 + turn * 0.35, 0),
            Neck = rad(0, turn * (1 - c.m), 0),
            LS = rad(sw * 55, 0, -12), RS = rad(-sw * 55, 0, 12),
            LE = rad(90), RE = rad(90),
            LH = rad(sw * 40), RH = rad(-sw * 40),
            LK = rad(-max(0, cos(g)) * 45 * c.m), RK = rad(-max(0, -cos(g)) * 45 * c.m),
        }
    end,
})

stance("fighter", "Võ sĩ", 10, {
    pose = function(c)
        local sw, cw = swing(c)
        local b = abs(sin(c.t * 4.6))
        return {
            Root = lifted((-0.28 - b * 0.09) * c.k, -8 - 8 * c.m, -28 * (1 - c.m), 0),
            Waist = rad(-8, -6 + sw * 14, 0), Neck = rad(4, 28 * (1 - c.m), 0),
            LS = rad(68 + b * 5, 0, 6), LE = rad(92),
            RS = rad(36 + b * 5, 0, -4), RE = rad(128),
            LH = rad(36 + sw * 40, 0, -12), RH = rad(0 - sw * 40, 0, 14),
            LK = rad(-42 - b * 8 - max(0, -cw) * 34), RK = rad(-30 - b * 8 - max(0, cw) * 34),
            LA = rad(10), RA = rad(24),
        }
    end,
})

stance("overlord", "Quỷ vương", 5, {
    float = true,
    pose = function(c)
        local w = sin(c.t * 1.6)
        local y = (0.55 + w * 0.14) * c.k
        return {
            Root = lifted(y, 2 - 14 * c.m, 0, w * 2),
            Waist = rad(8 + w * 2, 0, 0), Neck = rad(-10, sin(c.t * 0.8) * 14, 0),
            LS = rad(18 + w * 5, 0, -44), RS = rad(18 + w * 5, 0, 44),
            LE = rad(28 + w * 8), RE = rad(28 + w * 8), LW = rad(30), RW = rad(30),
            LH = rad(-2 - 10 * c.m, 0, -4), RH = rad(26 - 16 * c.m, 0, 4),
            LK = rad(-10), RK = rad(-62 + 30 * c.m), LA = rad(-30), RA = rad(-30),
        }, Vector3.new(0, y, 0)
    end,
})

------------------------------ HÀNH ĐỘNG ------------------------------
-- c.still = đang đứng yên: chỉ khi đó mới đặt tư thế chân,
-- để lúc di chuyển animation chân (game hoặc dáng) vẫn hoạt động.
local ACTIONS = {}
local ACTION_BY_ID = {}

local function action(id, label, opts)
    opts.id, opts.label = id, label
    ACTIONS[#ACTIONS + 1] = opts
    ACTION_BY_ID[id] = opts
end

local function legsIfStill(c, p, lower)
    if c.still then
        for k, v in pairs(lower) do p[k] = v end
    end
    return p
end

action("roar", "Gầm rú", { pose = function(c)
    local cycle = c.at % 2.4
    if cycle < 0.4 then
        local a = cycle / 0.4
        return legsIfStill(c, both({
            Waist = rad(-28 * a, 0, 0), Neck = rad(-24 * a, 0, 0),
        }, { 34 * a, 0, 16 * a }, 80 * a), {
            Root = lifted(-0.35 * a * c.k, -12 * a, 0, 0),
            LH = rad(44 * a, 0, -8), RH = rad(44 * a, 0, 8),
            LK = rad(-64 * a), RK = rad(-64 * a),
        }), 14
    elseif cycle < 1.85 then
        local shake = sin(c.t * 36) * 6
        S.shakeAmp = max(S.shakeAmp, 0.14)
        return legsIfStill(c, {
            Waist = rad(20 + sin(c.t * 14) * 5, 0, 0),
            Neck = rad(34 + shake, cos(c.t * 25) * 8, 0),
            LS = rad(-14, -15, -84 + shake), RS = rad(-14, 15, 84 - shake),
            LE = rad(46), RE = rad(46), LW = rad(-20, 0, -15), RW = rad(-20, 0, 15),
        }, {
            Root = rad(9, 0, shake * 0.3),
            LH = rad(-2, 0, -16), RH = rad(-2, 0, 16), LK = rad(-14), RK = rad(-14),
        }), 22
    end
    local pant = sin(c.t * 8) * 7
    return both({ Waist = rad(-18 - pant, 0, 0), Neck = rad(12 + pant * 0.6, 0, 0) },
        { 10, 0, 24 }, 22), 13
end })

action("slash", "Cào xé", { pose = function(c)
    local w = c.t * 10
    local s1, s2 = sin(w), sin(w + pi)
    return legsIfStill(c, {
        Waist = rad(-16, s1 * 38, 0), Neck = rad(14, -s1 * 22, 0),
        RS = rad(88 + s1 * 70, -28, 24 - s1 * 32), RE = rad(48 + s1 * 30),
        RW = rad(-25 + cos(w) * 26),
        LS = rad(88 + s2 * 70, 28, -24 + s2 * 32), LE = rad(48 + s2 * 30),
        LW = rad(-25 + cos(w + pi) * 26),
    }, {
        Root = lifted(-0.2 * c.k, -10, s1 * 14, 0),
        LH = rad(38, 0, -10), RH = rad(-6, 0, 10), LK = rad(-42), RK = rad(-16),
    }), 22
end })

action("punch", "Đấm liên hoàn", { pose = function(c)
    local ph = c.at * 3.2
    local right = floor(ph) % 2 == 0
    local e = sin((ph % 1) * pi)
    local tw = (right and 1 or -1) * 34 * e
    return legsIfStill(c, {
        Waist = rad(-10, tw, 0), Neck = rad(6, -tw * 0.7, 0),
        RS = rad(right and (38 + 58 * e) or 40), RE = rad(right and (122 - 118 * e) or 122),
        LS = rad(right and 40 or (38 + 58 * e)), LE = rad(right and 122 or (122 - 118 * e)),
    }, {
        Root = lifted(-0.25 * c.k, -8, tw * 0.4, 0),
        LH = rad(34, 0, -12), RH = rad(-8, 0, 12), LK = rad(-40), RK = rad(-24),
    }), 28
end })

action("kick", "Đá xoay", { dur = 0.9, pose = function(c)
    local p = c.at / 0.9
    local e = sin(clamp(p, 0, 1) * pi)
    return {
        Root = lifted(0.1 * e * c.k, 22 * e, 70 * sin(p * pi * 2) * e, 0),
        Waist = rad(6 * e, -30 * e, 0), Neck = rad(-18 * e, 0, 0),
        LS = rad(30 * e, 0, -60 * e), RS = rad(-30 * e, 0, 70 * e),
        LE = rad(40 * e), RE = rad(30 * e),
        RH = rad(108 * e, 0, 20 * e), RK = rad(-90 * (1 - e) * sin(p * pi)),
        LH = rad(-6 * e, 0, -6), LK = rad(-20 * e),
    }, 30
end })

action("flip", "Lộn vòng", { dur = 0.85, pose = function(c)
    local p = clamp(c.at / 0.85, 0, 1)
    local turn = p * p * (3 - 2 * p)
    local e = sin(p * pi)
    return both({
        Root = lifted(2.6 * e * c.k, -360 * turn, 0, 0),
        Waist = rad(-24 * e, 0, 0), Neck = rad(-14 * e, 0, 0),
    }, { 70 * e, 0, 8 }, 70 * e, { 105 * e, 4 }, -120 * e), 40
end })

action("tornado", "Lốc xoáy", { pose = function(c)
    local yaw = (c.at * 640) % 360
    return {
        Root = lifted((0.7 + sin(c.t * 5) * 0.2) * c.k, -4, yaw, 0),
        Waist = rad(0, 0, 8), Neck = rad(0, 0, -8),
        LS = rad(0, 0, -96), RS = rad(0, 0, 96), LE = rad(12), RE = rad(12),
        LH = rad(8, 0, -6), RH = rad(10, 0, 62), LK = rad(-22), RK = rad(-10),
    }, 45
end })

action("power", "Gồng lực", { pose = function(c)
    local tr = sin(c.t * 48) * 3
    S.shakeAmp = max(S.shakeAmp, min(0.12, c.at * 0.05))
    if c.at % 3.4 < 2.2 then
        return legsIfStill(c, both({
            Waist = rad(-20 + tr, 0, 0), Neck = rad(-10 + tr, 0, 0),
        }, { 8 + tr, 0, 30 }, 102), {
            Root = lifted(-0.6 * c.k, -6, 0, tr * 0.4),
            LH = rad(46, 0, -26), RH = rad(46, 0, 26), LK = rad(-72), RK = rad(-72),
        }), 16
    end
    return legsIfStill(c, both({
        Waist = rad(24 + tr, 0, 0), Neck = rad(36 + tr, 0, 0),
    }, { -18, 0, 72 }, 54), {
        Root = rad(8, 0, 0),
        LH = rad(-4, 0, -18), RH = rad(-4, 0, 18), LK = rad(-10), RK = rad(-10),
    }), 26
end })

action("twitch", "Co giật", { pose = function(c)
    S.twitchBurst = (S.twitchBurst + c.dt) % 0.85
    local burst = S.twitchBurst < 0.48
    if burst then
        S.twitchTimer = S.twitchTimer - c.dt
        if S.twitchTimer <= 0 or not S.twitchPose then
            S.twitchTimer = 0.05 + math.random() * 0.06
            local r = math.random
            S.twitchPose = {
                Waist = rad(r(-26, 22), 0, r(-22, 22)),
                Neck = rad(r(-36, 36), r(-50, 50), r(-42, 42)),
                LS = rad(r(-20, 125), 0, r(-48, 8)), RS = rad(r(-20, 125), 0, r(-8, 48)),
                LE = rad(r(10, 100)), RE = rad(r(10, 100)),
            }
        end
    else
        S.twitchPose = {
            Waist = rad(-12, 0, -6), Neck = rad(-18, -14, 22),
            LS = rad(35, 0, -14), RS = rad(25, 0, 14), LE = rad(55), RE = rad(55),
        }
    end
    local out = {}
    for k, v in pairs(S.twitchPose) do out[k] = v end
    return out, burst and 32 or 8
end })

action("spider", "Nhện uốn ngửa", { full = true, freq = 7, pose = function(c)
    local sw, cw = swing(c)
    local sway = sin(c.t * 4.2) * 10
    if not c.r15 then
        return {
            Root = lifted(-1.8, 74, 0, sway * 0.3), Neck = rad(-62, sway * 1.4, 0),
            LS = rad(-101 + sw * 22, 0, -12), RS = rad(-101 - sw * 22, 0, 12),
            LH = rad(-12 - sw * 22, 0, -12), RH = rad(-12 + sw * 22, 0, 12),
        }, 13, Vector3.new(0, -1.8, 0)
    end
    return {
        Root = lifted(-0.6 * c.k, 74, 0, sway * 0.3), Waist = rad(20, 0, 0),
        Neck = rad(-62, sway * 1.4, cos(c.t * 4.2) * 10),
        LS = rad(-108 + sw * 26, 0, -22), RS = rad(-108 - sw * 26, 0, 22),
        LE = rad(14 + max(0, cw) * 28), RE = rad(14 + max(0, -cw) * 28),
        LW = rad(-50), RW = rad(-50),
        LH = rad(-6 - sw * 24, 0, -22), RH = rad(-6 + sw * 24, 0, 22),
        LK = rad(-92 - max(0, -cw) * 20), RK = rad(-92 - max(0, cw) * 20),
        LA = rad(30), RA = rad(30),
    }, 13, Vector3.new(0, -1.3 * c.k, 0)
end })

action("dance", "Nhảy quẩy", { stop = true, pose = function(c)
    local b = c.at * 7
    local s, bounce = sin(b / 2), abs(sin(b))
    return {
        Root = lifted(-0.16 * bounce * c.k, -4, s * 22, sin(b) * 9),
        Waist = rad(-4, -s * 18, -sin(b) * 10), Neck = rad(-12 * bounce + 6, s * 14, sin(b) * 8),
        LS = rad(78 + 54 * sin(b), 0, -28), RS = rad(78 - 54 * sin(b), 0, 28),
        LE = rad(72 + 34 * cos(b)), RE = rad(72 - 34 * cos(b)),
        LH = rad(20 * bounce, 0, -10 - 8 * s), RH = rad(20 * bounce, 0, 10 - 8 * s),
        LK = rad(-44 * bounce), RK = rad(-44 * bounce),
    }, 20
end })

action("disco", "Disco", { stop = true, pose = function(c)
    local beat = floor(c.at * 2.4) % 2 == 0
    local hop = abs(sin(c.at * 2.4 * pi))
    local side = beat and 1 or -1
    local p = {
        Root = lifted(-0.18 * hop * c.k, 0, -16 * side, 8 * side),
        Waist = rad(0, -10 * side, -12 * side), Neck = rad(12 * side * side, 26 * side, 0),
        LH = rad(8, 0, -12), RH = rad(8, 0, 12), LK = rad(-24 * hop - 6), RK = rad(-24 * hop - 6),
    }
    if beat then
        p.RS, p.RE = rad(20, 0, 146), rad(6)
        p.LS, p.LE = rad(22, 0, -30), rad(96)
    else
        p.RS, p.RE = rad(42, 0, -34), rad(14)
        p.LS, p.LE = rad(22, 0, -30), rad(96)
    end
    return p, 18
end })

action("wave", "Vẫy tay", { pose = function(c)
    return {
        Neck = rad(4, -8, 8),
        RS = rad(8, 0, 142 + sin(c.at * 9) * 22), RE = rad(22 + cos(c.at * 9) * 14),
    }, 18
end })

action("cheer", "Ăn mừng", { stop = true, pose = function(c)
    local hop = abs(sin(c.at * 6))
    local w = sin(c.at * 12) * 14
    return {
        Root = lifted(1.0 * hop * c.k, 4, 0, 0), Waist = rad(10, 0, 0), Neck = rad(22, 0, 0),
        LS = rad(168, 0, -24 + w), RS = rad(168, 0, 24 + w), LE = rad(16), RE = rad(16),
        LH = rad(30 * hop, 0, -10), RH = rad(8 * hop, 0, 10),
        LK = rad(-58 * hop), RK = rad(-76 * hop),
    }, 22
end })

action("laugh", "Cười lớn", { stop = true, pose = function(c)
    local h = sin(c.at * 17)
    return {
        Root = lifted(abs(h) * 0.06 * c.k, 0, 0, 0),
        Waist = rad(16 + h * 7, 0, 0), Neck = rad(26 + h * 9, sin(c.at * 2) * 12, 0),
        LS = rad(30, 0, 16), RS = rad(30, 0, -16), LE = rad(86 + h * 6), RE = rad(86 - h * 6),
    }, 22
end })

action("bow", "Cúi chào", { dur = 2.2, stop = true, pose = function(c)
    local e = clamp(sin(clamp(c.at / 2.2, 0, 1) * pi) * 1.7, 0, 1)
    return {
        Root = rad(-22 * e, 0, 0), Waist = rad(-42 * e, 0, 0), Neck = rad(-10 * e, 0, 0),
        RS = rad(48 * e, 0, -30 * e), RE = rad(96 * e),
        LS = rad(-28 * e, 0, -34 * e), LE = rad(20 * e),
        LH = rad(20 * e, 0, -3), RH = rad(20 * e, 0, 3),
    }, 14
end })

action("meditate", "Thiền bay", { stop = true, full = true, pose = function(c)
    local w = sin(c.at * 1.8)
    local y = (0.75 + w * 0.22) * c.k
    return {
        Root = lifted(y, 0, 0, 0), Waist = rad(3 + w * 2, 0, 0), Neck = rad(-8, 0, 0),
        LS = rad(30, 0, -26), RS = rad(30, 0, 26), LE = rad(44), RE = rad(44),
        LW = rad(30), RW = rad(30),
        LH = rad(84, 0, -46), RH = rad(84, 0, 46), LK = rad(-132, 0, 28), RK = rad(-132, 0, -28),
    }, 10, Vector3.new(0, y * 0.7, 0)
end })

action("sleep", "Nằm ngủ", { stop = true, full = true, pose = function(c)
    local br = sin(c.at * 1.6)
    local drop = c.r15 and -1.55 * c.k or -2.5
    return {
        Root = lifted(drop, 88, 0, 0), Waist = rad(br * 3, 0, 0), Neck = rad(-4 + br, 18, 0),
        LS = rad(6, 0, -24 - br * 2), RS = rad(6, 0, 24 + br * 2), LE = rad(12), RE = rad(12),
        LH = rad(2, 0, -10), RH = rad(12, 0, 8), LK = rad(-4), RK = rad(-26),
    }, 7, Vector3.new(0, -2.2, 0)
end })

action("pushup", "Chống đẩy", { stop = true, full = true, pose = function(c)
    local d = (1 - cos(c.at * 3.6)) / 2 -- 0 = lên, 1 = xuống
    if not c.r15 then
        return {
            Root = lifted(-1.7 - 0.5 * d, -76, 0, 0), Neck = rad(52, 0, 0),
            LS = rad(84 - 24 * d, 0, -12 - 30 * d), RS = rad(84 - 24 * d, 0, 12 + 30 * d),
            LH = rad(20 - 14 * d, 0, -3), RH = rad(20 - 14 * d, 0, 3),
        }, 20, Vector3.new(0, -1.9, 0)
    end
    return {
        Root = lifted((-0.5 - 0.58 * d) * c.k, -77, 0, 0), Neck = rad(52, 0, 0),
        LS = rad(78 - 56 * d, 0, -16), RS = rad(78 - 56 * d, 0, 16),
        LE = rad(8 + 100 * d), RE = rad(8 + 100 * d), LW = rad(60), RW = rad(60),
        LH = rad(34 - 24 * d, 0, -3), RH = rad(34 - 24 * d, 0, 3),
        LA = rad(30), RA = rad(30),
    }, 20, Vector3.new(0, -1.5 * c.k, 0)
end })

------------------------------ PHẢN ỨNG & TRẠNG THÁI ------------------------------
local function poseAir(c, vy)
    if vy > 1.5 then
        return both({
            Root = rad(-12, 0, 0), Waist = rad(-10, 0, 0), Neck = rad(16, 0, 0),
            LH = rad(64, 0, -10), RH = rad(24, 0, 10), LK = rad(-84), RK = rad(-30),
        }, { 142, 0, 28 }, 25), 20
    end
    local w = sin(c.t * 13) * clamp(-vy / 90, 0, 1) * 26 -- rơi càng nhanh tay càng quạt
    return {
        Root = rad(-6, 0, 0), Waist = rad(-8, 0, 0), Neck = rad(-14, 0, 0),
        LS = rad(70 + w, 0, -62), RS = rad(70 - w, 0, 62), LE = rad(35), RE = rad(35),
        LH = rad(30 - w * 0.6, 0, -12), RH = rad(30 + w * 0.6, 0, 12), LK = rad(-46), RK = rad(-46),
    }, 13
end

local function poseLand(c, a)
    return both({
        Root = lifted(-0.55 * a * c.k, -16 * a, 0, 0),
        Waist = rad(-22 * a, 0, 0), Neck = rad(20 * a, 0, 0),
        LA = rad(30 * a), RA = rad(30 * a),
    }, { 38 * a, 0, 35 * a }, 20 * a, { 66 * a, 10 * a }, -92 * a), 20
end

-- Đáp siêu anh hùng: quỳ một gối, đấm xuống đất
local function poseHeavy(c)
    return {
        Root = lifted((c.r15 and -1.05 or -0.9) * c.k, -26, 0, 0),
        Waist = rad(-20, -14, 0), Neck = rad(38, 12, 0),
        RS = rad(48, 0, 6), RE = rad(4), LS = rad(-34, 0, -52), LE = rad(30),
        LH = rad(112, 0, -14), LK = rad(-112), RH = rad(14, 0, 8), RK = rad(-112), RA = rad(-20),
    }, 26
end

local function poseSwim(c, moving)
    if moving then
        local a = (c.t * 220) % 360
        local kick = sin(c.t * 11) * 22
        return {
            Root = rad(-72, 0, sin(c.t * 3.8) * 12), Waist = rad(6, 0, 0), Neck = rad(58, 0, 0),
            LS = rad(180 - a, 0, -14), RS = rad(-a, 0, 14), LE = rad(20), RE = rad(20),
            LH = rad(kick, 0, -4), RH = rad(-kick, 0, 4), LK = rad(-14), RK = rad(-14),
            LA = rad(-35), RA = rad(-35),
        }, 24
    end
    local s = sin(c.t * 3)
    return {
        Root = rad(-10, 0, 0), Neck = rad(8, 0, 0),
        LS = rad(46, s * 24, -58), RS = rad(46, -s * 24, 58), LE = rad(48 + s * 14), RE = rad(48 + s * 14),
        LH = rad(34 + s * 30, 0, -12), RH = rad(34 - s * 30, 0, 12), LK = rad(-58), RK = rad(-58),
    }, 10
end

local function poseClimb()
    local s = sin(S.climbPhase)
    return {
        Waist = rad(-4, s * 10, 0), Neck = rad(24, 0, 0),
        LS = rad(146 + s * 30, 0, -8), RS = rad(146 - s * 30, 0, 8),
        LE = rad(36 - s * 28), RE = rad(36 + s * 28),
        LH = rad(52 - s * 42, 0, -8), RH = rad(52 + s * 42, 0, 8),
        LK = rad(-72 + s * 36), RK = rad(-72 - s * 36),
    }, 18
end

local function poseSit(c)
    local s = sin(c.t * 1.4)
    return {
        Waist = rad(8 + s * 2, 0, 0), Neck = rad(-4, sin(c.t * 0.5) * 22, 0),
        LS = rad(14, 0, -18), RS = rad(14, 0, 18), LE = rad(38 + s * 4), RE = rad(38 - s * 4),
    }, 8
end

local function poseSwing(p, side) -- p: 0..1
    if p < 0.3 then
        local a = p / 0.3
        return {
            Waist = rad(8 * a, -28 * a * side, 0),
            RS = rad(60 + 110 * a, 0, 20 * side * a), RE = rad(30 + 50 * a),
        }, 30
    end
    local a = sin(clamp((p - 0.3) / 0.7, 0, 1) * pi / 2)
    return {
        Waist = rad(8 - 26 * a, side * (-28 + 62 * a), 0),
        RS = rad(170 - 146 * a, 0, side * (20 - 48 * a)), RE = rad(80 - 72 * a),
    }, 34
end

local function poseHit(a)
    return {
        Root = rad(8 * a, 10 * a, 0), Waist = rad(20 * a, -16 * a, 9 * a),
        Neck = rad(22 * a, 18 * a, 0),
        LeftShoulder = rad(20 * a, 0, -32 * a), RightShoulder = rad(20 * a, 0, 32 * a),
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
-- 6. HIỆU ỨNG (chỉ hiện trên máy bạn)
--=====================================================================
local THEMES = {
    { "Đỏ quỷ",     Color3.fromRGB(255, 45, 75),   Color3.fromRGB(150, 15, 110) },
    { "Xanh băng",  Color3.fromRGB(110, 225, 255), Color3.fromRGB(40, 90, 255) },
    { "Tím hư không", Color3.fromRGB(185, 90, 255), Color3.fromRGB(60, 20, 160) },
    { "Vàng thần",  Color3.fromRGB(255, 220, 90),  Color3.fromRGB(255, 130, 20) },
    { "Xanh độc",   Color3.fromRGB(120, 255, 90),  Color3.fromRGB(10, 130, 70) },
    { "Trắng tinh", Color3.fromRGB(255, 255, 255), Color3.fromRGB(170, 195, 235) },
    { "Cầu vồng" },
}

local FX = {
    attached = {},   -- gắn vào nhân vật
    live = {},       -- hiệu ứng ngắn hạn
    sets = {},       -- cánh, hào quang... cập nhật mỗi khung
    folder = nil, highlight = nil,
    ghostClock = 0, windClock = 0, ringClock = 0, stepSide = 0, clock = 0,
}

local CAP = { 40, 100, 200 }

local function themeColors()
    local th = THEMES[CFG.theme] or THEMES[1]
    if th[2] then return th[2], th[3] end
    local h = (FX.clock * 0.18) % 1
    return Color3.fromHSV(h, 0.75, 1), Color3.fromHSV((h + 0.18) % 1, 0.85, 1)
end

local function fxFolder()
    local cam = Workspace.CurrentCamera
    if not cam then return nil end
    if not (FX.folder and FX.folder.Parent) then
        FX.folder = Instance.new("Folder")
        FX.folder.Name = "MonsterFX_v5"
        FX.folder.Parent = cam -- trong Camera: không vướng va chạm / raycast của game
    end
    return FX.folder
end

local function fxPart(size, color, transparency, shape)
    local p = Instance.new("Part")
    p.Name = "FX"
    p.Anchored = true
    p.CanCollide = false
    p.CanTouch = false
    p.CanQuery = false
    p.CastShadow = false
    p.Material = Enum.Material.Neon
    if shape then p.Shape = shape end
    p.Size = size
    p.Color = color
    p.Transparency = transparency
    p.Parent = fxFolder()
    return p
end

local function spawnFx(part, life, update)
    if #FX.live >= CAP[CFG.quality] then
        pcall(function() part:Destroy() end)
        return
    end
    FX.live[#FX.live + 1] = { part = part, age = 0, life = life, update = update }
end

local function fxEnabled(name) return S.fxOn and CFG.fx[name] and S.char ~= nil end

local function footPoint()
    local hum, hrp = S.hum, S.hrp
    local drop = hrp.Size.Y / 2 + (S.isR15 and hum.HipHeight or 2)
    return hrp.Position - Vector3.new(0, drop - 0.1, 0)
end

-- Vòng sóng lan ra
function FX.ring(center, r0, r1, life, thick)
    if not S.fxOn then return end
    local c1, c2 = themeColors()
    local n = ({ 10, 16, 22 })[CFG.quality]
    for i = 1, n do
        local a = (i / n) * pi * 2
        local dir = Vector3.new(cos(a), 0, sin(a))
        local p = fxPart(Vector3.new(thick, thick, 2 * pi * r0 / n), i % 2 == 0 and c1 or c2, 0.15)
        spawnFx(p, life, function(part, k)
            local r = r0 + (r1 - r0) * (1 - (1 - k) * (1 - k))
            local pos = center + dir * r
            part.Size = Vector3.new(thick * (1 - k), thick * (1 - k), 2 * pi * r / n * 0.9)
            part.CFrame = CFrame.lookAt(pos, pos + Vector3.new(-dir.Z, 0, dir.X))
            part.Transparency = 0.15 + 0.85 * k
        end)
    end
end

-- Hạt bắn ra
function FX.burst(center, count, speed, size, life)
    if not S.fxOn then return end
    local c1, c2 = themeColors()
    for i = 1, floor(count * CFG.quality / 2 + 0.5) do
        local a = math.random() * pi * 2
        local v = Vector3.new(cos(a) * speed, speed * (0.4 + math.random() * 0.8), sin(a) * speed)
        local p = fxPart(Vector3.new(size, size, size), i % 2 == 0 and c1 or c2, 0.1, Enum.PartType.Ball)
        spawnFx(p, life, function(part, k)
            local t = k * life
            part.Position = center + v * t - Vector3.new(0, speed * 1.6 * t * t, 0)
            part.Size = Vector3.new(1, 1, 1) * (size * (1 - k))
            part.Transparency = 0.1 + 0.9 * k
        end)
    end
end

-- Phân thân: bản sao mờ dần của thân người
function FX.ghost()
    if not fxEnabled("ghosts") or S.isFirst then return end
    local c1 = themeColors()
    for _, part in ipairs(S.char:GetChildren()) do
        if part:IsA("BasePart") and BODY_PARTS[part.Name] and part.Transparency < 0.95 then
            local ok, g = pcall(function() return part:Clone() end)
            if ok and g then
                for _, child in ipairs(g:GetChildren()) do
                    if not child:IsA("SpecialMesh") then child:Destroy() end
                end
                pcall(function() g.TextureID = "" end)
                g.Name, g.Anchored, g.CanCollide, g.CanTouch, g.CanQuery = "FXGhost", true, false, false, false
                g.CastShadow, g.Material, g.Color, g.Transparency = false, Enum.Material.Neon, c1, 0.55
                g.CFrame = part.CFrame
                g.Parent = fxFolder()
                spawnFx(g, 0.35, function(gp, k) gp.Transparency = 0.55 + 0.45 * k end)
            end
        end
    end
end

---------------- Phụ kiện phát sáng (cập nhật mỗi khung) ----------------
local SETS = {}

SETS.wings = {
    count = 12,
    make = function(i, c1, c2) return fxPart(Vector3.new(0.12, 0.34, 1), i % 2 == 0 and c1 or c2, 0.2) end,
    update = function(i, p, t, info)
        local torso = info.torso
        if not torso then return end
        local side = i <= 6 and -1 or 1
        local n = (i - 1) % 6                     -- 0 = lông trên cùng
        local speed = info.airborne and 11 or (info.moving and 7 or 2.4)
        local flap = sin(t * speed) * (info.airborne and 0.55 or 0.2)
        local open = 0.62 - n * 0.27 + flap * (1 - n * 0.1)
        local len = 3.4 - n * 0.36
        local dir = Vector3.new(side * cos(open), sin(open), 0.34)
        local root = torso.CFrame * Vector3.new(side * 0.35, 0.45 - n * 0.14, 0.62)
        local tip = torso.CFrame * (Vector3.new(side * 0.35, 0.45 - n * 0.14, 0.62) + dir * len)
        p.Size = Vector3.new(0.1, 0.34 - n * 0.025, len)
        p.CFrame = CFrame.lookAt((root + tip) * 0.5, tip)
    end,
}

SETS.halo = {
    count = 16,
    make = function(_, c1) return fxPart(Vector3.new(0.12, 0.12, 0.34), c1, 0.05) end,
    update = function(i, p, t, info)
        if not info.head then return end
        local a = (i / 16) * pi * 2 + t * 1.5
        local base = info.head.CFrame * Vector3.new(0, 1.25, 0)
        local pos = base + Vector3.new(cos(a) * 0.85, sin(t * 2) * 0.08, sin(a) * 0.85)
        p.CFrame = CFrame.lookAt(pos, pos + Vector3.new(-sin(a), 0, cos(a)))
    end,
}

SETS.horns = {
    count = 8,
    make = function(i, c1, c2)
        local n = (i - 1) % 4
        local s = 0.3 - n * 0.06
        return fxPart(Vector3.new(s, s, 0.34), n < 2 and c2 or c1, 0)
    end,
    update = function(i, p, _, info)
        if not info.head then return end
        local side = i <= 4 and -1 or 1
        local n = (i - 1) % 4
        local function at(k)
            return info.head.CFrame * Vector3.new(side * (0.36 + k * 0.17), 0.5 + k * 0.26 - k * k * 0.012, -0.1 - k * k * 0.04)
        end
        local a, b = at(n), at(n + 1)
        p.CFrame = CFrame.lookAt((a + b) * 0.5, b)
    end,
}

SETS.orbs = {
    count = 4,
    make = function(i, c1, c2)
        local col = i % 2 == 0 and c1 or c2
        local p = fxPart(Vector3.new(0.46, 0.46, 0.46), col, 0.05, Enum.PartType.Ball)
        local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
        a0.Position, a1.Position = Vector3.new(0, 0.18, 0), Vector3.new(0, -0.18, 0)
        a0.Parent, a1.Parent = p, p
        local tr = Instance.new("Trail")
        tr.Attachment0, tr.Attachment1, tr.Lifetime = a0, a1, 0.35
        tr.Color, tr.LightEmission = ColorSequence.new(col), 0.8
        tr.Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
        tr.Parent = p
        return p
    end,
    update = function(i, p, t, info)
        local a = t * 2.6 + i * pi / 2
        p.Position = info.root.Position + Vector3.new(cos(a) * 3, sin(t * 2 + i * 1.7) * 1.3, sin(a) * 3)
    end,
}

SETS.circle = {
    count = 24,
    make = function(i, c1, c2)
        if i <= 16 then return fxPart(Vector3.new(0.14, 0.08, 1.1), c1, 0.2) end
        return fxPart(Vector3.new(0.1, 0.06, 2.6), c2, 0.35)
    end,
    update = function(i, p, t, info)
        local center = info.feet
        if i <= 16 then
            local a = (i / 16) * pi * 2 + t * 0.9
            local pos = center + Vector3.new(cos(a) * 3, 0, sin(a) * 3)
            p.CFrame = CFrame.lookAt(pos, pos + Vector3.new(-sin(a), 0, cos(a)))
        else
            local a = ((i - 16) / 8) * pi * 2 - t * 1.4
            local pos = center + Vector3.new(cos(a) * 1.6, 0, sin(a) * 1.6)
            p.CFrame = CFrame.lookAt(pos, center)
        end
        p.Transparency = info.airborne and 0.85 or (i <= 16 and 0.2 or 0.35)
    end,
}

function FX.destroySet(name)
    local set = FX.sets[name]
    if not set then return end
    for _, p in ipairs(set) do pcall(function() p:Destroy() end) end
    FX.sets[name] = nil
end

local function addAttached(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    FX.attached[#FX.attached + 1] = o
    return o
end

local function addTrail(part, yOffset, width, c1, c2)
    if not (part and part:IsA("BasePart")) then return end
    local a0 = addAttached("Attachment", { Position = Vector3.new(0, yOffset + width, 0) }, part)
    local a1 = addAttached("Attachment", { Position = Vector3.new(0, yOffset - width, 0) }, part)
    addAttached("Trail", {
        Name = "MonsterTrail", Attachment0 = a0, Attachment1 = a1,
        Lifetime = 0.34, MinLength = 0.05, LightEmission = 0.85, FaceCamera = true,
        Color = ColorSequence.new(c1, c2),
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) }),
        WidthScale = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) }),
    }, part)
end

-- Dựng lại toàn bộ hiệu ứng gắn thân (khi bật/tắt, đổi màu, respawn)
function FX.rebuild()
    for _, o in ipairs(FX.attached) do pcall(function() o:Destroy() end) end
    FX.attached, FX.highlight = {}, nil
    for name in pairs(SETS) do FX.destroySet(name) end
    local char = S.char
    if not (S.fxOn and char) then return end
    local c1, c2 = themeColors()

    if CFG.fx.outline then
        FX.highlight = addAttached("Highlight", {
            Name = "MonsterAura_v5", FillColor = c2, FillTransparency = 0.88,
            OutlineColor = c1, OutlineTransparency = 0.05,
            DepthMode = Enum.HighlightDepthMode.Occluded,
        }, char)
    end
    if CFG.fx.trails then
        if S.isR15 then
            for _, side in ipairs({ "Left", "Right" }) do
                addTrail(char:FindFirstChild(side .. "Hand"), 0, 0.28, c1, c2)
                addTrail(char:FindFirstChild(side .. "Foot"), 0, 0.22, c2, c1)
            end
        else
            for _, side in ipairs({ "Left", "Right" }) do
                addTrail(char:FindFirstChild(side .. " Arm"), -0.8, 0.28, c1, c2)
                addTrail(char:FindFirstChild(side .. " Leg"), -0.8, 0.22, c2, c1)
            end
        end
    end
    if CFG.fx.sparks and S.hrp then
        addAttached("ParticleEmitter", {
            Name = "MonsterSparks_v5",
            Color = ColorSequence.new(c1, c2),
            Size = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.22), NumberSequenceKeypoint.new(1, 0) }),
            Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(1, 1) }),
            LightEmission = 0.9, Lifetime = NumberRange.new(0.6, 1.3),
            Rate = 14 * CFG.quality, Speed = NumberRange.new(1.5, 3.5),
            Acceleration = Vector3.new(0, 4, 0), SpreadAngle = Vector2.new(180, 180),
        }, S.hrp)
        addAttached("PointLight", { Color = c1, Brightness = 1.6, Range = 10 }, S.hrp)
    end
end

-- Sự kiện chuyển động
function FX.jump()
    if fxEnabled("shock") then
        FX.ring(footPoint(), 0.8, 4.5, 0.35, 0.22)
        FX.burst(footPoint(), 8, 7, 0.26, 0.4)
        FX.ghost()
    end
end

function FX.land(heavy)
    if not fxEnabled("shock") then return end
    local at = footPoint()
    if heavy then
        FX.ring(at, 1, 13, 0.6, 0.55)
        FX.ring(at, 0.5, 8, 0.45, 0.35)
        FX.burst(at, 22, 14, 0.5, 0.7)
    else
        FX.ring(at, 0.8, 5.5, 0.35, 0.2)
        FX.burst(at, 6, 6, 0.24, 0.35)
    end
end

function FX.hit()
    if S.fxOn and S.hrp then FX.burst(S.hrp.Position, 10, 10, 0.3, 0.4) end
end

function FX.step(dt)
    FX.clock = FX.clock + dt

    for i = #FX.live, 1, -1 do
        local e = FX.live[i]
        e.age = e.age + dt
        if e.age >= e.life or not e.part.Parent then
            pcall(function() e.part:Destroy() end)
            table.remove(FX.live, i)
        else
            e.update(e.part, e.age / e.life)
        end
    end

    local char, hrp, hum = S.char, S.hrp, S.hum
    if not (S.fxOn and char and hrp and hrp.Parent and hum) then return end

    local vel = hrp.AssemblyLinearVelocity
    local speed = Vector3.new(vel.X, 0, vel.Z).Magnitude
    local airborne = hum.FloorMaterial == Enum.Material.Air
    local info = {
        root = hrp,
        head = char:FindFirstChild("Head"),
        torso = char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso"),
        feet = footPoint(), airborne = airborne, moving = speed > 2,
    }

    local c1, c2 = themeColors()
    for name, def in pairs(SETS) do
        if CFG.fx[name] then
            local set = FX.sets[name]
            if not set or not set[1].Parent then
                FX.destroySet(name)
                set = {}
                for i = 1, def.count do set[i] = def.make(i, c1, c2) end
                FX.sets[name] = set
            end
            for i, p in ipairs(set) do
                if not THEMES[CFG.theme][2] then p.Color = i % 2 == 0 and c1 or c2 end
                def.update(i, p, FX.clock, info)
            end
        else
            FX.destroySet(name)
        end
    end

    if FX.highlight and FX.highlight.Parent then
        local hit = S.hitTimer > 0
        FX.highlight.OutlineColor = hit and Color3.fromRGB(255, 255, 255) or c1
        FX.highlight.FillColor = c2
        FX.highlight.FillTransparency = hit and 0.5 or (0.86 + sin(FX.clock * 3) * 0.05)
    end

    -- phân thân khi chạy nhanh hoặc đang ra đòn
    FX.ghostClock = FX.ghostClock - dt
    local act = S.action
    local fighting = act == "flip" or act == "kick" or act == "tornado" or act == "punch" or act == "slash"
    if FX.ghostClock <= 0 and (speed > 13 or fighting or S.flipTimer > 0) then
        FX.ghostClock = ({ 0.2, 0.12, 0.08 })[CFG.quality]
        FX.ghost()
    end

    -- bụi theo bước chân
    if fxEnabled("dust") and not airborne and speed > 4 then
        local side = sin(S.gait) >= 0 and 1 or -1
        if S.gait ~= 0 and side ~= FX.stepSide then
            FX.stepSide = side
            FX.burst(info.feet + hrp.CFrame.RightVector * (side * 0.6), 4, 3.5, 0.3, 0.35)
        end
    end

    -- vệt gió
    FX.windClock = FX.windClock - dt
    if fxEnabled("wind") and speed > 12 and FX.windClock <= 0 then
        FX.windClock = ({ 0.14, 0.07, 0.04 })[CFG.quality]
        local dir = Vector3.new(vel.X, 0, vel.Z).Unit
        local start = hrp.Position + Vector3.new(math.random() * 6 - 3, math.random() * 5 - 2.5, math.random() * 6 - 3)
        local p = fxPart(Vector3.new(0.07, 0.07, 3), c1, 0.35)
        spawnFx(p, 0.25, function(part, k)
            local pos = start - dir * (k * 6)
            part.CFrame = CFrame.lookAt(pos, pos + dir)
            part.Transparency = 0.35 + 0.65 * k
        end)
    end

    -- sóng âm khi Gầm / Gồng lực
    FX.ringClock = FX.ringClock - dt
    if FX.ringClock <= 0 then
        if act == "roar" and S.actionT % 2.4 > 0.4 and S.actionT % 2.4 < 1.85 then
            FX.ringClock = 0.22
            FX.ring(hrp.Position + Vector3.new(0, 1.2, 0), 1, 10, 0.5, 0.25)
        elseif act == "power" then
            local release = S.actionT % 3.4 >= 2.2
            FX.ringClock = release and 0.2 or 0.45
            FX.ring(info.feet, release and 1 or 5, release and 12 or 1.2, 0.45, 0.3)
            FX.burst(info.feet, release and 10 or 5, release and 12 or 6, 0.34, 0.6)
        end
    end
end

function FX.clear()
    for _, e in ipairs(FX.live) do pcall(function() e.part:Destroy() end) end
    FX.live = {}
    local keep = S.fxOn
    S.fxOn = false
    FX.rebuild()
    S.fxOn = keep
    if FX.folder then pcall(function() FX.folder:Destroy() end) end
    FX.folder = nil
end

--=====================================================================
-- 7. CAMERA
--=====================================================================
local Cam = { saved = nil, fovBase = nil }

local function camera() return Workspace.CurrentCamera end

local function saveCamera()
    local cam = camera()
    if Cam.saved or not cam then return end
    Cam.saved = {
        mode = LP.CameraMode,
        minZoom = LP.CameraMinZoomDistance,
        maxZoom = LP.CameraMaxZoomDistance,
        type = cam.CameraType,
    }
end

local function setZoom(minZ, maxZ)
    -- hạ min trước để không bao giờ min > max
    LP.CameraMinZoomDistance = 0.5
    LP.CameraMaxZoomDistance = maxZ
    LP.CameraMinZoomDistance = minZ
end

function Cam.restore()
    local s = Cam.saved
    if not s then return end
    Cam.saved = nil
    pcall(function()
        LP.CameraMode = s.mode
        setZoom(s.minZoom, s.maxZoom)
        if camera() then camera().CameraType = s.type end
    end)
end

function Cam.setMode(mode)
    if mode == "game" then
        Cam.restore()
    else
        saveCamera()
    end
    S.camMode = mode
end

local function isFirstPerson(cam)
    if S.camMode == "first" then return true end
    if S.camMode == "third" then return false end
    -- camera game ở ngôi 1: sát điểm nhìn (không phụ thuộc đầu đang ở đâu)
    return (cam.CFrame.Position - cam.Focus.Position).Magnitude < 1.5
end

local function setOffset(target, dt)
    local hum = S.hum
    if not hum then return end
    local old = S.camApplied or Vector3.zero
    local new = old:Lerp(target, damp(14, dt))
    if target.Magnitude == 0 and new.Magnitude < 0.003 then new = Vector3.zero end
    if (new - old).Magnitude > 0 then
        hum.CameraOffset = hum.CameraOffset - old + new -- cộng thêm, giữ shift-lock của game
    end
    S.camApplied = new
end

function Cam.resetOffset()
    if S.camApplied and S.hum then
        pcall(function() S.hum.CameraOffset = S.hum.CameraOffset - S.camApplied end)
    end
    S.camApplied = nil
end

-- Chạy NGAY TRƯỚC camera của game
function Cam.before(dt)
    local cam, hum, hrp, char = camera(), S.hum, S.hrp, S.char
    if not (cam and hum and hrp and hrp.Parent and char) then return end
    dt = min(dt, 0.05)

    if S.camMode ~= "game" then
        saveCamera()
        if CFG.forceCam and cam.CameraType == Enum.CameraType.Scriptable then
            cam.CameraType = Enum.CameraType.Custom
            cam.CameraSubject = hum
        end
        -- game có thể ghi đè liên tục -> đặt lại khi lệch
        if S.camMode == "first" then
            if LP.CameraMode ~= Enum.CameraMode.LockFirstPerson then
                LP.CameraMode = Enum.CameraMode.LockFirstPerson
            end
        else
            if LP.CameraMode ~= Enum.CameraMode.Classic then
                LP.CameraMode = Enum.CameraMode.Classic
            end
            if LP.CameraMaxZoomDistance ~= CFG.dist or LP.CameraMinZoomDistance ~= CFG.dist then
                setZoom(CFG.dist, CFG.dist)
            end
        end
    end

    local head = char:FindFirstChild("Head")
    local first = isFirstPerson(cam)
    S.isFirst = first
    local driving = S.master > 0.5 and (S.stance or S.action)
    local target = Vector3.zero

    if first and (S.camMode == "first" or S.master > 0.05) then
        if CFG.fpFollow and head and S.master > 0.05 and S.action ~= "flip" and S.action ~= "tornado"
            and S.flipTimer <= 0 then
            -- mắt bám theo đầu: bò thì nhìn sát đất, nhảy múa thì lắc lư
            local rel = hrp.CFrame:PointToObjectSpace(head.Position)
            local eye = Vector3.new(0, S.isR15 and 1.5 or 1.5, 0)
            local d = rel - eye
            target = Vector3.new(clamp(d.X, -2, 2), clamp(d.Y, -3.5, 2), clamp(d.Z, -2.5, 2)) * S.master
        end
        local look = hrp.CFrame:VectorToObjectSpace(cam.CFrame.LookVector)
        local flat = Vector3.new(look.X, 0, look.Z)
        if flat.Magnitude > 0.01 then target = target + flat.Unit * CFG.fpForward end
    elseif not first then
        if driving and S.actionCam then target = S.actionCam end
        if S.camMode == "third" then
            local right = hrp.CFrame:VectorToObjectSpace(cam.CFrame.RightVector)
            target = target + right * CFG.shoulder + Vector3.new(0, CFG.height, 0)
        end
    end

    if CFG.shake and S.shakeAmp > 0.005 then
        local a = S.shakeAmp
        target = target + Vector3.new((math.random() - 0.5) * 2 * a, (math.random() - 0.5) * 2 * a, 0)
    end
    S.shakeAmp = S.shakeAmp * math.exp(-7 * dt)

    setOffset(target, dt)

    -- Góc rộng (FOV)
    local speed = Vector3.new(hrp.AssemblyLinearVelocity.X, 0, hrp.AssemblyLinearVelocity.Z).Magnitude
    local kick = (CFG.sprintFov and speed > 12) and 10 or 0
    if not S.viewOff and (CFG.fov > 0 or CFG.sprintFov) then
        if not Cam.fovBase then Cam.fovBase = cam.FieldOfView end
        local goal = (CFG.fov > 0 and CFG.fov or Cam.fovBase) + kick
        cam.FieldOfView = cam.FieldOfView + (goal - cam.FieldOfView) * damp(10, dt)
    elseif Cam.fovBase then
        cam.FieldOfView = Cam.fovBase
        Cam.fovBase = nil
    end
end

-- Chạy SAU camera của game: hiện thân/tay ở góc nhìn thứ nhất
function Cam.after()
    local cam, char = camera(), S.char
    if not (cam and char and CFG.fpBody) then return end
    if not (S.camMode == "first" or S.master > 0.05) or not isFirstPerson(cam) then return end
    for _, p in ipairs(char:GetChildren()) do
        if p:IsA("BasePart") and p.Name ~= "Head" and BODY_PARTS[p.Name] then
            p.LocalTransparencyModifier = 0
        end
    end
end

--=====================================================================
-- 8. BỘ MÁY ANIMATION
--=====================================================================
local UI = { open = false, tab = "stance", binds = {}, refresh = function() end }

local PASS_STATES = {}
for _, n in ipairs({ "Dead", "Physics", "Ragdoll", "FallingDown", "GettingUp", "PlatformStanding" }) do
    PASS_STATES[Enum.HumanoidStateType[n]] = true
end

local function preAnimation()
    for _, j in pairs(S.joints) do
        if j.dirty then
            j.dirty = false
            pcall(function() j.inst.Transform = CFrame.new() end)
        end
    end
end

local function startAction(id)
    S.action, S.actionT = id, 0
    S.twitchBurst, S.twitchPose = 0, nil
end

local function stopAction()
    S.action = nil
    S.uiDirty = true
end

-- Lớp cộng thêm: nghiêng khi cua, đầu nhìn theo camera, thở, ngó quanh
local function additiveLayers(c, hrp, vel, dt, grounded)
    local layer = {}
    local look = hrp.CFrame.LookVector
    local roll, pitch = 0, 0
    if CFG.lean and S.lastLook and grounded and dt > 0 then
        local a, b = S.lastLook, look
        local yawRate = (a.Z * b.X - a.X * b.Z) / dt
        local right = hrp.CFrame.RightVector
        local side = vel.X * right.X + vel.Z * right.Z
        local fwd = vel.X * look.X + vel.Z * look.Z
        local accel = (fwd - S.lastFwd) / dt
        S.lastFwd = fwd
        roll = clamp(yawRate * fwd * 0.45 - side * 0.5, -18, 18)
        pitch = clamp(-accel * 0.12, -12, 9)
    end
    S.lastLook = look
    S.roll = S.roll + (roll - S.roll) * damp(7, dt)
    S.pitch = S.pitch + (pitch - S.pitch) * damp(6, dt)
    local breathe = c.still and sin(c.t * 2) * 1.6 or 0
    if CFG.lean then
        layer.Root = rad(S.pitch, 0, S.roll)
        layer.Waist = rad(breathe, 0, S.roll * 0.3)
    end

    if not S.action then
        local yaw, up = 0, 0
        local cam = camera()
        if CFG.look and cam then
            local v = hrp.CFrame:VectorToObjectSpace(cam.CFrame.LookVector)
            if v.Z < 0.35 then
                yaw = clamp(math.deg(math.atan2(-v.X, -v.Z)), -55, 55) * 0.6
                up = clamp(math.deg(math.asin(clamp(v.Y, -1, 1))), -35, 35) * 0.6
            end
        end
        if S.stillTime > 6 then -- đứng lâu: ngó nghiêng xung quanh
            yaw = yaw + sin((S.stillTime - 6) * 0.9) * 34
        end
        S.lookYaw = (S.lookYaw or 0) + (yaw - (S.lookYaw or 0)) * damp(8, dt)
        S.lookUp = (S.lookUp or 0) + (up - (S.lookUp or 0)) * damp(8, dt)
        layer.Neck = rad(S.lookUp, S.lookYaw, 0)
    end
    return layer
end

local function step(dt)
    local hum, hrp = S.hum, S.hrp
    if not (hum and hum.Parent and hrp and hrp.Parent) then return end
    dt = min(dt, 0.05)

    if S.rigDirty then
        S.rigDirty, S.rescan = false, false
        scanRig()
        FX.rebuild()
        S.uiDirty = true
    elseif S.rescan then
        S.rescan = false
        scanRig()
        if S.jointNum > 0 then S.uiDirty = true end
    end

    for _, k in ipairs({ "hitTimer", "landTimer", "heavyTimer", "flipTimer", "swingTimer" }) do
        if S[k] > 0 then S[k] = max(0, S[k] - dt) end
    end

    local state = hum:GetState()
    local seated = hum.Sit or state == Enum.HumanoidStateType.Seated
    local climbing = state == Enum.HumanoidStateType.Climbing
    local swimming = state == Enum.HumanoidStateType.Swimming
    local special = seated or climbing or swimming
    local passed = hum.Health <= 0 or PASS_STATES[state] == true or (special and not CFG.stateAnims)
    local enabled = S.stance ~= nil or S.action ~= nil
    local drive = enabled and not passed and S.jointNum > 0

    local vel = hrp.AssemblyLinearVelocity
    local speed = Vector3.new(vel.X, 0, vel.Z).Magnitude
    local moving = hum.MoveDirection.Magnitude > 0.06 and speed > 1.2

    local airborne = not passed and not special and (state == Enum.HumanoidStateType.Jumping
        or state == Enum.HumanoidStateType.Freefall
        or hum.FloorMaterial == Enum.Material.Air)
    local def = S.stance and STANCE_BY_ID[S.stance]
    local floating = def and def.float

    if airborne then
        if not S.jumped and S.airTime < 0.2 and vel.Y > 8 and not floating then
            S.jumped = true
            FX.jump()
            if CFG.jumpFlip and enabled and not S.action and moving then S.flipTimer = 0.62 end
        end
        S.airTime = S.airTime + dt
        S.fallSpeed = max(S.fallSpeed, -vel.Y)
    else
        if S.airTime > 0.25 and not passed and not special and not floating then
            S.flipTimer = 0
            local heavy = S.fallSpeed > 80
            FX.land(heavy)
            if CFG.react and enabled then
                if heavy then
                    S.heavyTimer, S.shakeAmp = 0.6, 0.7
                else
                    S.landTimer = 0.24
                end
            end
        end
        S.airTime, S.fallSpeed, S.jumped = 0, 0, false
    end

    local sdt = dt * CFG.speed
    S.t = S.t + sdt
    S.stillTime = (moving or airborne or S.action) and 0 or (S.stillTime + dt)
    local goal = moving and clamp(speed / 16, 0.35, 1.4) or 0
    S.moveAlpha = S.moveAlpha + (goal - S.moveAlpha) * damp(11, dt)

    local act = S.action and ACTION_BY_ID[S.action]
    local freq = (act and act.freq) or (def and def.freq) or 9
    if moving or S.moveAlpha > 0.02 then
        S.gait = (S.gait + sdt * freq * max(1, S.moveAlpha)) % (pi * 2)
    end
    if climbing then S.climbPhase = (S.climbPhase + dt * vel.Y * 0.9) % (pi * 2) end

    if act then
        S.actionT = S.actionT + sdt
        local cancel = act.stop and (moving or airborne) and S.actionT > 0.25
        if cancel or passed or (act.dur and S.actionT >= act.dur) then
            stopAction()
            act = nil
            drive = S.stance ~= nil and not passed and S.jointNum > 0
        end
    end

    S.master = S.master + ((drive and 1 or 0) - S.master) * damp(14, dt)

    local k = 1
    if S.isR15 then k = clamp(hum.HipHeight / 2, 0.5, 2) end
    local c = {
        t = S.t, dt = sdt, at = S.actionT, k = k, r15 = S.isR15,
        m = clamp(S.moveAlpha, 0, 1), still = not moving and not airborne and not special,
    }

    local pose, rate, camOff = {}, 13, nil
    if drive then
        -- 1) lớp nền: trạng thái đặc biệt > trên không > đáp đất > dáng
        if swimming then
            pose, rate = poseSwim(c, moving or abs(vel.Y) > 3)
        elseif climbing then
            pose, rate = poseClimb()
        elseif seated then
            pose, rate = poseSit(c)
        elseif S.flipTimer > 0 then
            c.at = 0.62 - S.flipTimer
            c.at = c.at * (0.85 / 0.62)
            pose, rate = ACTION_BY_ID.flip.pose(c)
            c.at = S.actionT
        elseif airborne and S.airTime > 0.08 and not floating and CFG.react then
            pose, rate = poseAir(c, vel.Y)
        elseif S.heavyTimer > 0 and not moving then
            pose, rate = poseHeavy(c)
        elseif S.landTimer > 0 then
            pose, rate = poseLand(c, sin((S.landTimer / 0.24) * pi))
        elseif def then
            pose, camOff = def.pose(c)
        end
        pose = expand(pose)

        -- 2) hành động chồng lên
        if act and not special then
            local p, r, cam = act.pose(c)
            p = expand(p)
            if act.full then
                pose, camOff = p, cam
            else
                for name, cf in pairs(p) do pose[name] = cf end
                if cam then camOff = cam end
            end
            rate = r or rate
        end

        -- 3) đang cầm đồ: nhường tay phải cho game, trừ lúc vung
        if S.tool and not act then
            if S.swingTimer > 0 and CFG.toolSwing then
                local p, r = poseSwing(1 - S.swingTimer / 0.42, S.swingSide)
                for name, cf in pairs(expand(p)) do pose[name] = cf end
                rate = r
            elseif CFG.toolFriendly then
                pose.RightShoulder, pose.RightElbow, pose.RightWrist = nil, nil, nil
            end
        end

        if not S.isR15 then pose = toR6(pose) end
    end
    S.actionCam = camOff

    -- Lớp cộng thêm
    local full = act and act.full
    local layerOn = drive and not full and not special
    S.addW = S.addW + ((layerOn and 1 or 0) - S.addW) * damp(10, dt)
    local layer = nil
    if S.addW > 0.002 then
        layer = additiveLayers(c, hrp, vel, dt, not airborne)
        if not S.isR15 then layer = toR6(layer) end
    else
        S.lastLook = nil
    end

    local hit = nil
    if S.hitTimer > 0 and drive and CFG.react then
        hit = poseHit(sin((S.hitTimer / 0.3) * pi))
        if not S.isR15 then hit = toR6(hit) end
    end

    S.moveState = passed and "Nhường game" or swimming and "Bơi" or climbing and "Leo"
        or seated and "Ngồi" or airborne and (vel.Y > 0 and "Nhảy" or "Rơi")
        or S.heavyTimer > 0 and "Đáp mạnh" or moving and (speed > 12 and "Chạy" or "Đi") or "Đứng"

    if not enabled and S.master < 0.002 and S.addW < 0.002 then
        S.master, S.addW = 0, 0
        for _, j in pairs(S.joints) do j.w, j.cur = 0, CFrame.new() end
        return
    end

    local wAlpha = damp(14, dt)
    local identity = CFrame.new()
    for name, j in pairs(S.joints) do
        local inst = j.inst
        local base = inst.Transform
        local target = pose[name]

        if target then
            if j.w < 0.01 then j.cur = j.fix * base * j.fixInv end
            j.cur = j.cur:Lerp(target, damp(rate or 13, dt))
            j.w = j.w + (1 - j.w) * wAlpha
        elseif drive then
            j.w = j.w * (1 - wAlpha)
        end

        local weight = j.w * S.master
        local extra = hit and hit[name]
        local add = layer and layer[name]
        if weight > 0.001 or extra or add then
            local out = base
            if weight > 0.001 then out = base:Lerp(j.fixInv * j.cur * j.fix, weight) end
            if add then out = out * (j.fixInv * identity:Lerp(add, S.addW) * j.fix) end
            if extra then out = out * (j.fixInv * extra * j.fix) end
            inst.Transform = out
            j.dirty = true
        end
    end
end

--=====================================================================
-- 9. GẮN NHÂN VẬT
--=====================================================================
local function unbindChar()
    S.generation = S.generation + 1
    disconnectAll(charConns)
    preAnimation()
    Cam.resetOffset()
    FX.clear()
    S.char, S.hum, S.hrp, S.tool = nil, nil, nil, nil
    S.joints, S.jointNum, S.jointKind = {}, 0, "?"
end

local hooked = setmetatable({}, { __mode = "k" })

local function onTool(tool)
    S.tool = tool
    if hooked[tool] == S.generation then return end
    hooked[tool] = S.generation
    track(charConns, tool.Activated, function()
        if S.tool == tool and S.swingTimer <= 0 then
            S.swingTimer = 0.42
            S.swingSide = -S.swingSide
        end
    end)
end

local function bindChar(char)
    unbindChar()
    S.binding = char
    local gen = S.generation
    local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 10)
    local hrp = char:FindFirstChild("HumanoidRootPart") or (hum and hum.RootPart)
        or char:WaitForChild("HumanoidRootPart", 10)
    if not alive or gen ~= S.generation then return end
    if not (hum and hrp) then
        S.binding = nil -- để bộ canh chừng thử lại
        return
    end

    S.char, S.hum, S.hrp = char, hum, hrp
    S.lastHealth = hum.Health
    S.master, S.addW, S.moveAlpha, S.airTime, S.fallSpeed = 0, 0, 0, 0, 0
    S.landTimer, S.heavyTimer, S.hitTimer, S.flipTimer, S.swingTimer = 0, 0, 0, 0, 0
    S.lastLook = nil

    scanRig()
    FX.rebuild()

    local function onTreeChange(d)
        if d:IsA("Motor6D") or d:IsA("AnimationConstraint")
            or (d:IsA("BasePart") and BODY_PARTS[d.Name]) then
            S.rigDirty = true
        end
    end
    track(charConns, char.DescendantAdded, onTreeChange)
    track(charConns, char.DescendantRemoving, onTreeChange)

    track(charConns, char.ChildAdded, function(d) if d:IsA("Tool") then onTool(d) end end)
    track(charConns, char.ChildRemoved, function(d) if S.tool == d then S.tool = nil end end)
    local held = char:FindFirstChildOfClass("Tool")
    if held then onTool(held) end

    track(charConns, hum:GetPropertyChangedSignal("Health"), function()
        local cur = hum.Health
        if cur < S.lastHealth and cur > 0 then
            if CFG.react and (S.stance or S.action) then S.hitTimer = 0.3 end
            FX.hit()
        end
        S.lastHealth = cur
    end)
    UI.refresh()
end

--=====================================================================
-- 10. ĐIỀU KHIỂN
--=====================================================================
local function setStance(id)
    if S.action then
        stopAction()
        S.stance = id
    elseif S.stance == id then
        S.stance = nil
    else
        S.stance = id
    end
    if S.stance then S.lastStance = S.stance end
end

local function toggleAction(id)
    if S.action == id then stopAction() else startAction(id) end
end

local function setFx(on)
    S.fxOn = on
    FX.rebuild()
end

local function isAnyOn() return S.stance ~= nil or S.action ~= nil or S.fxOn end

local function stopAll()
    S.stance, S.action = nil, nil
    S.hitTimer, S.landTimer, S.heavyTimer, S.flipTimer, S.shakeAmp = 0, 0, 0, 0, 0
    setFx(false)
    Cam.setMode("game")
    S.viewOff = true -- trả cả FOV về mặc định của game
end

local function quickToggle()
    if isAnyOn() then
        stopAll()
    else
        S.stance = S.lastStance
        setFx(true)
    end
end

local FX_LIST = {
    { "outline", "Viền sáng" }, { "trails", "Vệt tay chân" }, { "sparks", "Hạt + ánh sáng" },
    { "wings", "Đôi cánh" }, { "halo", "Vầng hào quang" }, { "horns", "Sừng quỷ" },
    { "orbs", "Cầu năng lượng" }, { "circle", "Vòng ma pháp" }, { "ghosts", "Phân thân" },
    { "dust", "Bụi bước chân" }, { "shock", "Sóng nhảy/đáp" }, { "wind", "Vệt gió" },
}

local PRESETS = {
    { "Quỷ dữ",     1, { outline = 1, trails = 1, sparks = 1, horns = 1, circle = 1, ghosts = 1, dust = 1, shock = 1 } },
    { "Thiên thần", 4, { outline = 1, sparks = 1, wings = 1, halo = 1, shock = 1, dust = 1 } },
    { "Ninja",      3, { trails = 1, ghosts = 1, dust = 1, shock = 1, wind = 1 } },
    { "Tối đa",     7, { outline = 1, trails = 1, sparks = 1, wings = 1, halo = 1, horns = 1, orbs = 1,
                         circle = 1, ghosts = 1, dust = 1, shock = 1, wind = 1 } },
}

local function applyPreset(preset)
    CFG.theme = preset[2]
    for _, item in ipairs(FX_LIST) do
        CFG.fx[item[1]] = preset[3][item[1]] ~= nil
    end
    setFx(true)
end

--=====================================================================
-- 11. GIAO DIỆN
--=====================================================================
local COL = {
    bg = Color3.fromRGB(14, 12, 20), row = Color3.fromRGB(36, 32, 48),
    on = Color3.fromRGB(178, 36, 66), accent = Color3.fromRGB(255, 82, 108),
    text = Color3.fromRGB(246, 243, 248), sub = Color3.fromRGB(178, 166, 186),
}

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end

local function corner(obj, r) mk("UICorner", { CornerRadius = UDim.new(0, r) }, obj) end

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
            if old and old ~= gui then old:Destroy() end
            gui.Parent = parent
        end)
        if ok and gui.Parent == parent then return true end
    end
    return false
end

local function frameSize(frame)
    return frame.Size.X.Offset * CFG.scale, frame.Size.Y.Offset * CFG.scale
end

local function clampToScreen(frame)
    local vp = UI.gui.AbsoluteSize
    if vp.X <= 0 or vp.Y <= 0 then return end
    local w, h = frameSize(frame)
    local p = frame.Position
    frame.Position = UDim2.fromOffset(
        clamp(p.X.Offset, 0, max(0, vp.X - w)), clamp(p.Y.Offset, 0, max(0, vp.Y - h)))
end

local drag = nil

local function attachDrag(frame, handle, onTap)
    track(coreConns, handle.InputBegan, function(input)
        if drag then
            local st = drag.input.UserInputState
            if st ~= Enum.UserInputState.End and st ~= Enum.UserInputState.Cancel then return end
        end
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            drag = { frame = frame, input = input, onTap = onTap,
                     from = input.Position, start = frame.Position, moved = 0 }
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
        drag.moved = max(drag.moved, d.Magnitude)
        if drag.moved > 10 then
            drag.frame.Position = UDim2.fromOffset(drag.start.X.Offset + d.X, drag.start.Y.Offset + d.Y)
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

local PANEL_W, PANEL_MAX_H = 320, 372

local function buildUI()
    local gui = mk("ScreenGui", {
        Name = "MonsterAnimUI_v5", ResetOnSpawn = false, IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 9998,
    })
    if not mountGui(gui) then
        warn("[MonsterSuite] Không tạo được UI")
        return
    end
    UI.gui = gui
    local binds = UI.binds

    local function textBtn(parent, text, x, y, w, h, bg)
        local b = mk("TextButton", {
            Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(x, y),
            BackgroundColor3 = bg or COL.row, BorderSizePixel = 0, Font = Enum.Font.GothamBold,
            Text = text, TextSize = 12, TextColor3 = COL.text, AutoButtonColor = true,
        }, parent)
        corner(b, 8)
        return b
    end

    local function label(parent, text, x, y, w, h, size, color)
        return mk("TextLabel", {
            Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(x, y),
            BackgroundTransparency = 1, Font = Enum.Font.GothamBold, Text = text,
            TextSize = size or 12, TextColor3 = color or COL.sub, TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, parent)
    end

    ---------------- thanh nổi ----------------
    local dock = mk("Frame", {
        Name = "ActivationDock", Size = UDim2.fromOffset(170, 46),
        Position = UDim2.fromOffset(18, 72), BackgroundColor3 = COL.bg,
        BackgroundTransparency = 0.06, BorderSizePixel = 0, Active = true,
    }, gui)
    corner(dock, 23)
    mk("UIStroke", { Color = COL.accent, Transparency = 0.2, Thickness = 1.8 }, dock)
    local dockScale = mk("UIScale", { Scale = CFG.scale }, dock)
    local btnMenu = textBtn(dock, "MENU", 5, 5, 54, 36)
    local btnQuick = textBtn(dock, "BẬT", 63, 5, 68, 36)
    local btnStop = textBtn(dock, "X", 135, 5, 30, 36, Color3.fromRGB(70, 26, 38))

    local status = mk("TextLabel", {
        Name = "Status", Size = UDim2.fromOffset(170, 18), Position = UDim2.fromOffset(0, 49),
        BackgroundTransparency = 1, Font = Enum.Font.GothamBold, Text = "", TextSize = 11,
        TextColor3 = COL.text, TextStrokeTransparency = 0.4,
    }, dock)

    ---------------- bảng chính ----------------
    local panel = mk("Frame", {
        Name = "MonsterPanel", Size = UDim2.fromOffset(PANEL_W, PANEL_MAX_H),
        Position = UDim2.fromOffset(18, 140), BackgroundColor3 = COL.bg,
        BackgroundTransparency = 0.04, BorderSizePixel = 0, Visible = false, Active = true,
    }, gui)
    corner(panel, 14)
    mk("UIStroke", { Color = COL.accent, Transparency = 0.25, Thickness = 1.5 }, panel)
    local panelScale = mk("UIScale", { Scale = CFG.scale }, panel)

    local title = label(panel, "MONSTER SUITE  v5.0", 14, 4, 250, 26, 14, COL.accent)
    title.Active = true
    attachDrag(panel, title, nil)
    local closeBtn = textBtn(panel, "–", PANEL_W - 40, 6, 32, 24)

    local TABS = {
        { "stance", "DÁNG" }, { "action", "HÀNH ĐỘNG" }, { "fx", "HIỆU ỨNG" },
        { "cam", "CAMERA" }, { "set", "CÀI ĐẶT" },
    }
    local pages = {}
    local tabW = { 50, 82, 68, 58, 58 }
    local tx = 4
    for i, info in ipairs(TABS) do
        local id = info[1]
        local tab = textBtn(panel, info[2], tx, 34, tabW[i] - 2, 28)
        tab.TextSize = 10
        tx = tx + tabW[i]
        local page = mk("ScrollingFrame", {
            Name = "Page_" .. id, Size = UDim2.fromOffset(PANEL_W - 12, PANEL_MAX_H - 92),
            Position = UDim2.fromOffset(6, 68), BackgroundTransparency = 1, BorderSizePixel = 0,
            ScrollBarThickness = 4, ScrollBarImageColor3 = COL.accent,
            ScrollingDirection = Enum.ScrollingDirection.Y, Visible = false,
        }, panel)
        pages[id] = page
        track(coreConns, tab.Activated, function()
            UI.tab = id
            UI.refresh()
        end)
        binds[#binds + 1] = function()
            tab.BackgroundColor3 = UI.tab == id and COL.on or COL.row
            page.Visible = UI.tab == id
        end
    end
    local info = label(panel, "", 12, PANEL_MAX_H - 22, PANEL_W - 24, 18, 10)

    local function press(b, fn)
        track(coreConns, b.Activated, function()
            fn()
            saveConfig()
            UI.refresh()
        end)
    end

    -- Lưới 2 cột; trả về y kế tiếp
    local function grid(page, y, items, make)
        for i, item in ipairs(items) do
            local col = (i - 1) % 2
            make(page, item, 4 + col * 150, y + floor((i - 1) / 2) * 40, 144, 36)
        end
        return y + floor((#items + 1) / 2) * 40
    end

    local function toggle(page, text, x, y, w, h, get, set)
        local b = textBtn(page, text, x, y, w, h)
        press(b, function() set(not get()) end)
        binds[#binds + 1] = function()
            local on = get()
            b.BackgroundColor3 = on and COL.on or COL.row
            b.Text = (on and "✓ " or "") .. text
        end
        return b
    end

    local function cfgToggle(page, y, text, key, after)
        toggle(page, text, 4, y, 294, 32, function() return CFG[key] end, function(v)
            CFG[key] = v
            if after then after() end
        end)
        return y + 36
    end

    local function stepper(page, y, text, get, set, lo, hi, inc, fmt)
        local lbl = label(page, "", 10, y, 180, 32, 12, COL.text)
        local minus = textBtn(page, "−", 194, y, 48, 32)
        local plus = textBtn(page, "+", 250, y, 48, 32)
        local function change(d)
            set(clamp(floor((get() + d) / inc + 0.5) * inc, lo, hi))
        end
        press(minus, function() change(-inc) end)
        press(plus, function() change(inc) end)
        binds[#binds + 1] = function() lbl.Text = text .. ": " .. fmt(get()) end
        return y + 36
    end

    local function header(page, y, text)
        label(page, text, 6, y, 290, 18, 11)
        return y + 20
    end

    local function finish(page, y) page.CanvasSize = UDim2.fromOffset(0, y + 6) end

    ---------------- tab DÁNG ----------------
    local page = pages.stance
    local y = header(page, 0, "Chọn 1 dáng — áp dụng cho đứng, đi, chạy, nhảy, đáp")
    y = grid(page, y, STANCES, function(pg, def, x, yy, w, h)
        local b = textBtn(pg, def.label, x, yy, w, h)
        press(b, function() setStance(def.id) end)
        binds[#binds + 1] = function()
            b.BackgroundColor3 = S.stance == def.id and COL.on or COL.row
        end
    end)
    finish(page, y)

    ---------------- tab HÀNH ĐỘNG ----------------
    page = pages.action
    y = header(page, 0, "Bấm lần nữa để dừng")
    y = grid(page, y, ACTIONS, function(pg, def, x, yy, w, h)
        local b = textBtn(pg, def.label, x, yy, w, h)
        press(b, function() toggleAction(def.id) end)
        binds[#binds + 1] = function()
            b.BackgroundColor3 = S.action == def.id and COL.on or COL.row
        end
    end)
    finish(page, y)

    ---------------- tab HIỆU ỨNG ----------------
    page = pages.fx
    toggle(page, "HIỆU ỨNG (tổng)", 4, 0, 294, 36, function() return S.fxOn end, setFx)
    y = header(page, 42, "Bộ có sẵn")
    y = grid(page, y, PRESETS, function(pg, preset, x, yy, w, h)
        press(textBtn(pg, preset[1], x, yy, w, h), function() applyPreset(preset) end)
    end)
    y = header(page, y + 4, "Từng hiệu ứng")
    y = grid(page, y, FX_LIST, function(pg, item, x, yy, w, h)
        toggle(pg, item[2], x, yy, w, h, function() return CFG.fx[item[1]] end, function(v)
            CFG.fx[item[1]] = v
            if v then S.fxOn = true end
            FX.rebuild()
        end)
    end)
    y = stepper(page, y + 4, "Màu", function() return CFG.theme end, function(v)
        CFG.theme = v
        FX.rebuild()
    end, 1, #THEMES, 1, function(v) return THEMES[v][1] end)
    y = stepper(page, y, "Độ dày hiệu ứng", function() return CFG.quality end, function(v)
        CFG.quality = v
        FX.rebuild()
    end, 1, 3, 1, function(v) return ({ "Nhẹ", "Vừa", "Cao" })[v] end)
    finish(page, y)

    ---------------- tab CAMERA ----------------
    page = pages.cam
    y = header(page, 0, "Góc nhìn")
    for i, m in ipairs({ { "game", "Theo game" }, { "first", "Ngôi 1" }, { "third", "Ngôi 3" } }) do
        local b = textBtn(page, m[2], 4 + (i - 1) * 100, y, 94, 36)
        press(b, function()
            S.viewOff = false
            Cam.setMode(m[1])
        end)
        binds[#binds + 1] = function()
            b.BackgroundColor3 = S.camMode == m[1] and COL.on or COL.row
        end
    end
    y = y + 42
    local function num(key) return function() return CFG[key] end, function(v) CFG[key] = v end end
    local function row(yy, text, key, lo, hi, inc, fmt)
        local get, set = num(key)
        return stepper(page, yy, text, get, function(v)
            S.viewOff = false
            set(v)
        end, lo, hi, inc, fmt)
    end
    local function one(v) return string.format("%.1f", v) end
    y = header(page, y, "Ngôi 3")
    y = row(y, "Khoảng cách", "dist", 4, 40, 2, one)
    y = row(y, "Lệch vai trái/phải", "shoulder", -3, 3, 0.5, one)
    y = row(y, "Nâng cao/thấp", "height", -2, 5, 0.5, one)
    y = header(page, y, "Ngôi 1")
    y = cfgToggle(page, y, "Thấy tay và thân", "fpBody")
    y = cfgToggle(page, y, "Mắt bám theo đầu (theo dáng)", "fpFollow")
    y = row(y, "Đẩy mắt ra trước", "fpForward", 0, 1.6, 0.2, one)
    y = header(page, y, "Chung")
    y = stepper(page, y, "Góc rộng FOV", function() return CFG.fov end, function(v)
        S.viewOff = false
        if v > 0 and v < 40 then v = (CFG.fov == 0) and 70 or 0 end
        CFG.fov = v
    end, 0, 120, 5, function(v) return v == 0 and "Theo game" or tostring(floor(v)) end)
    y = cfgToggle(page, y, "Mở rộng góc khi chạy nhanh", "sprintFov", function() S.viewOff = false end)
    y = cfgToggle(page, y, "Rung máy khi gầm / đáp mạnh", "shake")
    y = cfgToggle(page, y, "Ép camera (game dùng camera riêng)", "forceCam")
    finish(page, y)

    ---------------- tab CÀI ĐẶT ----------------
    page = pages.set
    y = stepper(page, 0, "Tốc độ animation", function() return CFG.speed end, function(v)
        CFG.speed = v
    end, 0.4, 3, 0.2, function(v) return string.format("%.1fx", v) end)
    y = cfgToggle(page, y, "Phản ứng nhảy / đáp / bị đánh", "react")
    y = cfgToggle(page, y, "Animation bơi / leo / ngồi", "stateAnims")
    y = cfgToggle(page, y, "Nghiêng người khi chạy, cua", "lean")
    y = cfgToggle(page, y, "Đầu nhìn theo camera", "look")
    y = cfgToggle(page, y, "Lộn vòng khi nhảy lúc chạy", "jumpFlip")
    y = cfgToggle(page, y, "Vung tay khi dùng đồ", "toolSwing")
    y = cfgToggle(page, y, "Cầm đồ: giữ tay phải theo game", "toolFriendly")
    y = cfgToggle(page, y, "Phím tắt PC (1-9, R)", "keys")
    y = stepper(page, y, "Cỡ giao diện", function() return CFG.scale end, function(v)
        CFG.scale = v
        dockScale.Scale, panelScale.Scale = v, v
        clampToScreen(dock)
    end, 0.7, 1.4, 0.1, function(v) return string.format("%d%%", floor(v * 100 + 0.5)) end)
    finish(page, y)

    ---------------- bố cục & làm mới ----------------
    local function layoutPanel()
        local vp = gui.AbsoluteSize
        if vp.X <= 0 or vp.Y <= 0 then return end
        local h = min(PANEL_MAX_H, max(220, (vp.Y - 12) / CFG.scale))
        panel.Size = UDim2.fromOffset(PANEL_W, h)
        for _, pg in pairs(pages) do pg.Size = UDim2.fromOffset(PANEL_W - 12, h - 92) end
        info.Position = UDim2.fromOffset(12, h - 22)
        local dx, dy = dock.Position.X.Offset, dock.Position.Y.Offset
        local w, ph = frameSize(panel)
        if dy + 70 * CFG.scale + ph <= vp.Y then
            panel.Position = UDim2.fromOffset(dx, dy + 70 * CFG.scale)
        else
            local x = dx + 178 * CFG.scale
            if x + w > vp.X then x = dx - w - 8 end
            panel.Position = UDim2.fromOffset(x, dy)
        end
        clampToScreen(panel)
    end

    function UI.setOpen(open)
        UI.open = open
        if open then layoutPanel() end
        panel.Visible = open
    end

    function UI.status()
        local who = S.action and ACTION_BY_ID[S.action].label
            or S.stance and STANCE_BY_ID[S.stance].label or "Tắt"
        status.Text = who .. " • " .. S.moveState
    end

    function UI.refresh()
        for _, fn in ipairs(binds) do fn() end
        btnMenu.BackgroundColor3 = UI.open and COL.on or COL.row
        btnQuick.BackgroundColor3 = isAnyOn() and COL.on or COL.row
        btnQuick.Text = isAnyOn() and "ĐANG BẬT" or "BẬT"
        if S.jointNum > 0 then
            info.Text = string.format("Rig %s • %d khớp %s", S.isR15 and "R15" or "R6", S.jointNum, S.jointKind)
        else
            info.Text = "Chưa thấy khớp: game dùng rig riêng, chỉ có hiệu ứng + camera"
        end
        UI.status()
    end

    attachDrag(dock, btnMenu, function() UI.setOpen(not UI.open) end)
    attachDrag(dock, btnQuick, quickToggle)
    attachDrag(dock, btnStop, stopAll)
    track(coreConns, closeBtn.Activated, function()
        UI.setOpen(false)
        UI.refresh()
    end)
    track(coreConns, gui:GetPropertyChangedSignal("AbsoluteSize"), function()
        clampToScreen(dock)
        if UI.open then layoutPanel() end
    end)
    initDragEvents()
end

--=====================================================================
-- 12. PHÍM TẮT & KHỞI ĐỘNG
--=====================================================================
local NUMBER_KEYS = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }

track(coreConns, UIS.InputBegan, function(input, processed)
    if processed or UIS:GetFocusedTextBox() then return end
    if input.KeyCode == Enum.KeyCode.RightShift then
        if UI.setOpen then UI.setOpen(not UI.open) UI.refresh() end
        return
    end
    if not CFG.keys then return end
    if input.KeyCode == Enum.KeyCode.R then
        stopAll()
        UI.refresh()
        return
    end
    for i, name in ipairs(NUMBER_KEYS) do
        if input.KeyCode == Enum.KeyCode[name] and STANCES[i + 1] then
            setStance(STANCES[i + 1].id)
            UI.refresh()
        end
    end
end)

local BIND_BEFORE, BIND_AFTER = "MonsterSuiteCamBefore", "MonsterSuiteCamAfter"

GLOBAL.MonsterSuiteCleanup = function()
    alive = false
    stopAll()
    unbindChar()
    disconnectAll(coreConns)
    pcall(function() RunService:UnbindFromRenderStep(BIND_BEFORE) end)
    pcall(function() RunService:UnbindFromRenderStep(BIND_AFTER) end)
    if UI.gui then pcall(function() UI.gui:Destroy() end) end
    GLOBAL.MonsterSuiteCleanup = nil
end

buildUI()
UI.refresh()

track(coreConns, RunService.PreAnimation, preAnimation)
track(coreConns, RunService.PreSimulation, step)

local priority = Enum.RenderPriority.Camera.Value
RunService:BindToRenderStep(BIND_BEFORE, priority - 1, Cam.before)
RunService:BindToRenderStep(BIND_AFTER, priority + 2, function(dt)
    Cam.after()
    FX.step(min(dt, 0.05))
end)

-- Canh chừng: game đổi nhân vật không báo, xoá UI, rig tải chậm...
track(coreConns, RunService.Heartbeat, function(dt)
    S.watchdog = S.watchdog + dt
    if S.uiDirty then
        S.uiDirty = false
        UI.refresh()
    end
    if S.watchdog < 0.25 then return end
    S.watchdog = 0
    if UI.status then UI.status() end
    local char = LP.Character
    if char and char ~= S.char and char ~= S.binding then
        task.spawn(bindChar, char)
    elseif S.char and S.jointNum == 0 then
        S.rescan = true
    end
    if UI.gui and not UI.gui.Parent then mountGui(UI.gui) end
end)

track(coreConns, LP.CharacterAdded, function(char)
    task.wait(0.35)
    if alive and LP.Character == char and S.binding ~= char then bindChar(char) end
end)
track(coreConns, LP.CharacterRemoving, function()
    S.binding = nil
    unbindChar()
end)

if LP.Character then task.spawn(bindChar, LP.Character) end
