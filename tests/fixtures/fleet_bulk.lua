-- Engine double for the fleet bulk edit tests; loaded after fleet_ui.lua.
-- Stands in for the native order API the map's order editor uses: default and planned default
-- order slots, order parameters with their declared input ranges, the order queue length and
-- commanders. Every mutating call is logged in `writes`.

local C = require("ffi").C
engine, writes = {}, {}

local function dec(v) return tostring(v):match("(%d+)") end
local function ship(v) return engine[dec(v)] end
local function copy(params)
    local out = {}
    for i, p in ipairs(params) do
        local e = {}
        for k, v in pairs(p) do e[k] = v end
        out[i] = e
    end
    return out
end
local function log(fn, id, ...) writes[#writes + 1] = { fn = fn, ship = dec(id), args = { ... } } end

local function number(name, value, min, max, step)
    return { name = name, type = "number", value = value, editable = true,
             inputparams = { min = min, max = max, step = step or 1, startvalue = min } }
end
local function flag(name, value) return { name = name, type = "bool", value = value and 1 or 0, editable = true } end
local function object(name) return { name = name, type = "object", value = "station" } end
local function default(value, fallback) if value == nil then return fallback end return value end

-- Parameter lists as each order declares them (only the parts the edit reads; order matters for indices).
-- Notification and trade preference parameters follow the range ones with each order's declared scale.
function orderParams(role, o)
    o = o or {}
    local cap, buy, sell = o.cap or 5, o.buy or 1, o.sell or 1
    local notify, logbook = number("notifications", o.notify or 1, 0, 2), flag("logbookentries", default(o.logbook, true))
    local penalty, backtrack = number("distancepenalty", o.penalty or 50, 0, 100, 5), number("backtrackTolerance", o.backtrack or 1, 0, 5)
    if role == "GalaxyTraderMK1" then
        return { object("homeStation"), number("maxsell", sell, 1, cap), flag("autoJumpDistanceByLevel", o.auto),
                 notify, logbook, flag("allowmultitrade", default(o.multitrade, true)), backtrack }
    elseif role == "GalaxyTraderMK3" then
        return { object("home"), number("maxbuy", buy, 1, cap), number("maxsell", sell, 1, cap),
                 flag("autoJumpDistanceByLevel", o.auto), notify, logbook, penalty }
    elseif role == "GalaxyTraderMK2" then
        return { object("homeStation"), number("maxDistance", sell, 1, cap), notify, logbook }
    elseif role == "GalaxyTraderMK4Supply" then
        return { object("home"), number("jumpDistanceCoverage", sell, 1, cap), number("jumpDistanceBuy", buy, 1, cap),
                 logbook, number("maxTrades", o.maxTrades or 3, 1, 3), backtrack, penalty }
    elseif role == "GalaxyMiner" then
        return { object("homeStation"), number("maxGatherDistance", buy, 0, cap), number("maxSellDistance", sell, 0, cap),
                 notify, logbook }
    end
    return {}
end

-- Engine state of snapshot ship i (same id as mdShip(i)).
function gtShip(i, role, o)
    o = o or {}
    local id = o.id or string.format("1844674407370955%04d", i)
    engine[id] = { exists = true, owned = o.owned ~= false, queued = o.queued or 0, commander = o.commander,
                   refuse = o.refuse, ignoreCommit = o.ignoreCommit,
                   default = { orderdef = role, params = o.params or orderParams(role, o) },
                   planned = o.draft and { orderdef = role, params = orderParams(role, o) } or nil }
    return engine[id]
end
function shipId(i) return string.format("1844674407370955%04d", i) end
function param(i, name, slot)
    for _, p in ipairs(engine[shipId(i)][slot or "default"].params) do
        if p.name == name then return p.value end
    end
end
function writesTo(i)
    local n = 0
    for _, w in ipairs(writes) do if w.ship == shipId(i) then n = n + 1 end end
    return n
end
function writeCalls(fn)
    local n = 0
    for _, w in ipairs(writes) do if w.fn == fn then n = n + 1 end end
    return n
end

IsValidComponent = function(id) local s = ship(id); return s ~= nil and s.exists end
GetComponentData = function(id, key)
    assert(key == "isplayerowned", key)
    return ship(id).owned
end
GetCommander = function(id)
    local s = ship(id)
    return s and s.commander and luaId(s.commander) or nil
end
C.IsComponentClass = function(id, class) return class == "ship" and ship(id) ~= nil end
C.GetDefaultOrder = function(buf, id)
    local s = ship(id)
    if not s or not s.default then return false end
    buf.orderdef = s.default.orderdef
    return true
end
C.GetPlannedDefaultOrder = function(buf, id)
    local s = ship(id)
    if not s or not s.planned then return false end
    buf.orderdef = s.planned.orderdef
    return true
end
C.GetNumOrders = function(id) return ship(id).queued end
GetOrderParams = function(id, slot)
    local s = ship(id)
    local order = slot == "default" and s.default or slot == "planneddefault" and s.planned
    assert(order, "no order in slot " .. tostring(slot))
    return copy(order.params)
end
C.CreateOrder = function(id, orderdef, default)
    log("CreateOrder", id, orderdef, default)
    assert(default == true, "only the planned default slot is used")
    local s = ship(id)
    s.planned = { orderdef = orderdef, params = orderParams(orderdef) }
    return 1
end
CopyDefaultOrderParamsForPlanning = function(id)
    log("CopyDefaultOrderParamsForPlanning", id)
    local s = ship(id)
    s.planned.params = copy(s.default.params)
end
SetOrderParam = function(id, slot, index, listIndex, value)
    log("SetOrderParam", id, slot, index, listIndex, value)
    assert(slot == "planneddefault", "settings are edited on the planned default only")
    local entry = ship(id).planned.params[index]
    if entry.type == "bool" then
        -- menu_map.lua writes a Lua boolean; GetOrderParams reports bool values as 0/1.
        assert(type(value) == "boolean", "bool parameter written as " .. type(value))
        value = value and 1 or 0
    end
    entry.value = value
end
C.EnablePlannedDefaultOrder = function(id, checkonly)
    local s = ship(id)
    if checkonly then return s.planned ~= nil and not s.refuse end
    log("EnablePlannedDefaultOrder", id, checkonly)
    if not s.ignoreCommit then s.default, s.planned = s.planned, nil end
    return true
end
C.RemovePlannedDefaultOrder = function(id)
    log("RemovePlannedDefaultOrder", id)
    ship(id).planned = nil
end

-- Inspection helpers over the bulk edit section of the detail pane.
local function cellText(cell)
    local t = cell and cell.text
    if type(t) == "function" then t = t() end
    return t
end
local function detailTable() return menu.infoFrame.tables[#menu.infoFrame.tables] end
-- The status text of a ship line in the edit section ("<status>: <detail>").
function editLine(shipLabel)
    for _, row in ipairs(detailTable().rows) do
        if cellText(rawget(row, 1)) == shipLabel then return cellText(rawget(row, 2)) end
    end
end
function editText()
    local parts = {}
    for _, row in ipairs(detailTable().rows) do
        for col = 1, 2 do
            local text = cellText(rawget(row, col))
            if text and text ~= "" then parts[#parts + 1] = text end
        end
    end
    return table.concat(parts, "\n")
end
-- Chooses a value in the field dropdown whose label starts with `label` (nil = leave unchanged).
function chooseValue(label, value)
    for _, row in ipairs(detailTable().rows) do
        local first, second = rawget(row, 1), rawget(row, 2)
        local text = cellText(first)
        if second and second.dropdown and text and text:sub(1, #label) == label then
            return second.handlers.onDropDownConfirmed(nil, value ~= nil and tostring(value) or "keep")
        end
    end
    error("no value choice for " .. label)
end
function valueOptions(label)
    for _, row in ipairs(detailTable().rows) do
        local text = cellText(rawget(row, 1))
        local second = rawget(row, 2)
        if second and second.dropdown and text and text:sub(1, #label) == label then
            local ids = {}
            for _, o in ipairs(second.dropdown.options) do ids[#ids + 1] = o.id end
            return table.concat(ids, ",")
        end
    end
end
-- Clicks a button of the edit section (the detail pane is the last table).
function clickEdit(label)
    for _, row in ipairs(detailTable().rows) do
        for col = 1, 2 do
            local cell = rawget(row, col)
            if cell and cell.button and cellText(cell) == label then
                assert(cell.button.active ~= false, "button inactive: " .. label)
                return cell.handlers.onClick()
            end
        end
    end
    error("no edit button " .. label)
end
function editButtonActive(label)
    for _, row in ipairs(detailTable().rows) do
        for col = 1, 2 do
            local cell = rawget(row, col)
            if cell and cell.button and cellText(cell) == label then return cell.button.active ~= false end
        end
    end
end
