local hookPath = "/Script/Engine.PhysicalAnimationComponent:ApplyPhysicalAnimationSettings"
local orientationGain = 1.12
local bones = {hand_l = "L", hand_r = "R"}
local otherHand = {L = "R", R = "L"}
local pending = {}
local registered, failed

local function valid(value)
    return value and value:IsValid()
end

local function sameObject(a, b)
    return valid(a) and valid(b) and a:GetAddress() == b:GetAddress()
end

local function settledWeapon(pawn, side)
    if pawn["Hands Switching (2H)"] ~= false or pawn["Grip Just Changed 2H"] ~= false then return false end
    for _, hand in ipairs({side, otherHand[side]}) do
        if pawn[hand .. " Reverse Grip Switching"] ~= false
            or pawn[hand .. " Reverse Grip Switching_0"] ~= false
            or pawn[hand .. " Offhand Searching Grip"] ~= false then return false end
    end
    if pawn[side .. " Hand Grip Slide"] ~= false or pawn[side .. " Hand Linear Released"] ~= false
        or pawn["Grabbed " .. side] ~= false or pawn["Weapon " .. side .. " Incapacitated"] ~= false then return false end
    local weapon = pawn["Weapon " .. side]
    if side == "L" and not valid(weapon) and pawn["R Two Handed Grip"] == true then
        weapon = pawn["Weapon R"]
    end
    local constraint = pawn["PhysicsConstraint " .. side .. " Hand"]
    return valid(weapon) and valid(constraint) and constraint:IsBroken() == false
end

local function ready(pawn, side)
    if pawn.Player ~= true or pawn.DED ~= false or pawn.Downed ~= false
        or pawn.Fallen ~= false
        or pawn["Arm " .. side .. " Dislocated"] ~= false then return false end
    local armHealth = pawn["Arm_" .. side .. " Health"]
    local stamina = pawn.Stamina
    return type(armHealth) == "number" and armHealth >= 90
        and type(stamina) == "number" and stamina >= 35
        and settledWeapon(pawn, side)
end

local function before(context, boneParam, settingsParam)
    local side = bones[boneParam:get():ToString()]
    if not side then return end
    local component = context:get()
    if not valid(component) then return end
    local pawn = component:GetOwner()
    if not valid(pawn) or pawn.Player ~= true or not sameObject(component, pawn.PhysicalAnimation) then return end
    local controller = pawn.Controller
    if not valid(controller) or not controller:IsLocalController()
        or not sameObject(controller.Pawn, pawn) or not ready(pawn, side) then return end

    local native = pawn["PA Strength Hand " .. side]
    if type(native) ~= "number" or not (native > 0 and native < math.huge) then return end
    local settings = settingsParam:get()
    local strength = settings.OrientationStrength
    -- Match the value computed by Willie's native hand drive. Other callers use
    -- this API with different inputs for setup, recovery and ragdoll transitions.
    if type(strength) ~= "number" or not (math.abs(strength - native) <= 0.001) then return end
    local address = settings:GetStructAddress()
    if pending[address] then return end
    pending[address] = strength
    settings.OrientationStrength = strength * orientationGain
end

local function after(_, _, settingsParam)
    if not next(pending) then return end
    local settings = settingsParam:get()
    local address = settings:GetStructAddress()
    local strength = pending[address]
    if strength then
        pending[address] = nil
        settings.OrientationStrength = strength
    end
end

local function guarded(callback)
    return function(...)
        if failed then return end
        local ok, message = pcall(callback, ...)
        if not ok then
            failed = true
            print("[BrainWristStructure] Disabled after a hook error: " .. tostring(message) .. "\n")
        end
    end
end

local function register()
    if registered or not valid(StaticFindObject(hookPath)) then return end
    local beforeId, afterId = RegisterHook(hookPath, guarded(before), guarded(after))
    assert(type(beforeId) == "number" and type(afterId) == "number", "Could not register wrist callbacks")
    registered = true
    print("[BrainWristStructure] v0.2 ready. Player hand orientation gain 1.12.\n")
end

RegisterInitGameStatePostHook(register)
register()
