local Snapshot = require("ArenaSnapshot")
local Grip = require("GripTrace")
local pending = false
local prefix = "[BrainFightLog] "

RegisterLoadMapPostHook(function()
    Grip.cancel("map change")
    local ok, _, gi, map = pcall(Snapshot.context)
    if ok and gi then
        print(("%sarena loaded map=%s mode=%s planned=%s\n"):format(
            prefix,map,tostring(gi["Current Combat Mode"]),tostring(gi["Combatants Amount"])))
    end
end)

RegisterKeyBind(Key.F7,{ModifierKey.CONTROL,ModifierKey.SHIFT},function()
    if pending then return end
    pending = true
    ExecuteInGameThread(function()
        local ok, rows = pcall(Snapshot.capture)
        Grip.start()
        pending = false
        if not ok then
            print(prefix .. "snapshot failed: " .. tostring(rows) .. "\n")
            return
        end
        print(prefix .. table.concat(rows,"\n" .. prefix) .. "\n")
    end)
end)

print(prefix .. "Ready. Ctrl+Shift+F7 takes an arena snapshot and starts a 12-second grip and reload trace.\n")
