--[[
GalaxyTrader fleet screen - FleetData
Requests observational fleet snapshots from md/gt_fleet_data.xml and accepts the reply
atomically. Owns blackboard decoding, identity conversion, schema validation and
stale/late-response handling. No rendering and no gameplay writes.

Wire (MD -> Lua), written by md.GT_Fleet_Data before 'gt.fleetSnapshotReady' (param = request):
  player.entity.$GT_FleetSnapshotShips  list of flat row tables (see readRow)
  player.entity.$GT_FleetSnapshot       header table: Schema, Session, Request, ObservedAt,
                                        Complete, ShipCount
Row detail keys (all optional, see readDetail): Activity, ActivitySource, DestinationStation,
DestinationName, DestinationSector, DestinationLeg, CargoCapacity, CargoUsed, CargoWares.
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

-- Row key carrying the availability code of each ship action (md/gt_action_availability.xml): "ok"
-- or a reason code. A missing key means the availability is unknown.
FleetData.ACTIONS = {
    diagnose = "ActDiagnose", academy = "ActAcademy", rename = "ActRename",
    promote = "ActPromote", exchange = "ActExchange",
}

local HEADER_KEY = "$GT_FleetSnapshot"
local SHIPS_KEY = "$GT_FleetSnapshotShips"

local sessions = {}
local lastRequest = 0
local listener = nil
local orderNames = {}

local function field(t, key)
    local v = t[key]
    if v == nil then
        v = t["$" .. key]
    end
    return v
end

local function flag(v)
    return v == true or v == 1
end

local function text(v)
    return type(v) == "string" and v or nil
end

--- Canonical decimal string of a blackboard component/entity reference (64-bit safe).
function FleetData.idKey(value)
    if value == nil then
        return nil
    end
    local key = string.gsub(tostring(ConvertStringTo64Bit(tostring(value))), "[Uu]?[Ll][Ll]$", "")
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
    for id, key in pairs(FleetData.ACTIONS) do
        actions[id] = text(field(raw, key))
    end
    return readOnly(actions)
end

local function readRow(raw)
    if type(raw) ~= "table" then
        return nil
    end
    local id = FleetData.idKey(field(raw, "Ship"))
    local idcode, name, roleOrderId = text(field(raw, "IdCode")), text(field(raw, "Name")), text(field(raw, "RoleOrderId"))
    local detail = readDetail(raw)
    if not id or not idcode or not name or not roleOrderId or not detail then
        return nil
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
    return readOnly(detail)
end

-- Returns snapshot or nil, error ("malformed" | "unsupported").
local function readSnapshot(header, rawShips, session, request)
    if type(header) ~= "table" then
        return nil, "malformed"
    end
    if field(header, "Schema") ~= FleetData.SCHEMA then
        return nil, "unsupported"
    end
    local count, observedAt = field(header, "ShipCount"), field(header, "ObservedAt")
    if field(header, "Session") ~= session or field(header, "Request") ~= request
        or not flag(field(header, "Complete")) or type(count) ~= "number" or type(observedAt) ~= "number" then
        return nil, "malformed"
    end
    -- An empty MD list may arrive as nil; only a zero count makes that valid.
    if rawShips == nil and count == 0 then
        rawShips = {}
    end
    if type(rawShips) ~= "table" or #rawShips ~= count then
        return nil, "malformed"
    end
    local ships, byId = {}, {}
    for i = 1, count do
        local row = readRow(rawShips[i])
        if not row or byId[row.id] then
            return nil, "malformed"
        end
        ships[i], byId[row.id] = row, row
    end
    return { schema = FleetData.SCHEMA, session = session, request = request, observedAt = observedAt,
             ships = ships, byId = byId }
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
    local snapshot, err = readSnapshot(GetNPCBlackboard(player, HEADER_KEY), GetNPCBlackboard(player, SHIPS_KEY), session, request)
    if snapshot then
        s.snapshot, s.error = snapshot, nil
    else
        s.error = err
        DebugError(string.format("[GT Fleet] snapshot %d rejected: %s", request, err))
    end
    if listener then
        listener(session)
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
    s.request = lastRequest
    AddUITriggeredEvent("gt_fleet_data", "RequestSnapshot", { session = session, request = lastRequest })
    return true
end

--- Session state: status "closed" | "loading" | "error" | "ready".
--- ready carries the accepted snapshot; error is set when the latest reply was rejected.
function FleetData.view(session)
    local s = sessions[session]
    if not s then
        return { status = "closed" }
    end
    local status = s.snapshot and "ready" or (s.error and "error" or "loading")
    return { status = status, snapshot = s.snapshot, error = s.error, pending = s.request ~= nil }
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

_G.GT_FleetData = FleetData
return FleetData
