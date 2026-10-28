--[[
GalaxyTrader fleet screen - FleetData
Requests observational fleet snapshots from md/gt_fleet_data.xml and accepts the reply
atomically. Owns blackboard decoding, identity conversion, schema validation and
stale/late-response handling. No rendering and no gameplay writes.

Wire (MD -> Lua), written by md.GT_Fleet_Data before 'gt.fleetSnapshotReady' (param = request):
  player.entity.$GT_FleetSnapshotShips  list of flat row tables (see readRow)
  player.entity.$GT_FleetSnapshot       header table: Schema, Session, Request, ObservedAt,
                                        Complete, ShipCount, ModificationsEffective, ModificationsReason
Row detail keys (all optional, see readDetail): Activity, ActivitySource, DestinationStation,
DestinationName, DestinationSector, DestinationLeg, CargoCapacity, CargoUsed, CargoWares.
Row qualification keys (see readQualification): QualState, QualClass, QualPilotLevel, QualRequiredLevel,
QualResearchTier.
Row reason keys (all optional, see readReasons): NoTradeReason, NoTradeSince, NoTradeSinceExact, OpUnreachable,
OpCargoDisposal, TrainingState.
Wire (MD -> Lua), written by md.GT_Fleet_Data.GT_Fleet_ModificationsChanged before 'gt.fleetModificationsChanged':
  player.entity.$GT_FleetModifications  table: Effective (bool), ReasonCode
Refresh events (MD -> Lua) from md.GT_Fleet_Data; each asks open sessions for a newer snapshot, at most one
request outstanding plus one follow-up. Nothing runs while the screen is closed.
  'gt.fleetShipsChanged'  no payload: level up, training completion, a pilot change with a known previous
                          pilot (not the init re-registration every GT order sends after each trade), Promote
  'gt.fleetShipStarted'   param = ship: a GT order started; refreshes only for a ship not in the snapshot
  'gt.fleetShipStopped'   param = ship: a GT order ended; refreshes only for a ship in the snapshot
]]

local ffi = require("ffi")
local C = ffi.C
ffi.cdef[[
    typedef struct {
        const char* id;
        const char* name;
        const char* icon;
        const char* description;
        const char* category;
        const char* categoryname;
        bool infinite;
        uint32_t requiredSkill;
    } OrderDefinition;
    bool GetOrderDefinition(OrderDefinition* result, const char* orderdef);
    double GetCurrentGameTime(void);
]]

local FleetData = {
    SCHEMA = 1,
    STALE_AFTER = 60, -- game seconds
    -- Activity codes md.GT_Fleet_Data may publish (md GT_Fleet_ReadShipDetail). "unknown" means no
    -- authoritative state identified an activity; it is never "idle" or "healthy".
    ACTIVITIES = {
        working = true, waiting = true, searching = true, training = true, repair = true,
        resupply = true, retreat = true, exchange = true, unknown = true,
    },
}

-- The GT ship actions of the fleet screen, in display order: the only list of their ids in Lua (FleetActions
-- builds its entries from it). The id is the wire id of md/gt_action_availability.xml GT_Avail_ForAction.
FleetData.ACTIONS = { "diagnose", "academy", "rename", "promote", "exchange" }

-- Row key carrying the availability code of an action ("ok" or a reason code): "Act" + the id with a
-- capital first letter, as md.GT_Fleet_Data writes it. A missing key means the availability is unknown.
function FleetData.actionRowKey(id)
    return "Act" .. string.upper(string.sub(id, 1, 1)) .. string.sub(id, 2)
end

local HEADER_KEY = "$GT_FleetSnapshot"
local SHIPS_KEY = "$GT_FleetSnapshotShips"
local MODIFICATIONS_KEY = "$GT_FleetModifications"

local sessions = {}
local lastRequest = 0
local listener = nil
local orderNames = {}

--- Value of an MD table key from the blackboard: MD `$Key` arrives as `Key`, or as `$Key` in some shapes.
function FleetData.field(t, key)
    local v = t[key]
    if v == nil then
        v = t["$" .. key]
    end
    return v
end
local field = FleetData.field

local function flag(v)
    return v == true or v == 1
end

local function text(v)
    return type(v) == "string" and v or nil
end

--- Canonical decimal string of a blackboard component/entity reference (64-bit safe).
--- MD components reach Lua as LuaIDs (blackboard values, raise_lua_event params); only ConvertIDTo64Bit
--- converts those, tostring() of a LuaID is not a numeric string.
function FleetData.idKey(value)
    if value == nil then
        return nil
    end
    local key = string.gsub(tostring(ConvertIDTo64Bit(value)), "[Uu]?[Ll][Ll]$", "")
    if not string.match(key, "^%d+$") or key == "0" then
        return nil
    end
    return key
end

local function orderName(orderId)
    local name = orderNames[orderId]
    if name == nil then
        local def = ffi.new("OrderDefinition")
        name = C.GetOrderDefinition(def, orderId) and ffi.string(def.name) or false
        orderNames[orderId] = name
    end
    return name or nil
end

local function readOnly(row)
    return setmetatable({}, {
        __index = row,
        __newindex = function() error("fleet snapshot rows are read-only", 2) end,
    })
end

-- Detail fields (ticket 05) are all optional: an absent key means "not observed" and reads as
-- unknown. A key that is present but invalid is a protocol error and rejects the reply, like a
-- malformed required field; it is never coerced into a plausible value.
local function amount(v)
    return type(v) == "number" and v == v and v >= 0 and v < math.huge
end

-- Returns the cargo fields, or false when the cargo block is invalid.
local function readCargo(raw)
    local capacity, used, wares = field(raw, "CargoCapacity"), field(raw, "CargoUsed"), field(raw, "CargoWares")
    if capacity == nil and used == nil and wares == nil then
        return {}
    end
    if not amount(capacity) or not amount(used) or (wares ~= nil and type(wares) ~= "table") then
        return false
    end
    local list = {}
    for i, entry in ipairs(wares or {}) do
        local wareName, count = type(entry) == "table" and text(field(entry, "Name")), type(entry) == "table" and field(entry, "Count")
        if not wareName or not amount(count) then
            return false
        end
        list[i] = readOnly({ name = wareName, count = count })
    end
    return { cargoCapacity = capacity, cargoUsed = used, cargoWares = list }
end

local function optionalText(raw, key)
    local v = field(raw, key)
    return v == nil or type(v) == "string"
end

local function readDetail(raw)
    local activity, leg = field(raw, "Activity"), field(raw, "DestinationLeg")
    if (activity ~= nil and not FleetData.ACTIVITIES[activity]) or (leg ~= nil and leg ~= "buy" and leg ~= "sell") then
        return nil
    end
    for _, key in ipairs({ "ActivitySource", "DestinationName", "DestinationSector" }) do
        if not optionalText(raw, key) then
            return nil
        end
    end
    local cargo = readCargo(raw)
    if not cargo then
        return nil
    end
    return {
        activity = activity or "unknown",
        activitySource = field(raw, "ActivitySource"),
        destinationId = FleetData.idKey(field(raw, "DestinationStation")),
        destinationName = field(raw, "DestinationName"),
        destinationSector = field(raw, "DestinationSector"),
        destinationLeg = leg,
        cargoCapacity = cargo.cargoCapacity,
        cargoUsed = cargo.cargoUsed,
        cargoWares = cargo.cargoWares,
    }
end

local function readActions(raw)
    local actions = {}
    for _, id in ipairs(FleetData.ACTIONS) do
        actions[id] = text(field(raw, FleetData.actionRowKey(id)))
    end
    return readOnly(actions)
end

-- Qualification facts of a row (md.GT_Fleet_Data.GT_Fleet_ReadQualification). The thresholds are MD's:
-- Lua only carries the levels MD reports. A row without any qualification key is unknown (state nil);
-- a row with inconsistent facts is invalid and rejects the whole snapshot like any other bad row.
local QUALIFICATION_STATES = { qualified = true, unqualified = true, unknown_class = true, unknown_pilot = true }

local function level(v)
    return type(v) == "number" and v >= 0 and v == math.floor(v) and v or nil
end

local function readQualification(raw)
    local state = field(raw, "QualState")
    if state == nil then
        return readOnly({})
    end
    local class, pilotLevel = field(raw, "QualClass"), field(raw, "QualPilotLevel")
    local requiredLevel, researchTier = field(raw, "QualRequiredLevel"), field(raw, "QualResearchTier")
    if not QUALIFICATION_STATES[state] or level(researchTier) == nil or researchTier > 3 then
        return nil
    end
    if (class ~= nil and type(class) ~= "string") or (pilotLevel ~= nil and level(pilotLevel) == nil)
        or (requiredLevel ~= nil and level(requiredLevel) == nil) then
        return nil
    end
    local needsLevels = state == "qualified" or state == "unqualified"
    if needsLevels and (class == nil or pilotLevel == nil or requiredLevel == nil) then
        return nil
    end
    if state == "unknown_class" and pilotLevel == nil then
        return nil
    end
    return readOnly({ state = state, class = class, pilotLevel = pilotLevel, requiredLevel = requiredLevel,
                      researchTier = researchTier })
end

-- Recorded attention facts (md.GT_Fleet_Data.GT_Fleet_ReadReasons), all optional. The no-trade record
-- is reason, start time and exactness together or nothing; anything else present but invalid rejects
-- the snapshot. Returns the fields, or nil when invalid.
local function readReasons(raw)
    local reason, since, exact = field(raw, "NoTradeReason"), field(raw, "NoTradeSince"), field(raw, "NoTradeSinceExact")
    local training = field(raw, "TrainingState")
    local noTrade
    if reason ~= nil or since ~= nil or exact ~= nil then
        if type(reason) ~= "string" or not amount(since) or (exact ~= true and exact ~= false and exact ~= 1 and exact ~= 0) then
            return nil
        end
        noTrade = readOnly({ reason = reason, since = since, sinceExact = exact == true or exact == 1 })
    end
    if training ~= nil and type(training) ~= "string" then
        return nil
    end
    return { noTrade = noTrade, trainingState = training, opUnreachable = flag(field(raw, "OpUnreachable")),
             opCargoDisposal = flag(field(raw, "OpCargoDisposal")) }
end

-- Returns the row, or nil and the name of the first invalid field.
local function readRow(raw)
    if type(raw) ~= "table" then
        return nil, "row"
    end
    local id = FleetData.idKey(field(raw, "Ship"))
    local idcode, name, roleOrderId = text(field(raw, "IdCode")), text(field(raw, "Name")), text(field(raw, "RoleOrderId"))
    local detail = readDetail(raw)
    local qualification = readQualification(raw)
    local reasons = readReasons(raw)
    local invalid = (not id and "Ship") or (not idcode and "IdCode") or (not name and "Name")
        or (not roleOrderId and "RoleOrderId") or (not detail and "detail") or (not qualification and "qualification")
        or (not reasons and "reasons")
    if invalid then
        return nil, invalid
    end
    for key, value in pairs(reasons) do
        detail[key] = value
    end
    detail.id = id
    detail.idcode = idcode
    detail.name = name
    detail.roleOrderId = roleOrderId
    detail.roleName = orderName(roleOrderId)
    detail.isSubordinate = flag(field(raw, "IsSubordinate"))
    detail.commanderId = FleetData.idKey(field(raw, "Commander"))
    detail.commanderName = text(field(raw, "CommanderName"))
    detail.pilotId = FleetData.idKey(field(raw, "Pilot"))
    detail.pilotName = text(field(raw, "PilotName"))
    detail.pilotKnown = flag(field(raw, "PilotKnown"))
    detail.sector = text(field(raw, "Sector"))
    detail.homeStationId = FleetData.idKey(field(raw, "HomeStation"))
    detail.homeStationName = text(field(raw, "HomeStationName"))
    detail.homeSectorId = FleetData.idKey(field(raw, "HomeSector"))
    detail.homeSectorName = text(field(raw, "HomeSectorName"))
    detail.actions = readActions(raw)
    detail.qualification = qualification
    return readOnly(detail)
end

-- Returns snapshot or nil, error ("malformed" | "unsupported"), and what failed (for the log).
local function readSnapshot(header, rawShips, session, request)
    if type(header) ~= "table" then
        return nil, "malformed", "no header"
    end
    if field(header, "Schema") ~= FleetData.SCHEMA then
        return nil, "unsupported", "schema " .. tostring(field(header, "Schema"))
    end
    local count, observedAt = field(header, "ShipCount"), field(header, "ObservedAt")
    if field(header, "Session") ~= session or field(header, "Request") ~= request
        or not flag(field(header, "Complete")) or type(count) ~= "number" or type(observedAt) ~= "number" then
        return nil, "malformed", "header"
    end
    -- An empty MD list may arrive as nil; only a zero count makes that valid.
    if rawShips == nil and count == 0 then
        rawShips = {}
    end
    if type(rawShips) ~= "table" or #rawShips ~= count then
        return nil, "malformed", string.format("%s rows for ShipCount %d", type(rawShips) == "table" and #rawShips or type(rawShips), count)
    end
    local ships, byId = {}, {}
    for i = 1, count do
        local row, invalid = readRow(rawShips[i])
        if not row then
            local raw, idcode, values = rawShips[i], "?", {}
            if type(raw) == "table" then
                idcode = text(field(raw, "IdCode")) or "?"
                for key, value in pairs(raw) do
                    local shown = tostring(value)
                    if type(value) == "table" then
                        local first = {}
                        for k, v in pairs(type(value[1]) == "table" and value[1] or {}) do
                            first[#first + 1] = string.format("%s=%s:%s", tostring(k), type(v), tostring(v))
                        end
                        shown = string.format("#%d{%s}", #value, table.concat(first, ","))
                    end
                    values[#values + 1] = string.format("%s=%s:%s", tostring(key), type(value), shown)
                end
                table.sort(values)
            end
            return nil, "malformed", string.format("row %d (%s): %s [%s]", i, idcode, invalid, table.concat(values, " "))
        end
        -- A reason cannot have started after MD observed the ship (same player.age clock).
        if byId[row.id] or (row.noTrade and row.noTrade.since > observedAt) then
            return nil, "malformed", string.format("row %d (%s): %s", i, row.idcode, byId[row.id] and "duplicate ship" or "NoTradeSince")
        end
        ships[i], byId[row.id] = row, row
    end
    -- Effective modifications state when MD collected the snapshot (optional key: absent = not shown).
    local modifications = { effective = flag(field(header, "ModificationsEffective")),
                            reason = text(field(header, "ModificationsReason")) }
    return { schema = FleetData.SCHEMA, session = session, request = request, observedAt = observedAt,
             ships = ships, byId = byId, modifications = modifications }
end

local function onSnapshotReady(_, param)
    local request = tonumber(param)
    local session, s
    for id, entry in pairs(sessions) do
        if request and entry.request == request then
            session, s = id, entry
        end
    end
    if not s then
        return -- late reply for a closed session or a superseded request
    end
    s.request = nil
    local player = GT_PlayerBridge.GetPlayerBlackboardId()
    local snapshot, err, invalid = readSnapshot(GetNPCBlackboard(player, HEADER_KEY), GetNPCBlackboard(player, SHIPS_KEY), session, request)
    if snapshot then
        s.snapshot, s.error = snapshot, nil
    else
        s.error = err
        DebugError(string.format("[GT Fleet] snapshot %d rejected: %s - %s", request, err, invalid))
    end
    if listener then
        listener(session)
    end
    if s.again then
        s.again = nil
        FleetData.request(session)
    end
end

-- Asks for a newer snapshot. While a request is outstanding its reply may predate the change, so one more
-- request follows that reply; further changes add nothing.
local function refresh(id, s)
    if s.request then
        s.again = true
    else
        FleetData.request(id)
    end
end

-- 'gt.fleetShipsChanged': a level up, a training completion, a real pilot change or a finished Promote.
local function onShipsChanged()
    for id, s in pairs(sessions) do
        refresh(id, s)
    end
end

-- 'gt.fleetShipStarted' / 'gt.fleetShipStopped' (param = ship): a GT order started or ended. Every GT order
-- also restarts after each trade, so only a membership change refreshes: a ship that is not in the
-- session's snapshot started (joined), or a ship that is in it stopped (left). Without an accepted snapshot
-- there is no membership to compare; the open request or Refresh supplies the first one.
local function onShipStarted(_, ship)
    local key = FleetData.idKey(ship)
    if not key then
        return
    end
    for id, s in pairs(sessions) do
        if s.snapshot and not s.snapshot.byId[key] then
            refresh(id, s)
        end
    end
end

local function onShipStopped(_, ship)
    local key = FleetData.idKey(ship)
    if not key then
        return
    end
    for id, s in pairs(sessions) do
        if s.snapshot and s.snapshot.byId[key] then
            refresh(id, s)
        end
    end
end

-- md.GT_Fleet_Data.GT_Fleet_ModificationsChanged: the settings menu changed the modifications toggle or the
-- vanilla-XP-only mode. The published state is newer than any snapshot collected before it, so it replaces
-- the snapshot's flag for every open session until the session ends (later events replace it again).
local function onModificationsChanged()
    local open = {}
    for id in pairs(sessions) do
        open[#open + 1] = id
    end
    if #open == 0 then
        return -- nothing to update; the blackboard is not even read
    end
    local raw = GetNPCBlackboard(GT_PlayerBridge.GetPlayerBlackboardId(), MODIFICATIONS_KEY)
    local effective
    if type(raw) == "table" then
        effective = field(raw, "Effective")
    end
    if effective == 1 or effective == 0 then
        effective = effective == 1
    end
    if type(effective) ~= "boolean" then
        DebugError("[GT Fleet] modifications state rejected: missing or invalid Effective flag")
        return
    end
    local state = { effective = effective, reason = text(field(raw, "ReasonCode")) }
    for _, id in ipairs(open) do
        sessions[id].modifications = state
        if listener then
            listener(id)
        end
    end
end

function FleetData.open(session)
    sessions[session] = sessions[session] or {}
end

function FleetData.close(session)
    sessions[session] = nil
end

--- Sends one request for the session; a request already outstanding is not repeated.
function FleetData.request(session)
    local s = sessions[session]
    if not s or s.request then
        return false
    end
    lastRequest = lastRequest + 1
    s.request, s.requestedAt = lastRequest, C.GetCurrentGameTime()
    AddUITriggeredEvent("gt_fleet_data", "RequestSnapshot", { session = session, request = lastRequest })
    return true
end

--- Bounded refresh while the screen is open: one request once the accepted snapshot is STALE_AFTER old,
--- and never sooner than STALE_AFTER after the previous request, so a rejected reply is not retried at once.
--- Without an accepted snapshot nothing is requested here (the open request or Refresh supplies one).
function FleetData.refreshIfStale(session)
    local s = sessions[session]
    if not s or s.request or not s.snapshot then
        return false
    end
    local now = C.GetCurrentGameTime()
    if now - s.snapshot.observedAt < FleetData.STALE_AFTER or now - s.requestedAt < FleetData.STALE_AFTER then
        return false
    end
    return FleetData.request(session)
end

--- Session state: status "closed" | "loading" | "error" | "ready".
--- ready carries the accepted snapshot; error is set when the latest reply was rejected.
function FleetData.view(session)
    local s = sessions[session]
    if not s then
        return { status = "closed" }
    end
    local status = s.snapshot and "ready" or (s.error and "error" or "loading")
    return { status = status, snapshot = s.snapshot, error = s.error, pending = s.request ~= nil,
             modifications = s.modifications or (s.snapshot and s.snapshot.modifications) }
end

--- Game seconds since the snapshot was observed by MD (player.age clock).
function FleetData.age(snapshot)
    return C.GetCurrentGameTime() - snapshot.observedAt
end

--- Current game time on the same clock as snapshot.observedAt.
function FleetData.now()
    return C.GetCurrentGameTime()
end

function FleetData.setListener(fn)
    listener = fn
end

RegisterEvent("gt.fleetSnapshotReady", onSnapshotReady)
RegisterEvent("gt.fleetModificationsChanged", onModificationsChanged)
RegisterEvent("gt.fleetShipsChanged", onShipsChanged)
RegisterEvent("gt.fleetShipStarted", onShipStarted)
RegisterEvent("gt.fleetShipStopped", onShipStopped)

_G.GT_FleetData = FleetData
return FleetData
