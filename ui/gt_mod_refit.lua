-- Temporarily suspend GT mods for the native player equipment-upgrade workflow.
-- Persist BEFORE dismantling. A flat string avoids nested MD/Lua table conversion.
local ffi = require("ffi")
local C = ffi.C
for _, declaration in ipairs({
    "bool IsComponentClass(uint64_t componentid, const char* classname);",
    "bool IsComponentOperational(uint64_t componentid);",
    "bool IsComponentWrecked(uint64_t componentid);",
    "uint64_t GetContextByClass(uint64_t componentid, const char* classname, bool includeself);",
    "uint32_t GetNumBuildTasks(uint64_t containerid, uint64_t buildmoduleid, bool isinprogress, bool includeupgrade);",
    "uint32_t GetBuildTasks(BuildTaskInfo* result, uint32_t resultlen, uint64_t containerid, uint64_t buildmoduleid, bool isinprogress, bool includeupgrade);",
}) do pcall(ffi.cdef, declaration) end
local menu = Helper.getMenu("ShipConfigurationMenu")
local mods = _G.GT_ModRemoval
local bridge = _G.GT_PlayerBridge
if not menu or not menu.registerCallback or not mods or not bridge then
    -- Running without UI Extensions is a supported setup: only report it while debugging.
    if bridge and bridge.IsDebugLoggingEnabled and bridge.IsDebugLoggingEnabled() then
        DebugError("[GT Refit] ShipConfigurationMenu, UI Extensions or GT mod bridge unavailable")
    end
    return
end
local R = {}
_G.GT_ModRefit = R
local key = "$GT_RefitState"
local sessions = {}
local unpack = table.unpack or unpack
local function pack(...) return {n=select("#",...),...} end
local function id(value) return (tostring(value):gsub("ULL$", ""):gsub("LL$", "")) end
local function number(value) return ConvertStringTo64Bit(id(value)) end
local function luaid(value) return ConvertStringToLuaID(id(value)) end
local function trace(r, message)
    if bridge.IsDebugLoggingEnabled() then DebugError("[GT Refit] "..r.code..": "..message) end
end
local function read()
    local records = {}
    local text = GetNPCBlackboard(bridge.GetPlayerBlackboardId(), key) or ""
    for ship, code, phase, yards in text:gmatch("([^|;]+)|([^|;]+)|([^|;]+)|([^;]*);") do
        records[ship] = {ship=ship, code=code, phase=phase, yards={}}
        for yard in yards:gmatch("[^,]+") do records[ship].yards[yard]=true end
    end
    return records
end
local function write(records)
    local lines = {}
    for _, r in pairs(records) do
        local yards = {}; for yard in pairs(r.yards) do yards[#yards+1]=yard end
        table.sort(yards)
        lines[#lines+1]=r.ship.."|"..r.code.."|"..r.phase.."|"..table.concat(yards,",")..";"
    end
    table.sort(lines)
    SetNPCBlackboard(bridge.GetPlayerBlackboardId(), key, table.concat(lines))
end
local function flag(r, value)
    SetNPCBlackboard(bridge.GetPlayerBlackboardId(), "$GT_Refit_"..r.code, value)
end
-- Drop the record and the flag key. The 0 write takes effect at once; MD then deletes the key.
local function finish(records, r)
    flag(r,0); records[r.ship]=nil; write(records)
    SignalObject(bridge.GetPlayerSignalId(), "gt_refit_clear", r.code)
end
local function valid(ship)
    return C.IsComponentClass(number(ship), "ship") and not C.IsComponentWrecked(number(ship))
end
function R.IsSuspended(ship)
    local r=read()[id(ship)]
    return r ~= nil and r.phase ~= "restore"
end
function R.OnReconciled(ship, success)
    local records=read(); local r=records[id(ship)]
    if not r or r.phase~="restore" then return end
    if not success then
        DebugError("[GT Refit] Restoration failed for "..r.code.."; retained for recovery")
        return
    end
    finish(records, r)
    trace(r,"restoration confirmed")
end
-- MD found no pilot, so no reconcile reply will come. The normal pilot-assignment refresh owns
-- the ship again (its flag is already 0); a newer editing session keeps its record.
function R.OnReleased(code)
    local records=read()
    for _, r in pairs(records) do
        if r.code==code and r.phase=="restore" then
            finish(records, r)
            trace(r,"no pilot; GT mods return through the normal pilot refresh")
            return
        end
    end
end
local function restore(r)
    -- Retain the record until Lua confirms the desired mods actually exist.
    local records=read()
    r.phase="restore"; records[r.ship]=r; write(records); flag(r,0)
    trace(r,"requesting current GT mods")
    SignalObject(bridge.GetPlayerSignalId(), "gt_refit_restore", luaid(r.ship))
end
local function suspend(ship)
    ship=id(ship)
    if not valid(ship) or not C.IsComponentOperational(number(ship)) or
            not GetComponentData(luaid(ship),"isplayerowned") then return end
    local records=read(); local r=records[ship]
    local first=not r
    if not r then
        local hasShip, shipWare, hasEngine, engineWare=mods.ReadInstalledSlotWares(number(ship))
        if not ((hasShip and mods.IsGTShipModWareId(shipWare)) or
                (hasEngine and mods.IsGTEngineModWareId(engineWare))) then return end
        r={ship=ship,code=GetComponentData(luaid(ship),"idcode"),phase="editing",yards={}}
    elseif r.phase=="restore" then
        -- Reopening before the async restoration reply starts a new editing session.
        r.phase="editing"
    end
    r.yards[id(menu.container)]=true
    records[ship]=r; write(records); flag(r,1); sessions[ship]=true
    mods.RemoveGTMods(number(ship))
    if first then trace(r,"GT mods suspended for equipment editing") end
end
local function liveBuilds(yard, cache)
    if cache[yard] then return cache[yard] end
    local ships={}; cache[yard]=ships
    if not C.IsComponentOperational(number(yard)) then return ships end
    for _, inprogress in ipairs({false,true}) do
        local n=C.GetNumBuildTasks(number(yard),0,inprogress,true)
        if n>0 then
            local buf=ffi.new("BuildTaskInfo[?]",n)
            n=C.GetBuildTasks(buf,n,number(yard),0,inprogress,true)
            for i=0,n-1 do ships[id(buf[i].component)]=true end
        end
    end
    return ships
end
local function sweep(reason)
    local records=read(); local builds={}
    for ship,r in pairs(records) do
        if not valid(ship) then
            finish(records, r)
        elseif C.IsComponentOperational(number(ship)) then
            local active=false
            for yard in pairs(r.yards) do
                if liveBuilds(yard,builds)[ship] then active=true end
            end
            if sessions[ship] then
                -- Remember cancellation even when the editor is still open. Closing or
                -- loading the save must restore it, without requiring another undock.
                if not active and reason=="cancel" and r.phase=="queued" then
                    r.phase="editing"; records[ship]=r; write(records)
                end
            elseif active then
                r.phase="queued"; records[ship]=r; write(records); flag(r,1)
            elseif r.phase=="editing" or r.phase=="restore" or
                    (reason=="cancel" and r.phase=="queued") then
                restore(r)
            else
                local docked=GetComponentData(luaid(ship),"isdocked")
                local atYard=docked and r.yards[id(C.GetContextByClass(number(ship),"container",false))]
                if atYard then
                    r.phase="undock"; records[ship]=r; write(records); flag(r,1)
                else
                    restore(r)
                end
            end
            -- restore() and its acknowledgement may update persistence independently.
            records=read()
        end
    end
end
local original=menu.getDataAndDisplay
function menu.getDataAndDisplay(...)
    if menu.mode=="upgrade" and not menu.isReadOnly and menu.container and menu.container~=0 then
        -- A GT failure must never block the native menu. A record persisted before the error
        -- is still restored by the close sweep.
        local ok, err = pcall(function()
            if menu.objectgroup then
                for _,entry in ipairs(menu.objectgroup.ships) do suspend(entry.ship) end
            elseif menu.object and menu.object~=0 then
                suspend(menu.object)
            end
        end)
        if not ok then DebugError("[GT Refit] Suspension failed: "..tostring(err)) end
    end
    local result=pack(pcall(original,...))
    if not result[1] then
        sessions={}
        sweep("close")
        error(result[2],0)
    end
    return unpack(result,2,result.n)
end
menu.registerCallback("repairandupgrade_after_build_order_created",function(_,ship,task)
    if task==0 then return end
    local records=read(); local r=records[id(ship)]
    if r then
        r.phase="queued"; r.yards[id(menu.container)]=true; write(records)
        trace(r,"upgrade submitted; restoration waits for completion and undocking")
    end
end,"gt_mod_refit")
menu.registerCallback("cleanup",function()
    sessions={}
    sweep("close")
end,"gt_mod_refit")
RegisterEvent("GT_Refit.Check",function(_,reason) sweep(reason) end)
RegisterEvent("GT_Refit.Released",function(_,code) R.OnReleased(tostring(code)) end)
RegisterEvent("GT_Refit.Recover",function()
    sessions={}
    sweep("load")
end)
-- Also covers first installation into an existing save and UI reloads.
AddUITriggeredEvent("GT_ModRefit","Ready")
return R
