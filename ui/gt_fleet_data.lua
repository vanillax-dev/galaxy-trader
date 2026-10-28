--[[
GalaxyTrader fleet screen - FleetData
Requests observational fleet snapshots from md/gt_fleet_data.xml and accepts the reply
atomically. Owns blackboard decoding, identity conversion, schema validation and
stale/late-response handling. No rendering and no gameplay writes.

Wire (MD -> Lua), written by md.GT_Fleet_Data before 'gt.fleetSnapshotReady' (param = request):
  player.entity.$GT_FleetSnapshotShips  list of flat row tables (see readRow)
  player.entity.$GT_FleetSnapshot       header table: Schema, Session, Request, ObservedAt,
                                        Complete, ShipCount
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
    if not id or not idcode or not name or not roleOrderId then
        return nil
    end
    return readOnly({
        id = id,
        idcode = idcode,
        name = name,
        roleOrderId = roleOrderId,
        roleName = orderName(roleOrderId),
        isSubordinate = flag(field(raw, "IsSubordinate")),
        commanderId = FleetData.idKey(field(raw, "Commander")),
        commanderName = text(field(raw, "CommanderName")),
        pilotId = FleetData.idKey(field(raw, "Pilot")),
        pilotName = text(field(raw, "PilotName")),
        pilotKnown = flag(field(raw, "PilotKnown")),
        sector = text(field(raw, "Sector")),
        homeStationId = FleetData.idKey(field(raw, "HomeStation")),
        homeStationName = text(field(raw, "HomeStationName")),
        homeSectorId = FleetData.idKey(field(raw, "HomeSector")),
        homeSectorName = text(field(raw, "HomeSectorName")),
        actions = readActions(raw),
    })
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
