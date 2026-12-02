local UE = require("UEHelpers")

local Snapshot = {}
local fighterLimit, weaponLimit = 24, 256
local armorFields = {"Armor Weight Head","Armor Weight Body","Armor Weight Arm L","Armor Weight Arm R","Armor Weight Legs"}

local function valid(object)
    return object and object:IsValid()
end

local function path(object)
    return object:GetFullName():match("^[^ ]+ (.+)$")
end

local function belongs(actor, world)
    if not valid(actor) then return false end
    local level = actor:GetOuter()
    if not valid(level) then return false end
    local owner = level:GetOuter()
    return valid(owner) and owner:GetAddress() == world:GetAddress()
end

local function awake(component)
    if not valid(component) or not component.IsAnyRigidBodyAwake then return nil end
    return component:IsAnyRigidBodyAwake()
end

local function shortName(object)
    if not valid(object) then return "-" end
    local name = path(object) or ""
    return name:match("([^./:]+)$") or "-"
end

local function number(value)
    return type(value) == "number" and string.format("%.1f",value) or "-"
end

local function armorWeight(fighter)
    local total = 0
    for _, field in ipairs(armorFields) do
        local weight = fighter[field]
        if type(weight) ~= "number" then return "-" end
        total = total + weight
    end
    return number(total)
end

local function hit(fighter)
    local component, bone = fighter["Last Hit by Component"],fighter["Last Damaged Bone"]
    local source = valid(component) and component:GetOwner() or nil
    return ("bone=%s source=%s comp=%s raw=%s"):format(
        bone and bone:ToString() or "-",shortName(source),shortName(component),number(fighter["Last Damage Taken"]))
end

function Snapshot.context()
    local world, gi = UE.GetWorld(),UE.GetGameInstance()
    if not valid(world) or not valid(gi) or gi["Current Game Mode enum"] ~= 1 then return end
    local map = path(world) or ""
    if not (map:find("^/Game/Maps/Arenas/") or map:find("^/Game/CustomMaps/")) then return end
    return world, gi, map
end

function Snapshot.capture()
    local world, gi, map = Snapshot.context()
    if not world then return {"snapshot skipped outside an arena"} end
    local controller = UE.GetPlayerController()
    local player = valid(controller) and controller.Pawn or nil
    local match = valid(player) and player["HS Game Mode"] or nil
    local held, rows = {}, {}
    local fighters, standing, surrendered, down, dead, downAwake, downUnknown = 0,0,0,0,0,0,0
    for _, fighter in ipairs(FindAllOf("Willie_BP_C") or {}) do
        if belongs(fighter,world) then
            fighters = fighters + 1
            local status = "standing"
            if fighter.DED == true then
                status, dead = "dead", dead + 1
            elseif fighter["Give Up"] == true then
                status, surrendered = "surrendered", surrendered + 1
            elseif fighter.Fallen == true or fighter.Downed == true then
                status, down = "down", down + 1
            else
                standing = standing + 1
            end
            if status ~= "standing" then
                local active = awake(fighter.Mesh)
                if active == true then downAwake = downAwake + 1 end
                if active == nil then downUnknown = downUnknown + 1 end
            end
            for _, hand in ipairs({"Weapon L","Weapon R"}) do
                local weapon = fighter[hand]
                if valid(weapon) then held[weapon:GetAddress()] = true end
            end
            rows[#rows+1] = ("%s %s %s hp=%s consciousness=%s armorWeight=%s stamina=%s tonus=%s "
                .. "crouched=%s kneel=%s/%s fallingKnee=%s/%s legHP=%s/%s %s"):format(
                fighter.Player == true and "player" or "npc",shortName(fighter),status,
                number(fighter.Health),number(fighter.Consciousness),armorWeight(fighter),
                number(fighter.Stamina),number(fighter["All Body Tonus"]),tostring(fighter["Is Crouched??"]),
                tostring(fighter["L Kneel"]),tostring(fighter["R Kneel"]),
                tostring(fighter["L Kneel Falling"]),tostring(fighter["R Kneel Falling"]),
                number(fighter["Leg_L Health"]),number(fighter["Leg_R Health"]),hit(fighter))
            if fighters == fighterLimit then break end
        end
    end
    local weapons, looseSimulated, looseAwake, looseUnknown = 0,0,0,0
    local rootBone = FName("None")
    for _, weapon in ipairs(FindAllOf("ModularWeaponBP_C") or {}) do
        if belongs(weapon,world) then
            weapons = weapons + 1
            if weapon.bHidden ~= true and not held[weapon:GetAddress()] and weapon.Sheathed ~= true
                and not valid(weapon:GetAttachParentActor()) then
                local mesh = weapon.BaseMesh
                if not valid(mesh) or not mesh.IsSimulatingPhysics then
                    looseUnknown = looseUnknown + 1
                elseif mesh:IsSimulatingPhysics(rootBone) then
                    looseSimulated = looseSimulated + 1
                    local active = awake(mesh)
                    if active == true then looseAwake = looseAwake + 1 end
                    if active == nil then looseUnknown = looseUnknown + 1 end
                end
            end
            if weapons == weaponLimit then break end
        end
    end

    local remaining = valid(match) and number(match["Enemy Count"]) or "-"
    local won = valid(match) and tostring(match["Match Won"]) or "-"
    local summary = ("map=%s combatMode=%s opponentTier=%s planned=%s enemyCount=%s won=%s fighters=%d standing=%d surrendered=%d down=%d dead=%d nonStandingAwake=%d nonStandingUnknown=%d weaponActors=%d looseSimulated=%d looseAwake=%d looseUnknown=%d limitReached=%s"):format(
        map,tostring(gi["Current Combat Mode"]),tostring(gi["Current Opponent TIer to Spawn"]),tostring(gi["Combatants Amount"]),
        remaining,won,fighters,standing,surrendered,down,dead,downAwake,downUnknown,weapons,looseSimulated,looseAwake,looseUnknown,
        tostring(fighters == fighterLimit or weapons == weaponLimit))
    table.insert(rows,1,summary)
    return rows
end

return Snapshot
