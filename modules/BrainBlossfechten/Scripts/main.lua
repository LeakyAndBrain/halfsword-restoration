local UE = require("UEHelpers")
local aiPath = "/Game/Character/Blueprints/AI_BP.AI_BP_C"
local tickPath = "Function " .. aiPath .. ":ReceiveTick"
local arenaPath = "/Game/Blueprints/Utility/BP_HalfSwordGameMode.BP_HalfSwordGameMode_C"
local blossfechten, arena = 10, 1
local safe, defend = 2, 4
local registerReady, failed, statics, arenaClass, duel

local function valid(value)
    return value and value:IsValid()
end

local function same(a, b)
    return valid(a) and valid(b) and a:GetAddress() == b:GetAddress()
end

local function standing(pawn)
    return valid(pawn) and pawn.DED == false and pawn.Fallen == false
        and pawn.Downed == false and pawn.Asleep == false and pawn["Give Up"] == false
end

local function distance(a, b)
    local here, there = a:K2_GetActorLocation(), b:K2_GetActorLocation()
    return math.sqrt((here.X - there.X)^2 + (here.Y - there.Y)^2)
end

local function armed(pawn)
    return valid(pawn["Weapon R"]) or valid(pawn["Weapon L"])
end

local function bladeLength(measured, pawn)
    if type(measured) == "number" and measured >= 40 then return measured end
    return math.max(105, pawn["R Weapon Length Default"] or 0, pawn["L Weapon Length To Top"] or 0)
end

local function swordMeasure(ai, npc, target)
    local own = bladeLength(ai["Active Weapon Length"], npc)
    local enemy = bladeLength(ai["Enemy Longest Weapon Length"], target)
    -- The controller measures from pawn origins, so allow space for the
    -- fencers' arms as well as the weapons its native AI has measured.
    return math.max(155, math.min(255, (own + enemy)*0.60 + 65))
end

local function changePhase(state, phase, deadline)
    state.phase, state.deadline = phase, deadline
    if state.verbose then
        print(("[BrainBlossfechten] %s at %.2f\n"):format(phase, state.now))
    end
end

local function hold(ai, measure, recovering)
    ai["Approach Distance"] = measure
    ai["Attack Intent"] = 0
    ai["Change Attack Rate"] = 0
    ai["Defend Intent"] = 1
    ai["Strafing Intent"] = recovering and 0 or 1
    ai["Combat Behavior"] = recovering and safe or defend
end

local function pace(ai, state, range, measure, now)
    -- Current AI drives its attacks through Attack Sequence. Reset Attack
    -- clears this value once native wind-up and follow-through are finished.
    local sequence = ai["Attack Sequence"]
    local committed = type(sequence) == "number" and sequence > 0
    if committed then
        if state.phase ~= "strike" then changePhase(state, "strike") end
        return
    end

    local stamina = ai["My Stamina"]
    if state.phase == "strike" or (state.phase == "entry" and now >= state.deadline) then
        changePhase(state, "recover", now + 0.46 + math.random()*0.20)
    end
    if state.phase == "recover" then
        if now < state.deadline then hold(ai, measure, true); return end
        changePhase(state, "measure", now + 0.50 + math.random()*0.35)
    end
    if state.phase == "measure" then
        if range < measure*0.67 then
            state.closeUntil = state.closeUntil or now + 0.45
            if now < state.closeUntil then
                hold(ai, measure, true)
                return
            end
        else
            state.closeUntil = nil
        end
        if now < state.deadline or stamina < 27 then
            hold(ai, measure, false)
            return
        end
        state.closeUntil = nil
        changePhase(state, "entry", now + 1.45)
    end
    ai["Approach Distance"] = math.max(95, measure*0.70)
    ai["Attack Intent"] = 1
    ai["Defend Intent"] = 0
    ai["Strafing Intent"] = 0
end

local function update(context)
    local ai = context:get()
    if not valid(ai) then return end
    local gi = UE.GetGameInstance()
    if not valid(gi) or gi["Current Combat Mode"] ~= blossfechten or gi["Current Game Mode enum"] ~= arena then
        duel = nil
        return
    end
    local playerController = UE.GetPlayerController()
    local npc, target = ai["My Pawn"], ai.Target
    if not valid(playerController) or not same(playerController.Pawn, target)
        or not valid(npc) or not same(npc.Controller, ai) then return end
    local gm = npc["HS Game Mode"]
    if not valid(gm) or not gm:IsA(arenaClass) or gm["Enemy Count"] ~= 1
        or gm["Match Won"] ~= false or not standing(npc) or not standing(target)
        or not same(target["HS Game Mode"], gm)
        or ai["Target Engaged"] ~= true or npc["Is Zombie?"] == true
        or not armed(npc) or not armed(target)
        or npc["Grabbed L"] == true or npc["Grabbed R"] == true
        or valid(npc["Grabbed By Willie"]) then
        duel = nil
        return
    end
    local measure = swordMeasure(ai,npc,target)
    local range = distance(npc, target)
    if range > measure + 70 or npc.Fear >= 7 then
        duel = nil
        return
    end
    local now = statics:GetTimeSeconds(npc)
    if not duel or not same(duel.ai,ai) or not same(duel.target,target) or not same(duel.npc,npc) then
        duel = {ai=ai,npc=npc,target=target,now=now,verbose=os.getenv("BRAIN_BLOSS_TEST")=="pilot"}
        changePhase(duel,"measure",now + 0.65)
    end
    duel.now = now
    pace(ai,duel,range,measure,now)
end

local function register()
    if registerReady or not valid(StaticFindObject(tickPath)) then return end
    statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    arenaClass = StaticFindObject(arenaPath)
    if not valid(statics) or not valid(arenaClass) then return end
    RegisterHook(tickPath, function(context)
        if failed then return end
        local ok, err = pcall(update, context)
        if not ok then
            failed, duel = true, nil
            print("[BrainBlossfechten] Disabled after an AI hook error: " .. tostring(err) .. "\n")
        end
    end)
    registerReady = true
    print("[BrainBlossfechten] Spacing pilot ready for one-on-one Blossfechten.\n")
end

RegisterLoadMapPostHook(function() duel = nil end)
RegisterInitGameStatePostHook(register)
register()
