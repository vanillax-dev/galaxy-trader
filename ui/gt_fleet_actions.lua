--[[
GalaxyTrader fleet screen - FleetActions
Launches the existing GT ship actions (Diagnose, Trading Academy, Rename, Promote, Pilot Exchange)
for one ship. Nothing is reimplemented here: a launch sends one request to
md/gt_fleet_actions.xml, which re-checks the action with the availability library the ship context
menu uses (md/gt_action_availability.xml) and signals the same callback cue the menu registers.
The workflow then opens or runs exactly as it does from the context menu.

Availability shown on the screen is the code MD put on the snapshot row (row.actions.<id>: "ok" or
a reason code); this module only maps codes to texts and tracks requests. It never decides that
an action is allowed: a missing code is "unknown", never "ok".

Wire (Lua -> MD): AddUITriggeredEvent("gt_fleet_action", "Launch", { request, action, ship })
  request  number, unique per UI load
  action   "diagnose" | "academy" | "rename" | "promote" | "exchange"
  ship     LuaID of the ship
Wire (MD -> Lua): player.entity.$GT_FleetActionResult = table[$Request, $Outcome, $Reason], then
  Lua event 'gt.fleetActionResult' (param = request). Outcome "launched" (callback signalled) or
  "refused" (Reason = availability code).

Duplicates: while a request waits for its reply the action is pending and cannot be sent again. A
lost reply is not retried (the session end clears it). An action that opens a dialog is available
again after the reply. An action that changes the fleet right away (promote) and a refused
action stay held until an accepted snapshot newer than the reply shows the real state.

]]

local FleetActions = {}

local PAGE_TEXT = {
    unknown = 8719, requesting = 8721, requested = 8722, refused = 8723,
}

-- Label and kind of each action id in GT_FleetData.ACTIONS. kind "opens": the callback opens a
-- dialog; "submits": it changes the fleet when called.
local ACTION_UI = {
    diagnose = { label = 8701, kind = "opens" },
    academy = { label = 9910, kind = "opens" },
    rename = { label = 9001, kind = "opens" },
    promote = { label = 8702, kind = "submits" },
    exchange = { label = 8703, kind = "opens" },
}
FleetActions.LIST = {}
for i, id in ipairs(GT_FleetData.ACTIONS) do
    local ui = assert(ACTION_UI[id], "[GT Fleet] no label for action " .. id)
    FleetActions.LIST[i] = { id = id, label = ui.label, kind = ui.kind }
end
FleetActions.TEXT = PAGE_TEXT

local REASON_TEXT = {
    noGTOrder = 8710, notGT = 8710, notPlayerShip = 8710, vanillaXp = 8711, academyOff = 8712,
    noCourses = 8713, noPilot = 8714, pilotMaxLevel = 8715, notSubordinate = 8716,
    notGTSubordinate = 8717, notFleetCommander = 8718, noShip = 8720, unknownAction = 8824,
}

local entries = {}   -- "<shipId>|<action>" -> { session, request, kind, status, reason, at }
local byRequest = {} -- request -> entry key, while the reply is outstanding
local lastRequest = 0
local listener = nil

local function entryKey(shipId, actionId)
    return shipId .. "|" .. actionId
end

local function reasonText(code)
    return REASON_TEXT[code] or PAGE_TEXT.unknown
end

-- True while the entry still blocks the action for this snapshot.
local function held(entry, snapshot)
    if entry.status == "requesting" then
        return true
    end
    if entry.status == "launched" and entry.kind == "opens" then
        return false
    end
    return snapshot == nil or snapshot.observedAt <= entry.at
end

--[[
Items in display order, one per action:
  id, label (text id), state "available" | "unavailable" | "pending" | "refused",
  note (text id or nil), noteArg (text id filling %1 of the note, or nil)
]]
function FleetActions.describe(row, snapshot)
    local items = {}
    for i, action in ipairs(FleetActions.LIST) do
        local item = { id = action.id, label = action.label }
        local entry = entries[entryKey(row.id, action.id)]
        if entry and held(entry, snapshot) then
            if entry.status == "requesting" then
                item.state, item.note = "pending", PAGE_TEXT.requesting
            elseif entry.status == "launched" then
                item.state, item.note = "pending", PAGE_TEXT.requested
            else
                item.state, item.note, item.noteArg = "refused", PAGE_TEXT.refused, reasonText(entry.reason)
            end
        else
            local code = row.actions[action.id]
            if code == "ok" then
                item.state = "available"
            else
                item.state, item.note = "unavailable", reasonText(code)
            end
        end
        items[i] = item
    end
    return items
end

--- Sends one launch request when the action is available and not already requested.
function FleetActions.launch(session, row, actionId, snapshot)
    local item
    for _, candidate in ipairs(FleetActions.describe(row, snapshot)) do
        if candidate.id == actionId then
            item = candidate
        end
    end
    if not item or item.state ~= "available" then
        return false
    end
    local kind
    for _, action in ipairs(FleetActions.LIST) do
        if action.id == actionId then
            kind = action.kind
        end
    end
    lastRequest = lastRequest + 1
    local key = entryKey(row.id, actionId)
    entries[key] = { session = session, request = lastRequest, kind = kind, status = "requesting" }
    byRequest[lastRequest] = key
    AddUITriggeredEvent("gt_fleet_action", "Launch", {
        request = lastRequest,
        action = actionId,
        ship = ConvertStringToLuaID(tostring(ConvertStringTo64Bit(row.id))),
    })
    return true
end

--- Forgets every request of a session; later replies for them are ignored.
function FleetActions.close(session)
    for key, entry in pairs(entries) do
        if entry.session == session then
            entries[key] = nil
            byRequest[entry.request] = nil
        end
    end
end

--- fn(session) is called when a reply changed what the session should show.
function FleetActions.setListener(fn)
    listener = fn
end

local field = GT_FleetData.field

local function onResult(_, param)
    local request = tonumber(param)
    local key = request and byRequest[request]
    local entry = key and entries[key]
    if not entry or entry.request ~= request then
        return -- reply for a closed session or an unknown request
    end
    local result = GetNPCBlackboard(GT_PlayerBridge.GetPlayerBlackboardId(), "$GT_FleetActionResult")
    local outcome = type(result) == "table" and field(result, "Outcome") or nil
    if type(result) ~= "table" or field(result, "Request") ~= request
        or (outcome ~= "launched" and outcome ~= "refused") or type(field(result, "Reason")) ~= "string" then
        -- Unknown outcome: the request stays pending. It is never repeated.
        DebugError(string.format("[GT Fleet] action reply for request %d rejected", request))
        return
    end
    byRequest[request] = nil
    entry.status, entry.reason, entry.at = outcome, field(result, "Reason"), GT_FleetData.now()
    if listener then
        listener(entry.session)
    end
end

RegisterEvent("gt.fleetActionResult", onResult)

_G.GT_FleetActions = FleetActions
return FleetActions
