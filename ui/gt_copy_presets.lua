--[[
GalaxyTrader - presets for Paste GT settings: named copies of a clipboard entry, kept in the save.

A preset is the clipboard entry of ui/gt_copy_to_ship.lua (orderdef, the core capture, the source's parameter list)
plus a name. Pasting a preset uses the same plan and Apply as the clipboard; only the source differs.

Storage (per save): one text, the store encoded as JSON, sent to MD (GT_CopyToShip / Presets) which keeps it in
global.$GT_CopyPresets and mirrors it to player.entity.$GT_CopyPresets for this Lua state to read
(md/gt_context_copy_to_ship.xml). Engine values (stations, sectors) are stored as 64-bit id text,
{ "@id": "<id>" }, and turned back into engine ids (ConvertStringToLuaID) only when a preset is pasted: the
store itself holds plain data only, so it reads the same after any save and load.

Versions: the store has `format` (this file's layout) and every capture has the core's `schema`
(VX_OrderSettingsCopy.SCHEMA). A capture of an older schema is upgraded by MIGRATIONS[schema] step by step; one
that cannot be (a newer GT saved it) is listed but not usable, and kept unchanged. A store of a newer format is
read-only here: nothing is written back, so a newer GT's presets are never lost by an older one.
]]

local Presets = { FORMAT = 1, MAX_NAME = 50 }

-- capture schema n -> function(capture) returning the capture in schema n + 1. None yet: schema 1 is the first.
Presets.MIGRATIONS = {}

local function schemaNow()
    return (_G.VX_OrderSettingsCopy and _G.VX_OrderSettingsCopy.SCHEMA) or 1
end

-- --- JSON ---------------------------------------------------------------------------------------------------------

local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then
            return false
        end
        n = n + 1
    end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true
end

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
                  ["\b"] = "\\b", ["\f"] = "\\f" }

local function encodeString(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        return ESCAPES[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
end

local function encode(value, out)
    local kind = type(value)
    if kind == "string" then
        out[#out + 1] = encodeString(value)
    elseif kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            out[#out + 1] = "null"
        elseif value % 1 == 0 and math.abs(value) < 2 ^ 53 then
            out[#out + 1] = string.format("%d", value)
        else
            out[#out + 1] = string.format("%.17g", value)
        end
    elseif kind == "boolean" then
        out[#out + 1] = value and "true" or "false"
    elseif kind == "table" then
        if isArray(value) then
            out[#out + 1] = "["
            for i, item in ipairs(value) do
                if i > 1 then out[#out + 1] = "," end
                encode(item, out)
            end
            out[#out + 1] = "]"
        else
            local keys = {}
            for k in pairs(value) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            out[#out + 1] = "{"
            for i, k in ipairs(keys) do
                if i > 1 then out[#out + 1] = "," end
                out[#out + 1] = encodeString(k)
                out[#out + 1] = ":"
                encode(value[k], out)
            end
            out[#out + 1] = "}"
        end
    else
        out[#out + 1] = "null"
    end
end

function Presets.encode(value)
    local out = {}
    encode(value, out)
    return table.concat(out)
end

local function utf8char(code)
    if code < 0x80 then return string.char(code) end
    if code < 0x800 then return string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40) end
    return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
end

--- Decodes JSON text; returns the value, or nil and an error text. Never runs code.
function Presets.decode(text)
    if type(text) ~= "string" then
        return nil, "not text"
    end
    local pos = 1
    local function fail(what) error({ decode = what .. " at " .. pos }) end
    local function skip()
        pos = text:find("[^ \t\r\n]", pos) or #text + 1
    end
    local value
    local function str()
        local parts = {}
        pos = pos + 1
        while true do
            local c = text:sub(pos, pos)
            if c == "" then fail("unterminated string") end
            if c == '"' then pos = pos + 1; return table.concat(parts) end
            if c == "\\" then
                local e = text:sub(pos + 1, pos + 1)
                local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", n = "\n", r = "\r", t = "\t", b = "\b", f = "\f" }
                if map[e] then
                    parts[#parts + 1] = map[e]; pos = pos + 2
                elseif e == "u" then
                    local hex = text:sub(pos + 2, pos + 5)
                    if not hex:match("^%x%x%x%x$") then fail("bad escape") end
                    parts[#parts + 1] = utf8char(tonumber(hex, 16)); pos = pos + 6
                else
                    fail("bad escape")
                end
            else
                local stop = text:find('["\\]', pos) or #text + 1
                parts[#parts + 1] = text:sub(pos, stop - 1)
                pos = stop
            end
        end
    end
    function value()
        skip()
        local c = text:sub(pos, pos)
        if c == "{" then
            local t = {}
            pos = pos + 1; skip()
            if text:sub(pos, pos) == "}" then pos = pos + 1; return t end
            while true do
                skip()
                if text:sub(pos, pos) ~= '"' then fail("key expected") end
                local k = str()
                skip()
                if text:sub(pos, pos) ~= ":" then fail("colon expected") end
                pos = pos + 1
                t[k] = value()
                skip()
                local d = text:sub(pos, pos); pos = pos + 1
                if d == "}" then return t end
                if d ~= "," then fail("comma expected") end
            end
        elseif c == "[" then
            local t = {}
            pos = pos + 1; skip()
            if text:sub(pos, pos) == "]" then pos = pos + 1; return t end
            while true do
                t[#t + 1] = value()
                skip()
                local d = text:sub(pos, pos); pos = pos + 1
                if d == "]" then return t end
                if d ~= "," then fail("comma expected") end
            end
        elseif c == '"' then
            return str()
        elseif text:sub(pos, pos + 3) == "true" then
            pos = pos + 4; return true
        elseif text:sub(pos, pos + 4) == "false" then
            pos = pos + 5; return false
        elseif text:sub(pos, pos + 3) == "null" then
            pos = pos + 4; return nil
        else
            local num = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
            if not num or num == "" or not tonumber(num) then fail("value expected") end
            pos = pos + #num
            return tonumber(num)
        end
    end
    local ok, result = pcall(function()
        local v = value()
        skip()
        if pos <= #text then fail("trailing text") end
        return v
    end)
    if not ok then
        return nil, type(result) == "table" and result.decode or tostring(result)
    end
    return result
end

-- --- engine values <-> plain data -----------------------------------------------------------------------------------

local function isEngineValue(v)
    local kind = type(v)
    return kind == "userdata" or kind == "cdata"
end

--- A value as stored: engine ids become { ["@id"] = "<64-bit id>" }, tables are copied.
function Presets.freeze(v)
    if isEngineValue(v) then
        return { ["@id"] = tostring(ConvertIDTo64Bit(v)) }
    end
    if type(v) == "table" then
        local out = {}
        for k, item in pairs(v) do out[k] = Presets.freeze(item) end
        return out
    end
    return v
end

--- A stored value as the engine wants it: { ["@id"] = s } becomes ConvertStringToLuaID(s).
function Presets.revive(v)
    if type(v) == "table" then
        local id = v["@id"]
        if type(id) == "string" and next(v, next(v)) == nil then
            return ConvertStringToLuaID(id)
        end
        local out = {}
        for k, item in pairs(v) do out[k] = Presets.revive(item) end
        return out
    end
    return v
end

-- --- the store ------------------------------------------------------------------------------------------------------

local store          -- { format, presets = { stored preset } }, nil until read
local readOnly = false

local function blank()
    return { format = Presets.FORMAT, presets = {} }
end

-- Upgrades a stored capture to the current schema; returns it, or nil when it cannot be used here.
local function upgraded(capture)
    if type(capture) ~= "table" or type(capture.names) ~= "table" or type(capture.values) ~= "table" then
        return nil
    end
    local now = schemaNow()
    local schema = tonumber(capture.schema) or 0
    while schema < now and Presets.MIGRATIONS[schema] do
        capture = Presets.MIGRATIONS[schema](capture)
        schema = tonumber(capture and capture.schema) or 0
    end
    if schema ~= now then
        return nil
    end
    return capture
end

--- Reads the store from its text (nil or "" = no presets). Returns true when it was read.
function Presets.load(text)
    readOnly = false
    if text == nil or text == "" then
        store = blank()
        return true
    end
    local data, err = Presets.decode(text)
    if type(data) ~= "table" or type(data.presets) ~= "table" then
        DebugError("[GT CopyToShip] presets unreadable, kept as they are: " .. tostring(err))
        store, readOnly = blank(), true
        return false
    end
    if (tonumber(data.format) or 0) > Presets.FORMAT then
        readOnly = true
    end
    store = data
    return true
end

-- The text MD keeps, read once per Lua state.
local function ensure()
    if not store then
        local text
        if _G.GT_PlayerBridge and GT_PlayerBridge.GetPlayerBlackboardId then
            text = GetNPCBlackboard(GT_PlayerBridge.GetPlayerBlackboardId(), "$GT_CopyPresets")
        end
        Presets.load(type(text) == "string" and text or nil)
    end
    return store
end

function Presets.readOnly()
    ensure()
    return readOnly
end

local function persist()
    local text = Presets.encode(store)
    AddUITriggeredEvent("GT_CopyToShip", "Presets", { data = text, count = #store.presets })
end

--- The presets sorted by name: { key, name, orderdef, usable }. key: the index in the store.
function Presets.list()
    local out = {}
    for i, p in ipairs(ensure().presets) do
        out[#out + 1] = { key = i, name = tostring(p.name), orderdef = p.orderdef, usable = upgraded(p.capture) ~= nil }
    end
    table.sort(out, function(a, b)
        local x, y = a.name:lower(), b.name:lower()
        if x ~= y then return x < y end
        return a.key < b.key
    end)
    return out
end

function Presets.count()
    return #ensure().presets
end

--- A preset as a paste source (the same fields as a clipboard entry, engine ids restored), or nil and "unusable".
function Presets.entry(key)
    local p = ensure().presets[key]
    if not p then
        return nil
    end
    local capture = upgraded(p.capture)
    if not capture then
        return nil, "unusable"
    end
    return { kind = "preset", key = key, name = tostring(p.name), idcode = "", orderdef = p.orderdef,
             capture = Presets.revive(capture), list = Presets.revive(p.list or {}) }
end

local function cleanName(name)
    name = tostring(name or ""):gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    -- MAX_NAME counts characters, not bytes: a UTF-8 character starts with a byte outside 0x80-0xBF. Cut before
    -- the first byte of character MAX_NAME + 1, so no multi-byte sequence is split.
    local chars = 0
    for pos = 1, #name do
        local byte = name:byte(pos)
        if byte < 128 or byte > 191 then
            chars = chars + 1
            if chars > Presets.MAX_NAME then
                return (name:sub(1, pos - 1):gsub("%s+$", ""))
            end
        end
    end
    return name
end

local function nameTaken(name, except)
    for i, p in ipairs(ensure().presets) do
        if i ~= except and tostring(p.name):lower() == name:lower() then
            return true
        end
    end
    return false
end

--- Saves a clipboard entry as a preset. Returns the key, or nil and "empty" | "taken" | "readOnly".
function Presets.add(name, entry)
    ensure()
    name = cleanName(name)
    if readOnly then return nil, "readOnly" end
    if name == "" then return nil, "empty" end
    if nameTaken(name) then return nil, "taken" end
    local presets = store.presets
    presets[#presets + 1] = { name = name, orderdef = entry.orderdef, capture = Presets.freeze(entry.capture),
                              list = Presets.freeze(entry.list or {}) }
    store.format = Presets.FORMAT
    persist()
    return #presets
end

function Presets.rename(key, name)
    ensure()
    name = cleanName(name)
    if readOnly then return nil, "readOnly" end
    if not store.presets[key] then return nil, "gone" end
    if name == "" then return nil, "empty" end
    if nameTaken(name, key) then return nil, "taken" end
    store.presets[key].name = name
    persist()
    return true
end

function Presets.remove(key)
    ensure()
    if readOnly then return nil, "readOnly" end
    if not store.presets[key] then return nil, "gone" end
    table.remove(store.presets, key)
    persist()
    return true
end

--- Forgets the read store (a new Lua state after a load starts from MD's copy again).
function Presets.reset()
    store, readOnly = nil, false
end

_G.GT_CopyPresets = Presets
return Presets
