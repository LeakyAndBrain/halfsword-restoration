local setup = "/Game/Character/Blueprints/Willie_BP.Willie_BP_C:Set Up Right Hand Weapon"
local weaponClass = "/Game/Assets/Weapons/Blueprints/Built_Weapons/Ranged/Weapon/BP_Weapon_Ranged_Weapon_Crossbow_Light.BP_Weapon_Ranged_Weapon_Crossbow_Light_C"
local registered
local prefix = "[BrainCrossbowPreload] "

local function valid(object)
    return object and object:IsValid()
end

local function onSetup(context, _, suppliedWeapon)
    local pawn = context:get()
    if not valid(pawn) or valid(suppliedWeapon:get()) then return end

    local weapon = pawn["Weapon R"]
    local class = StaticFindObject(weaponClass)
    if not valid(weapon) or not valid(class) or not weapon:IsA(class)
        or weapon["Start Loaded"] ~= false or weapon["Bolt Loaded"] ~= false then return end

    local owner = weapon:GetOwner()
    if not valid(owner) or owner:GetAddress() ~= pawn:GetAddress() then return end
    -- The setup call just spawned this weapon. Native BeginPlay reads Start Loaded at 200 ms.
    if weapon:GetGameTimeSinceCreation() > 0.10 then return end
    weapon["Start Loaded"] = true
    print(prefix .. "Armed native preload for " .. weapon:GetFullName() .. "\n")
end

local function register()
    if registered or not valid(StaticFindObject(setup)) then return end
    RegisterHook(setup, function(...)
        local ok, err = pcall(onSetup, ...)
        if not ok then print(prefix .. "Equipment hook failed: " .. tostring(err) .. "\n") end
    end)
    registered = true
end

RegisterInitGameStatePostHook(register)
register()
