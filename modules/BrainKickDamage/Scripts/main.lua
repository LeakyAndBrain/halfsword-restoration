local UE = require("UEHelpers")
local classPath = "/Game/Character/Blueprints/Willie_BP.Willie_BP_C"
local damagePath = "Function " .. classPath .. ":Get Damage"
local contactPath = "Function " .. classPath
    .. ":BndEvt__BP_ThirdPersonCharacter_Mesh_K2Node_ComponentBoundEvent_0_ComponentHitSignature__DelegateSignature"
local kickFoot = {foot_l="L", ball_l="L", foot_r="R", ball_r="R"}
local minimumImpulse, maximumImpulse = 700, 4000
local fighterClass, active, registered, failed

local function valid(obj)
    return obj and obj:IsValid()
end

local function same(a, b)
    return valid(a) and valid(b) and a:GetAddress() == b:GetAddress()
end

local function aliveFighter(pawn)
    return valid(pawn) and pawn:IsA(fighterClass) and pawn.DED == false
end

local function localFighter(pawn)
    if not aliveFighter(pawn) or pawn.Player ~= true then return false end
    local controller = UE.GetPlayerController()
    return valid(controller) and same(controller.Pawn, pawn)
end

local function isKicking(pawn)
    return pawn["Kicking  L"] == true or pawn["Kicking  R"] == true
end

local function guarded(callback)
    return function(...)
        if failed then return end
        local ok, message = pcall(callback, ...)
        if not ok then
            failed, active = true, nil
            print("[BrainKickDamage] Disabled after a hook error: " .. tostring(message) .. "\n")
        end
    end
end

local function checkKick(session)
    ExecuteInGameThreadWithDelay(30, guarded(function()
        if active ~= session then return end
        if localFighter(session.pawn) and isKicking(session.pawn) then
            checkKick(session)
        elseif not session.queued then
            active = nil
        else
            session.ended = true
        end
    end))
end

local function sessionFor(pawn)
    if not active or active.ended or not same(active.pawn, pawn) then
        active = {pawn=pawn, nativeDamage={}}
        checkKick(active)
    end
    return active
end

local function observeDamage(context, ...)
    local args = table.pack(...)
    if args.n ~= 19 then error("Unexpected native damage signature") end
    local source = args[13]:get()
    if not valid(source) then return end
    local pawn = source:GetOwner()
    if not localFighter(pawn) or not same(source, pawn.Mesh) then return end
    if not isKicking(pawn) and not (active and active.queued and same(active.pawn, pawn)) then return end
    local recipient = context:get()
    -- 0.7 can apply blunt injury while leaving Damage Out at zero. The
    -- native accepted-impact bookkeeping is a better duplicate guard.
    if aliveFighter(recipient) and same(recipient["Last Hit by Component"], source)
        and recipient["Last Damage Taken"] > 0
        and recipient["Last Damaged Bone"]:ToString() == args[5]:get():ToString() then
        local session = active and active.queued and same(active.pawn, pawn) and active or sessionFor(pawn)
        session.nativeDamage[recipient:GetAddress()] = true
    end
end

local function vector(value)
    return {X=value.X, Y=value.Y, Z=value.Z}
end

local function magnitude(v)
    return math.sqrt(v.X*v.X + v.Y*v.Y + v.Z*v.Z)
end

local function assist(session, contact)
    if active ~= session then return end
    session.queued = false
    if session.ended then active = nil end
    local pawn, target = session.pawn, contact.target
    if not localFighter(pawn) or not aliveFighter(target) or target.Invulnerable ~= false or not valid(contact.component)
        or not same(contact.component:GetOwner(), target) or session.nativeDamage[target:GetAddress()] then return end

    local out = {}
    -- Unit rigidity enables native injury processing. Use the observed blunt
    -- contact in damage calculation without applying a second physics impulse.
    target["Deal Complex Damage"](target, contact.component, pawn.Mesh, FName(contact.bone),
        contact.point, contact.normal, contact.impulse, contact.impulse,
        0, 0, 1, 0, false, false, 1, CreateInvalidObject(), false, 0,
        out, out, out, out, out, out)
end

local function observeContact(context, hitComponent, otherActor, otherComponent, impulse, hit)
    local pawn = context:get()
    if not valid(pawn) or pawn.Player ~= true or not isKicking(pawn) then return end
    local data = hit:get()
    local side = kickFoot[data.MyBoneName:ToString()]
    if not side or pawn["Kicking  " .. side] ~= true or data.bBlockingHit ~= true
        or data.bStartPenetrating == true or not localFighter(pawn) or not same(hitComponent:get(), pawn.Mesh) then return end

    local target, component = otherActor:get(), otherComponent:get()
    if not aliveFighter(target) or target.Player ~= false or target.Invulnerable ~= false or same(target, pawn)
        or not valid(component) or not same(component:GetOwner(), target) or not valid(target.Mesh) then return end
    local bone = data.BoneName
    if target.Mesh:GetBoneIndex(bone) < 0 or bone:ToString() == "None" then return end

    local force = vector(impulse:get())
    local size = magnitude(force)
    if not (size >= minimumImpulse and size < math.huge) then return end
    local session = sessionFor(pawn)
    if session.used then return end
    session.used = true
    if session.nativeDamage[target:GetAddress()] then return end
    session.queued = true

    local factor = math.min(1, maximumImpulse / size)
    local contact = {
        target=target, component=component, bone=bone:ToString(),
        point=vector(data.ImpactPoint), normal=vector(data.ImpactNormal),
        impulse={X=force.X*factor, Y=force.Y*factor, Z=force.Z*factor},
    }
    -- Let the stock hit resolve first. A damaging stock hit wins arbitration.
    ExecuteInGameThreadWithDelay(35, guarded(function() assist(session, contact) end))
end

local function register()
    if registered or not valid(StaticFindObject(damagePath)) or not valid(StaticFindObject(contactPath)) then return end
    fighterClass = StaticFindObject(classPath)
    if not valid(fighterClass) then return end
    RegisterHook(damagePath, guarded(observeDamage))
    RegisterHook(contactPath, guarded(observeContact))
    registered = true
    print("[BrainKickDamage] v0.1 ready. Native blunt damage for confirmed player kicks.\n")
end

RegisterLoadMapPostHook(function() active = nil end)
RegisterInitGameStatePostHook(guarded(register))
guarded(register)()
