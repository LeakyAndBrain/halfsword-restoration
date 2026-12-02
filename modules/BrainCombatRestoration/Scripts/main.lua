local response = require("LegacyJointResponse")
local fighterPath = "/Game/Character/Blueprints/Willie_BP.Willie_BP_C"
local aiPath = "/Game/Character/Blueprints/AI_BP.AI_BP_C"
local limbs = {
    {bone="upperarm_l", name="Arm L", health="Arm_L Health", broken="Arm L Broken", dislocated="Arm L Dislocated"},
    {bone="upperarm_r", name="Arm R", health="Arm_R Health", broken="Arm R Broken", dislocated="Arm R Dislocated"},
    {bone="calf_l", name="Leg L", health="Leg_L Health", broken="Leg L Broken", dislocated="Leg L Dislocated"},
    {bone="calf_r", name="Leg R", health="Leg_R Health", broken="Leg R Broken", dislocated="Leg R Dislocated"},
    {bone="neck_02", name="Neck", health="Neck Health", broken="Head Broken", dislocated="Neck Dislocated"},
    {bone="spine_04", name="Back", health="Back Health", broken="Back Broken", dislocated="Spine Dislocated"},
}
local statics, aiClass, fighterClass
local hooks, grip, responses, shouts = {}, {}, {}, {}
local yielded = {}
local sampleTime = 0

local function valid(object)
    return object and object:IsValid()
end

local function same(a, b)
    return valid(a) and valid(b) and a:GetAddress() == b:GetAddress()
end

local function clamp(value, min, max)
    return math.max(min, math.min(max, value))
end

local function length(vector)
    return math.sqrt(vector.X^2 + vector.Y^2 + vector.Z^2)
end

local function now(pawn)
    return statics:GetTimeSeconds(pawn)
end

local function alive(pawn)
    return valid(pawn) and pawn.DED == false
end

local function fighting(pawn)
    return alive(pawn) and pawn.Downed == false and pawn.Fallen == false
        and pawn["Give Up"] == false
end

local function armed(pawn)
    return valid(pawn["Weapon R"]) or valid(pawn["Weapon L"])
end

local function guarded(label, callback)
    local failed = false
    return function(...)
        if failed then return end
        local ok, err = pcall(callback, ...)
        if not ok then
            failed = true
            print(("[BrainCombatRestoration] %s fault: %s\n"):format(label, tostring(err)))
        end
    end
end

-- StopThatBlade previously handed the reaction to the fighter's controller.
-- Use the current controller's reset and defense inputs after a native threat check.
local function defendBlade(pawn)
    if not fighting(pawn) or pawn.Player ~= false or pawn["AI In Combat"] ~= true or not armed(pawn) then return end
    local ai = pawn.Controller
    if not valid(ai) or not ai:IsA(aiClass) or not same(ai["My Pawn"], pawn)
        or ai["Target Engaged"] ~= true or not fighting(ai.Target) or not armed(ai.Target)
        or pawn:GetDistanceTo(ai.Target) > 320 then return end
    local at, key = now(pawn), pawn:GetAddress()
    if responses[key] and at - responses[key] < 0.65 then return end
    responses[key] = at
    if ai["Attack Sequence"] > 0 then ai["Reset Attack"](ai) end
    ai["Attack Intent"] = math.min(ai["Attack Intent"], 0.25)
    ai["Defend Intent"] = math.max(ai["Defend Intent"], 0.75)
end

local function acceptThreat(context, _, _, immediate)
    local pawn = context:get()
    if immediate:get() == true and alive(pawn)
        and (pawn["Parrying R"] == true or pawn["Parrying L"] == true) then
        defendBlade(pawn)
    end
end

-- Keep the old shout's range and relative threat inputs. The current AI owns
-- fear decay, courage, and the decision to retreat or yield.
local function applyShout(ai, speaker)
    local listener = ai["My Pawn"]
    if not alive(listener) or listener["Give Up"] ~= false or listener.Consciousness <= 10
        or listener["AI In Combat"] ~= true or not same(ai.Target, speaker) or ai["Target Engaged"] ~= true
        or ai.Fearless ~= false or ai["Is Zombie?"] ~= false
        or not same(listener["HS Game Mode"], speaker["HS Game Mode"]) then return end
    local range = listener:GetDistanceTo(speaker)
    if range > 550 or not ai:LineOfSightTo(speaker, {X=0,Y=0,Z=0}, false) then return end
    local volume = 1 - range/550
    local armorRatio = (1 + speaker["AI Armor Invincibility Rate"])/(1 + listener["AI Armor Invincibility Rate"])
    local massRatio = speaker["Body Mass"]/math.max(1, listener["Body Mass"])
    local advantage = clamp(0.55*armorRatio + 0.45*massRatio + (armed(speaker) and 0.25 or -0.2), 0.35, 1.6)
    ai["Insult Shock"] = math.min(1, ai["Insult Shock"] + volume)
    ai.Fear = math.min(1, ai.Fear + 0.18*volume*advantage)
end

local function onShout(context)
    local speaker = context:get()
    if not fighting(speaker) or speaker.Player ~= true then return end
    local match = speaker["HS Game Mode"]
    if not valid(match) or match["Match Won"] ~= false then return end
    local at, key = now(speaker), speaker:GetAddress()
    if shouts[key] and at - shouts[key] < 2.5 then return end
    shouts[key] = at
    for _, ai in ipairs(FindAllOf("AI_BP_C") or {}) do
        if valid(ai) then applyShout(ai, speaker) end
    end
end

local function quaternionAngle(a, b)
    local dot = math.abs(a.X*b.X + a.Y*b.Y + a.Z*b.Z + a.W*b.W)
    return math.deg(2*math.acos(clamp(dot, 0, 1)))
end

local function jointPose(pawn, bone)
    local actual = pawn.Mesh:GetSocketTransform(bone, 3)
    local driven = pawn.DriverSkeleton:GetSocketTransform(bone, 3)
    local a, b, rotation = actual.Translation, driven.Translation, actual.Rotation
    return {
        rotation={X=rotation.X,Y=rotation.Y,Z=rotation.Z,W=rotation.W},
        angle=quaternionAngle(rotation, driven.Rotation),
        drift=length({X=a.X-b.X,Y=a.Y-b.Y,Z=a.Z-b.Z}),
    }
end

-- The donor scans joints and feeds their native strain/injury fields. The
-- reciprocal constraint identifies the held body. Its named grab bone is
-- deliberately irrelevant to which joint ends up under load.
local function dislocateBone(target, limb, reference, pose, load, dt, completed)
    local field, strainField = limb.name .. " Dislocation State", limb.name .. " Strain"
    if completed[limb.bone] or target[limb.broken] or target[limb.dislocated]
        or target[limb.health] <= 0 or target[field] >= 1 then return end
    local bend = math.min(quaternionAngle(pose.rotation, reference.rotation), pose.angle)
    local turn = clamp((bend - 36)/52, 0, 1)
    local pull = clamp((pose.drift - math.max(11, reference.drift + 4))/13, 0, 1)
    local injury = 1
    if pose.drift <= 15 then
        -- Use the current strain adapter when the 7.x constraint keeps the
        -- bones too close for the old separation check to see leverage.
        local severity = math.max(turn, pull)*load
        if severity < 0.22 then return end
        local strain = clamp(target[strainField] + severity*dt*8, 0, 1)
        target[strainField] = strain
        if strain < 0.82 then return end
        injury = clamp(target[field] + severity*dt*4*target["Bone Snapping"], 0, 1)
    end
    target[field] = injury
    if injury >= 1 then
        completed[limb.bone] = true
        target[limb.health] = 0
        local ok, err = pcall(response.yield,target,limb)
        if not ok then print("[BrainCombatRestoration] Joint response error: "..tostring(err).."\n") end
        print(("[BrainCombatRestoration] Joint yield %s, bend %.0f, separation %.1f.\n")
            :format(limb.bone,bend,pose.drift))
    end
end

local function heldTargets(player)
    local targets = {}
    for _, hand in ipairs({"L","R"}) do
        local component, constraint = player["Grab Component "..hand], player["PhysicsConstraint "..hand.." Hand"]
        if player["Grabbed "..hand] == true and valid(component) and valid(constraint) and not constraint:IsBroken() then
            local target = component:GetOwner()
            if alive(target) and target:IsA(fighterClass) and target.Player == false and not target.Invulnerable
                and same(target.Mesh, component) and valid(target.DriverSkeleton)
                and same(target["Grabbed By Willie"], player) and same(target["Grabbed By Constraint "..hand], constraint) then
                local key = target:GetAddress()
                local held = targets[key] or {target=target, key="", load=0}
                held.key = held.key .. hand .. tostring(constraint:GetAddress())
                local linear, angular = {}, {}
                constraint:GetConstraintForce(linear, angular)
                local force, torque = length(linear.OutLinearForce or linear), length(angular.OutAngularForce or angular)
                local load = clamp(math.max((force - 2000)/3600, (torque - 1150)/1850), 0, 1)
                held.load = math.max(held.load, load)
                targets[key] = held
            end
        end
    end
    return targets
end

local function sampleJoints(context)
    local player = context:get()
    if not alive(player) or player.Player ~= true or player.Downed ~= false then return end
    local time = now(player)
    if time - sampleTime < 0.05 then return end
    local dt = math.min(time - sampleTime, 0.09)
    sampleTime = time
    response.recover()
    local active = heldTargets(player)
    for key, held in pairs(active) do
        local target = held.target
        local completed = yielded[key]
        if not completed then
            completed = {}
            yielded[key] = completed
        elseif not grip[key] then
            -- A second injury becomes eligible after grip release and native recovery.
            -- A fractional state immediately after yielding is ordinary engine decay.
            for _, limb in ipairs(limbs) do
                if completed[limb.bone] and target[limb.name .. " Dislocation State"] <= 0.08
                    and target[limb.health] >= 80 then completed[limb.bone] = nil end
            end
        end
        if not grip[key] or grip[key].key ~= held.key then
            grip[key] = {key=held.key, started=time, joints={}}
        end
        local hold = grip[key]
        local setting = target["Bone Snapping"]
        if setting > 0.1 and not target["Block Spine Breaking"] then
            local settling = time - hold.started < 0.5 or target["Dislocation Blocked"] == true
            for _, limb in ipairs(limbs) do
                local bone = FName(limb.bone)
                if target.Mesh:GetBoneIndex(bone) >= 0 and target.DriverSkeleton:GetBoneIndex(bone) >= 0 then
                    local pose = jointPose(target, bone)
                    if not hold.joints[limb.bone] or (settling and held.load < 0.22) then
                        hold.joints[limb.bone] = pose
                    elseif not settling and held.load >= 0.22 then
                        dislocateBone(target, limb, hold.joints[limb.bone], pose, held.load, dt, completed)
                    end
                end
            end
        end
    end
    for key in pairs(grip) do
        if not active[key] then grip[key] = nil end
    end
end

local function hook(path, callback)
    local f = StaticFindObject("Function "..path)
    if not valid(f) or hooks[path] == f:GetAddress() then return end
    RegisterHook("Function "..path, guarded(path, callback))
    hooks[path] = f:GetAddress()
    print("[BrainCombatRestoration] Hooked "..path.."\n")
end

local function register()
    statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    fighterClass, aiClass = StaticFindObject(fighterPath), StaticFindObject(aiPath)
    if not valid(statics) or not valid(fighterClass) or not valid(aiClass) then return end
    response.init(statics)
    hook(fighterPath..":StopThatBlade", function(context) defendBlade(context:get()) end)
    hook(fighterPath..":Send Threat Location R", acceptThreat)
    hook(fighterPath..":VO Insult", onShout)
    hook(fighterPath..":ReceiveTick", sampleJoints)
end

RegisterLoadMapPostHook(function()
    grip, responses, shouts = {}, {}, {}
    yielded = {}
    response.reset()
    sampleTime = 0
end)
RegisterInitGameStatePostHook(register)
register()
