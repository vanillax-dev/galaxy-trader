--[[
Vanilla X order settings copy - shared core (no mod-specific names or texts in this file).

Copies the default-order settings of one ship to others running the same order, by parameter NAME,
never by position in the parameter list. A mod supplies the rules per order (what is never copied,
which hidden values may be copied, which numbers are lowered to the target's limit instead of
refusing) and its own checks; this file only reads, plans and writes.

  capture(orderdef, params, rules)        -> capture | nil, reason
  plan(capture, target, rules, env)       -> { status = "change" | "same" | "refused", ... }
  write(ship, orderdef, changes, engine)  -> { status = "applied" | "rejected" | "unknown", reason, detail }
  engine()                                -> the real engine calls (the default for write)

The writer uses the native planned-default workflow of the map's order editor (menu_map.lua
copyDefaultOrderForPlanning / buttonDefaultOrderConfirm): CreateOrder as planned default,
CopyDefaultOrderParamsForPlanning, SetOrderParam on "planneddefault", EnablePlannedDefaultOrder
check, commit, then reads the default order back. Every draft it creates is committed or removed
before it returns. A list parameter is replaced as vanilla edits one (menu_map
checkboxOrderPlayerOverride): RemoveOrderListParam from the last entry to the first, then one
SetOrderParam with a nil list index per entry.

Several mods may ship this file; the highest VERSION loaded wins and the others return it.
]]

local VERSION = 1
local existing = rawget(_G, "VX_OrderSettingsCopy")
if type(existing) == "table" and (tonumber(existing.VERSION) or 0) >= VERSION then
    return existing
end

local Copy = { VERSION = VERSION, SCHEMA = 1 }

-- Parameter types copied as plain values. object and position name one place or station of the
-- ship's own job and are never copied; internal values only when the rules allow the name.
local VALUE_TYPES = { number = true, bool = true, time = true, length = true, money = true, ware = true,
                      string = true, sector = true, list = true, internal = true }

local function readonly(entry)
    local input = entry.inputparams
    return entry.editable == false or entry.playerreadonly == 1 or entry.playerreadonly == true
        or (type(input) == "table" and (input.playerreadonly == 1 or input.playerreadonly == true))
end

local function boolean(value)
    if value == true or value == 1 then return true end
    if value == false or value == 0 then return false end
    return nil
end

-- One rule set lookup: global never-list plus the order's own.
local function orderRules(rules, orderdef)
    return type(rules) == "table" and type(rules.orders) == "table" and rules.orders[orderdef] or nil
end

local function never(rules, order, name)
    return (type(rules.never) == "table" and rules.never[name]) or (type(order.never) == "table" and order.never[name]) or false
end

local function flag(order, key, name)
    return type(order[key]) == "table" and order[key][name] == true
end

-- A value's comparable key. Components and other engine handles go through tostring; tables are
-- keyed entry by entry in their order (lists and internal id lists keep their order).
local function key(value)
    local kind = type(value)
    if kind == "table" then
        local parts = {}
        for i, item in ipairs(value) do
            parts[i] = key(item)
        end
        return "[" .. table.concat(parts, ",") .. "]"
    end
    if kind == "boolean" then
        return value and "true" or "false"
    end
    if kind == "number" then
        return string.format("%.17g", value)
    end
    return kind .. ":" .. tostring(value)
end
Copy.key = key

-- The value as it is written and compared: bool parameters as true/false (GetOrderParams reports
-- 0/1), numbers as numbers, everything else unchanged.
local function normal(entryType, value)
    if entryType == "bool" then
        return boolean(value)
    end
    if entryType == "number" or entryType == "time" or entryType == "length" or entryType == "money" then
        return tonumber(value)
    end
    return value
end
Copy.normal = normal

local function itemType(entry)
    return type(entry.inputparams) == "table" and entry.inputparams.type or nil
end

--- Reads the copyable settings of a default order (a GetOrderParams list) by parameter name.
--- Returns nil and "unsupported" for an order the rules do not cover.
function Copy.capture(orderdef, params, rules)
    local order = orderRules(rules, orderdef)
    if not order then
        return nil, "unsupported"
    end
    if type(params) ~= "table" then
        return nil, "noParams"
    end
    local capture = { schema = Copy.SCHEMA, orderdef = orderdef, names = {}, values = {} }
    for _, entry in ipairs(params) do
        local name, kind = entry.name, entry.type
        local wanted = type(name) == "string" and VALUE_TYPES[kind] and not never(rules, order, name)
            and (kind ~= "internal" or flag(order, "internal", name))
        if wanted and not readonly(entry) then
            local value = normal(kind, entry.value)
            if value ~= nil or kind == "list" then
                if kind == "list" then
                    local items = {}
                    for i, item in ipairs(type(entry.value) == "table" and entry.value or {}) do
                        items[i] = item
                    end
                    value = items
                end
                capture.names[#capture.names + 1] = name
                local input = type(entry.inputparams) == "table" and entry.inputparams or {}
                capture.values[name] = { type = kind, itemType = itemType(entry), value = value, text = entry.text,
                                         min = tonumber(input.min), step = tonumber(input.step) }
            end
        end
    end
    return capture
end

-- Same number scale as the source (min and step), so a value means the same on both ships.
local function sameScale(source, entry)
    local input = type(entry.inputparams) == "table" and entry.inputparams or {}
    return tonumber(input.min) == source.min and tonumber(input.step) == source.step
end

local function refused(reason, arg)
    return { status = "refused", reason = reason, arg = arg }
end

--[[
What copying `capture` onto one target would do. target = { orderdef, params (GetOrderParams list) }.
env (all optional):
  exists(item, itemType)   false for a list entry that no longer exists (a destroyed station)
  validate(orderdef, before, after)  first NEW error message the copy introduces, or nil;
                           before/after are { name, value } lists in the target's parameter order
Result:
  change   changes = { name, index, type, from, to, text, count (entries before, lists) },
           notes = { capped = { { name, text, to } }, dropped = n }
  same     notes as above
  refused  reason "differentOrder" (arg = the target's order) | "noSetting" (arg = parameter name)
           | "limit" (arg = the target's limit) | "check" (arg = the validator's message)
]]
function Copy.plan(capture, target, rules, env)
    env = env or {}
    if target.orderdef ~= capture.orderdef then
        return refused("differentOrder", target.orderdef)
    end
    local order = orderRules(rules, capture.orderdef) or {}
    local byName = {}
    for index, entry in ipairs(type(target.params) == "table" and target.params or {}) do
        if type(entry.name) == "string" then
            byName[entry.name] = { index = index, entry = entry }
        end
    end
    local changes, notes, edited = {}, { capped = {}, dropped = 0 }, {}
    for _, name in ipairs(capture.names) do
        local source, found = capture.values[name], byName[name]
        local entry = found and found.entry
        if not entry or entry.type ~= source.type or itemType(entry) ~= source.itemType or readonly(entry)
            or not sameScale(source, entry) then
            return refused("noSetting", name)
        end
        local want, have = source.value, normal(entry.type, entry.value)
        local count
        if source.type == "list" then
            local kept = {}
            for _, item in ipairs(want) do
                if env.exists == nil or env.exists(item, source.itemType) ~= false then
                    kept[#kept + 1] = item
                else
                    notes.dropped = notes.dropped + 1
                end
            end
            want = kept
            have = type(entry.value) == "table" and entry.value or {}
            count = #have
        elseif type(want) == "number" and type(entry.inputparams) == "table" then
            local min, max = tonumber(entry.inputparams.min), tonumber(entry.inputparams.max)
            if max and want > max then
                if not flag(order, "capped", name) then
                    return refused("limit", max)
                end
                want = max
                notes.capped[#notes.capped + 1] = { name = name, text = entry.text, to = max }
            elseif min and want < min then
                return refused("noSetting", name)
            end
        end
        if key(want) ~= key(have) then
            changes[#changes + 1] = { name = name, index = found.index, type = source.type, itemType = source.itemType,
                                      from = have, to = want, text = entry.text, count = count }
            edited[name] = want
        end
    end
    if #changes == 0 then
        return { status = "same", notes = notes }
    end
    if env.validate then
        local before, after = {}, {}
        for _, entry in ipairs(target.params) do
            before[#before + 1] = { name = entry.name, value = entry.value }
            local value = edited[entry.name]
            if value == nil then value = entry.value end
            after[#after + 1] = { name = entry.name, value = value }
        end
        local message = env.validate(capture.orderdef, before, after)
        if message then
            return refused("check", message)
        end
    end
    return { status = "change", changes = changes, notes = notes }
end

--- True when a read-back parameter holds the planned value of a change.
function Copy.confirms(change, entry)
    if not entry or entry.name ~= change.name then
        return false
    end
    if change.type == "list" then
        return key(type(entry.value) == "table" and entry.value or {}) == key(change.to)
    end
    return key(normal(change.type, entry.value)) == key(change.to)
end

-- The real engine calls. ship is the ship's id as a string (ConvertStringTo64Bit/ToLuaID input).
function Copy.engine()
    local ffi = require("ffi")
    local C = ffi.C
    for _, declaration in ipairs({
        "bool GetDefaultOrder(Order* result, UniverseID controllableid);",
        "bool GetPlannedDefaultOrder(Order* result, UniverseID controllableid);",
        "uint32_t CreateOrder(UniverseID controllableid, const char* orderid, bool default);",
        "bool EnablePlannedDefaultOrder(UniverseID controllableid, bool checkonly);",
        "void RemovePlannedDefaultOrder(UniverseID controllableid);",
    }) do pcall(ffi.cdef, declaration) end
    local function ids(ship)
        return ConvertStringTo64Bit(ship), ConvertStringToLuaID(ship)
    end
    return {
        createPlanned = function(ship, orderdef)
            local id = ids(ship)
            C.CreateOrder(id, orderdef, true)
            return C.GetPlannedDefaultOrder(ffi.new("Order"), id)
        end,
        copyParams = function(ship)
            CopyDefaultOrderParamsForPlanning((ids(ship)))
        end,
        setParam = function(ship, index, value)
            local _, lid = ids(ship)
            SetOrderParam(lid, "planneddefault", index, nil, value)
        end,
        listItem = function(item, itemTypeName)
            if itemTypeName == "object" then
                return ConvertStringToLuaID(tostring(item))
            end
            return item
        end,
        removeListEntry = function(ship, index, listIndex)
            local _, lid = ids(ship)
            RemoveOrderListParam(lid, "planneddefault", index, listIndex)
        end,
        plannedParams = function(ship)
            local _, lid = ids(ship)
            return GetOrderParams(lid, "planneddefault")
        end,
        check = function(ship)
            return C.EnablePlannedDefaultOrder((ids(ship)), true)
        end,
        discard = function(ship)
            C.RemovePlannedDefaultOrder((ids(ship)))
        end,
        commit = function(ship)
            C.EnablePlannedDefaultOrder((ids(ship)), false)
        end,
        defaultOrderdef = function(ship)
            local buf = ffi.new("Order")
            if C.GetDefaultOrder(buf, (ids(ship))) then
                return ffi.string(buf.orderdef)
            end
        end,
        defaultParams = function(ship)
            local _, lid = ids(ship)
            return GetOrderParams(lid, "default")
        end,
    }
end

--[[
Writes the planned changes through the planned-default workflow. engine defaults to Copy.engine().
Result status:
  applied   the default order reads back with every planned value
  rejected  reason "refused": the game made no draft, or its check refused the draft (draft removed)
  unknown   reason "unconfirmed": committed, but the read-back did not show the values;
            detail "noReadback" when the engine reported no parameters at all
]]
function Copy.write(ship, orderdef, changes, engine)
    engine = engine or Copy.engine()
    if not engine.createPlanned(ship, orderdef) then
        return { status = "rejected", reason = "refused" }
    end
    engine.copyParams(ship)
    local planned
    for _, change in ipairs(changes) do
        if change.type == "list" then
            planned = planned or engine.plannedParams(ship)
            local entry = type(planned) == "table" and planned[change.index]
            local count = entry and entry.name == change.name and type(entry.value) == "table" and #entry.value or nil
            if count == nil then
                engine.discard(ship)
                return { status = "rejected", reason = "refused" }
            end
            for listIndex = count, 1, -1 do
                engine.removeListEntry(ship, change.index, listIndex)
            end
            for _, item in ipairs(change.to) do
                engine.setParam(ship, change.index, engine.listItem(item, change.itemType))
            end
        else
            engine.setParam(ship, change.index, change.to)
        end
    end
    if not engine.check(ship) then
        engine.discard(ship)
        return { status = "rejected", reason = "refused" }
    end
    engine.commit(ship)
    if engine.defaultOrderdef(ship) == orderdef then
        local params = engine.defaultParams(ship)
        if type(params) ~= "table" then
            return { status = "unknown", reason = "unconfirmed", detail = "noReadback" }
        end
        for _, change in ipairs(changes) do
            if not Copy.confirms(change, params[change.index]) then
                return { status = "unknown", reason = "unconfirmed" }
            end
        end
        return { status = "applied" }
    end
    return { status = "unknown", reason = "unconfirmed" }
end

_G.VX_OrderSettingsCopy = Copy
return Copy
