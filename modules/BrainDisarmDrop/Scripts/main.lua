local UE = require("UEHelpers")
local hands = {"L", "R"}
local formerPlayer, held, released = nil, {}, {}
local generation, warned = 0, false

local function valid(obj)
    return obj and obj:IsValid()
end

local function same(a,b)
    return valid(a) and valid(b) and a:GetAddress() == b:GetAddress()
end

local function heldBySomeone(weapon, world)
    for _, pawn in ipairs(FindAllOf("Willie_BP_C") or {}) do
        if valid(pawn) and same(pawn:GetWorld(), world) then
            for _, hand in ipairs(hands) do
                if same(pawn["Weapon " .. hand], weapon) then return true end
                if pawn["Grabbed " .. hand] == true then
                    local component = pawn["Grab Component " .. hand]
                    if same(pawn[hand .. " Grabbed Weapon"], weapon)
                        or (valid(component) and same(component:GetOwner(), weapon)) then return true end
                end
            end
        end
    end
    return false
end

local function detachedFrom(weapon, pawn)
    if weapon["Is Held"] ~= true or weapon.Sheathed ~= false
        or valid(weapon:GetOwner()) or valid(weapon:GetAttachParentActor()) then return false end
    local parents = weapon["Parent Actors"]
    return parents and parents:GetArrayNum() == 1 and same(parents[1], pawn)
end

local function update()
    local controller = UE.GetPlayerController()
    local pawn = valid(controller) and controller.Pawn
    if not valid(pawn) or pawn.Player ~= true or pawn.DED ~= false then
        formerPlayer, held, released = nil, {}, {}
        return
    end
    if not same(pawn, formerPlayer) then
        formerPlayer, held, released = pawn, {}, {}
    end

    local current = {}
    for _, hand in ipairs(hands) do
        local weapon = pawn["Weapon " .. hand]
        if valid(weapon) and weapon["Is Held"] == true and weapon.Sheathed == false then
            current[weapon:GetAddress()] = weapon
        end
    end
    for address, weapon in pairs(held) do
        if not current[address] then
            released[address] = {weapon=weapon, confirmed=0, checks=0}
        end
    end
    held = current

    local world = pawn:GetWorld()
    for address, record in pairs(released) do
        local weapon = record.weapon
        record.checks = record.checks + 1
        if current[address] or record.checks > 15 or not valid(weapon) or not same(weapon:GetWorld(),world)
            or weapon["Is Held"] ~= true or weapon.Sheathed ~= false then
            released[address] = nil
        elseif detachedFrom(weapon,pawn) and not heldBySomeone(weapon,world) then
            -- Allow transfers and grip changes to settle before touching native state.
            record.confirmed = record.confirmed + 1
            if record.confirmed >= 3 then
                released[address] = nil
                -- Native hand release removes its parent before running the weapon's drop routine.
                weapon["Parent Actors"] = {}
                if weapon["Parent Actors"]:GetArrayNum() ~= 0 then
                    error("Could not clear the detached weapon's stale parent")
                end
                weapon["Set Weapon Damping Drop"](weapon,pawn)
                if weapon["Is Held"] == false then
                    print("[BrainDisarmDrop] Finished native drop cleanup for " .. weapon:GetFullName() .. "\n")
                end
            end
        else
            record.confirmed = 0
        end
    end
end

local function watch(activeGeneration)
    ExecuteInGameThreadWithDelay(150, function()
        if generation ~= activeGeneration then return end
        local ok, message = pcall(update)
        if not ok and not warned then
            warned = true
            print("[BrainDisarmDrop] " .. tostring(message) .. "\n")
        end
        watch(activeGeneration)
    end)
end

RegisterLoadMapPostHook(function()
    formerPlayer, held, released = nil, {}, {}
    generation, warned = generation + 1, false
    watch(generation)
end)
