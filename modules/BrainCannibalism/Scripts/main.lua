local UE = require("UEHelpers")
local willie = "/Game/Character/Blueprints/Willie_BP.Willie_BP_C"
local biteClassPath = "/Game/Blueprints/Utility/BP_Constraint_Bite.BP_Constraint_Bite_C"
local biteTickPath = "Function "..biteClassPath..":ReceiveTick"
local foodPath = "Function "..willie..":Get Nutrients (Food)"
local passportFields = {
    "ID_30_34ACE6474D440109A9E2A7A6273471AD",
    "Height_21_0EB204DF4978B92AD0ED188FD32EEC7B",
    "FaceType_34_FB5E4D464B2A5CF6406C3CB19051FCE3",
    "EyeColor_46_826504294B0D51C1343D848E8B1AB4C6",
}
local statics, fighter, biteClass, journal, registered, failed
local skills, pending, flushScheduled = {}, {}, false
local vomitPenalty, vomitPollMs = 0.02, 80
local observedPawn, wasVomiting, generation = nil, false, 0

local function valid(obj) return obj and obj:IsValid() end
local function same(a,b) return valid(a) and valid(b) and a:GetAddress()==b:GetAddress() end
local function finite(x) return type(x)=="number" and x==x and math.abs(x)<math.huge end

local function identity(passport)
    if not passport then return end
    local values = {}
    for i,field in ipairs(passportFields) do
        local value=passport[field]
        if not finite(value) then return end
        values[i]=("%.17g"):format(value)
    end
    return table.concat(values,"/")
end

local function guarded(fn)
    return function(...)
        if failed then return end
        local ok,message=pcall(fn,...)
        if not ok then
            failed=true
            print("[BrainCannibalism] Disabled after hook error: "..tostring(message).."\n")
        end
    end
end

local function flush()
    flushScheduled=false
    if not next(pending) then return end
    local file,message=io.open(journal,"a")
    if not file then
        print("[BrainCannibalism] Could not write skill: "..tostring(message).."\n")
        return
    end
    for key,skill in pairs(pending) do
        if not file:write(("\nv1\t%s\t%.17g\n"):format(key,skill)) then
            file:close()
            print("[BrainCannibalism] Could not write skill entry.\n")
            return
        end
    end
    if file:close() then pending={} end
end

local function loadJournal()
    local paths=StaticFindObject("/Script/Engine.Default__BlueprintPathsLibrary")
    if not valid(paths) then return false end
    local saved=paths:ProjectSavedDir():ToString()
    if saved=="" then return false end
    journal=saved:gsub("[/\\]+$","").."/SaveGames/BrainCannibalism.tsv"
    local file=io.open(journal,"r")
    if file then
        for line in file:lines() do
            local key,value=line:match("^v1\t([0-9+eE./-]+)\t([0-9+eE.-]+)$")
            local skill=tonumber(value)
            if key and finite(skill) and 0<=skill and skill<=1 then skills[key]=skill end
        end
        file:close()
    end
    return true
end

local function saveSkill(key,skill)
    skills[key],pending[key]=skill,skill
    if not flushScheduled then
        flushScheduled=true
        ExecuteInGameThreadWithDelay(800,guarded(flush))
    end
end

local function profileKey(pawn)
    if not valid(pawn) or not pawn:IsA(fighter) or pawn.Player~=true or pawn.DED~=false
        or pawn["Is Zombie?"]~=false then return end
    local gi=statics:GetGameInstance(pawn)
    if not valid(gi) or gi["Free Mode Activated"]~=false then return end
    return identity(pawn["Character Passport"])
end

local function qualifies(bite,pawn)
    if not valid(bite) or not bite:IsA(biteClass) or bite["Bite Started"]~=true
        or not same(bite["Bitter Actor"],pawn) then return end
    local victim=bite["Bitten Actor"]
    if not valid(victim) or not victim:IsA(fighter) or same(victim,pawn)
        or victim["Is Zombie?"]~=false or victim.Skeletron~=false or bite.Nutrition~=0.25 then return end
    local controller=UE.GetPlayerController()
    if not valid(controller) or not same(controller.Pawn,pawn) then return end
    return profileKey(pawn)
end

local function afterBiteTick(context)
    local bite=context:get()
    if not valid(bite) then return end
    local pawn=bite["Bitter Actor"]
    local key=qualifies(bite,pawn)
    if not key then return end
    local inexperience=1-(skills[key] or 0)
    -- Stock recalculates this coefficient after each bite. Set up the next
    -- native nutrient grant, before nausea is added and clamped.
    bite.Disgusting=0.25*(0.15+0.85*inexperience*inexperience)
end

local function equal(a,b) return finite(a) and math.abs(a-b)<0.0000001 end

local function afterFood(context,nutrients,liquid,medicine,alcohol,disgusting,liquidType)
    local pawn=context:get()
    if not valid(pawn) or pawn.Player~=true then return end
    local bite=pawn["Bite Damage Actor"]
    local key=qualifies(bite,pawn)
    if not key then return end
    local amount=nutrients:get()
    if not finite(amount) or amount<=0 or amount>0.050001 then return end
    local units=amount/0.25
    if liquidType:get()~=0 or not equal(liquid:get(),0.125*units)
        or not equal(medicine:get(),0) or not equal(alcohol:get(),-0.0125*units)
        or not equal(disgusting:get(),bite.Disgusting*units) then return end

    -- The game's own weapon practice gain tapers from 1 to 0.1.
    local old=skills[key] or 0
    local skill=math.min(1,old+amount*0.5*(1-0.9*old))
    if skill==old then return end
    saveSkill(key,skill)
    if math.floor(skill*10)>math.floor(old*10) then
        print(("[BrainCannibalism] Proficiency %.2f.\n"):format(skill))
    end
end

local function watchVomiting(id)
    ExecuteInGameThreadWithDelay(vomitPollMs,guarded(function()
        if generation~=id then return end
        local controller=UE.GetPlayerController()
        local pawn=valid(controller) and controller.Pawn
        if not same(pawn,observedPawn) then
            observedPawn=valid(pawn) and pawn or nil
            wasVomiting=false
        end
        local vomiting=valid(pawn) and pawn:IsA(fighter) and pawn["Throwing Up"]==true
        if vomiting and not wasVomiting then
            local key=profileKey(pawn)
            local old=key and skills[key] or 0
            if old>0 then
                local skill=math.max(0,old-vomitPenalty)
                saveSkill(key,skill)
                print(("[BrainCannibalism] Vomiting reduced proficiency %.3f -> %.3f.\n"):format(old,skill))
            end
        end
        wasVomiting=vomiting
        watchVomiting(id)
    end))
end

local function register()
    if registered or not valid(StaticFindObject(biteTickPath)) or not valid(StaticFindObject(foodPath)) then return end
    fighter=StaticFindObject(willie)
    biteClass=StaticFindObject(biteClassPath)
    statics=StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if not valid(fighter) or not valid(biteClass) or not valid(statics) or not loadJournal() then return end
    RegisterHook(biteTickPath,guarded(afterBiteTick))
    RegisterHook(foodPath,guarded(afterFood))
    registered=true
    generation=generation+1
    watchVomiting(generation)
    print("[BrainCannibalism] Proficiency pilot v0.2 ready. Mastery retains 15% of the extra nausea.\n")
end

RegisterInitGameStatePostHook(guarded(register))
RegisterLoadMapPostHook(guarded(function()
    if registered then
        flush()
        generation=generation+1
        watchVomiting(generation)
    else
        ExecuteInGameThreadWithDelay(350,guarded(register))
    end
end))
guarded(register)()
