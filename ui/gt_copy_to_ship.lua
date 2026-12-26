--[[
GalaxyTrader - "Copy GT settings" / "Paste GT settings" on player ships (right-click on the map)

A clipboard: Copy on a ship that runs a GT order of its own stores that order and its settings (the Fleet screen's
capture, GT_FleetCopySettings.readSource). Paste on any player ship (or the map selection) opens the preview
(ui/gt_context_copy_to_ship.lua) and Apply. The clipboard is the snapshot taken at Copy: later changes to the
source ship, or its loss, do not change what is pasted. It lives in this Lua state only (a new Copy replaces it;
MD drops its Paste entry on game load, md/gt_context_copy_to_ship.xml).

Apply per target:
  - same order as the clipboard: the Fleet screen's core write (planned default, check, commit, read back);
  - another order or none (a new ship, a vanilla order, another GT order): MD creates the bare GT default order
    with the ship's home fields (md.GT_OrderCreate.CreateBareDefaultOrder, as Promote creates orders, because a Lua
    planned default of a new order type can be refused by the ship's current order); when MD reports it, the
    clipboard's settings are written onto that order with the same core write and read back.

Rules (the Fleet screen's, ui/gt_settings_copy_rules.lua): never the home fields, MK1's ware basket or
debuglevel; ranges lowered to the target pilot's limit (the cap comes from MD, md.GT_OrderCreate.PilotMaxJumps,
the order XMLs' rule); stations and sectors that no longer exist and wares the ship cannot carry are left out.
A new order's home fields: MK1 takes the station the ship is assigned to, otherwise the station the player picks;
MK3/MK4 the ship's current sector; the others the order's defaults.

Target checks (facts from MD): the ship must exist, be the player's, be operational, have a pilot, not be the ship
the player flies, not be in a fleet under another ship, have no unconfirmed change in its order menu, and be
able to run the order (IsOrderSelectableFor).

Sources: the clipboard is one entry { kind = "ship", name, idcode, orderdef, capture, list }. Presets
(ui/gt_copy_presets.lua) are saved copies of it with a name, kind "preset". Two separate ways in: "Paste GT settings"
pastes the clipboard only (open(..., "clip")); "Apply GT preset..." opens the preset list (open(..., "preset")), where
the player picks one (CopyToShip.setSource) and sees a short summary of each (CopyToShip.presetSummary). Planning and
Apply only read the chosen entry, never a ship. A preset a newer GT saved is listed but cannot be applied (status
"rejected", reason TEXT.newerPreset).
]]

local ffi = require("ffi")
local C = ffi.C
for _, declaration in ipairs({
    "typedef uint64_t UniverseID;",
    "uint32_t GetNumAllFactionStations(const char* factionid);",
    "uint32_t GetAllFactionStations(UniverseID* result, uint32_t resultlen, const char* factionid);",
    "bool IsOrderSelectableFor(const char* orderdefid, UniverseID controllableid);",
    "const char* GetObjectIDCode(UniverseID objectid);",
    "bool IsComponentClass(UniverseID componentid, const char* classname);",
}) do pcall(ffi.cdef, declaration) end

local CopyToShip = {}

local function Fleet() return GT_FleetCopySettings end
local function Bulk() return GT_FleetBulkEdit end
local function Rules() return GT_SettingsCopyRules end
local function Presets() return GT_CopyPresets end

-- Page 77000. Statuses and most reasons are the Fleet screen's (GT_FleetBulkEdit.EDIT_TEXT, GT_FleetCopySettings.TEXT).
local TEXT = {
    copy = 8863, orderChange = 8864, homeSector = 8865, homeStation = 8866, copied = 8867, wares = 8868,
    noPilot = 8869, inFleet = 8870, playerShip = 8871, notReady = 8872, cannotRun = 8873, pending = 8874,
    paste = 8875, needsHome = 8876, ownBasket = 8877, pickStation = 8878, noStation = 8879,
    copiedFrom = 8881, levelOne = 8882, levelMany = 8883, hasAlready = 8884, hadAlready = 8885, alreadySummary = 8886,
    savePreset = 8888, presetName = 8889, preset = 8892,
    rename = 8893, delete = 8894, deleteAsk = 8895, nameTaken = 8896, newerPreset = 8897, presetSaved = 8898,
    applyPreset = 8907, applyPresetTitle = 8908, settingsCount = 8909,
}
CopyToShip.TEXT = TEXT
CopyToShip.PAGE_SIZE = 10
CopyToShip.NAMES_SHOWN = 4

local function id64(id) return ConvertStringTo64Bit(tostring(id)) end

local function defaultOrderdef(id)
    local buf = ffi.new("Order")
    if C.GetDefaultOrder(buf, id64(id)) then
        return ffi.string(buf.orderdef)
    end
end

local function hasDraft(id)
    return C.GetPlannedDefaultOrder(ffi.new("Order"), id64(id)) == true
end

local function nameOf(id)
    return GetComponentData(id64(id), "name") or "?"
end

local function idcodeOf(id)
    local ok, code = pcall(function() return ffi.string(C.GetObjectIDCode(id64(id))) end)
    return ok and code or ""
end

local function sectorOf(id)
    return GetComponentData(id64(id), "sector") or ""
end

--- The game's display name of an order (vanilla or GT), else its id; "" for none.
function CopyToShip.orderName(orderdef)
    if not orderdef or orderdef == "" then
        return ""
    end
    local ok, name = pcall(function()
        local def = ffi.new("OrderDefinition")
        return C.GetOrderDefinition(def, orderdef) and ffi.string(def.name) or nil
    end)
    if ok and name and name ~= "" then
        return name
    end
    return orderdef
end

-- --- clipboard --------------------------------------------------------------------------------------------------

local clipboard

--- Copies a ship's GT order and settings to the clipboard. Returns the entry, or nil and a reason text id.
function CopyToShip.copy(shipId)
    local id = tostring(shipId)
    local read = Fleet().readSource({ id = id })
    if not read.capture then
        return nil, read.reason
    end
    local facts = Bulk().readTarget({ id = id }, { allowDraft = true })
    clipboard = { kind = "ship", id = id, name = nameOf(id), idcode = idcodeOf(id), orderdef = read.orderdef,
                  capture = read.capture, list = facts.list }
    return clipboard
end

function CopyToShip.clipboard()
    return clipboard
end

function CopyToShip.clearClipboard()
    clipboard = nil
end

--- What can be pasted: the presets (sorted by name), then the clipboard. { key, kind, name, idcode, orderdef,
--- usable }; key "clip" for the clipboard, the store index for a preset.
function CopyToShip.sources()
    local list = {}
    for _, p in ipairs(Presets().list()) do
        list[#list + 1] = { key = p.key, kind = "preset", name = p.name, idcode = "", orderdef = p.orderdef,
                            usable = p.usable }
    end
    if clipboard then
        list[#list + 1] = { key = "clip", kind = "ship", name = clipboard.name, idcode = clipboard.idcode,
                            orderdef = clipboard.orderdef, usable = true }
    end
    return list
end

-- The source entry for a key: the clipboard, a preset, or a preset that cannot be used here (unusable = true).
local function sourceEntry(key)
    if key == "clip" then
        return clipboard
    end
    local entry, reason = Presets().entry(key)
    if entry then
        return entry
    end
    if reason == "unusable" then
        for _, p in ipairs(Presets().list()) do
            if p.key == key then
                return { kind = "preset", key = key, name = p.name, idcode = "", orderdef = p.orderdef, unusable = true }
            end
        end
    end
end

-- The source a new paste starts with: "clip" pastes the clipboard, "preset" starts with the first preset.
local function defaultSourceKey(kind)
    if kind == "clip" then
        return clipboard and "clip" or nil
    end
    local first = Presets().list()[1]
    return first and first.key or nil
end

--- A short summary of a preset for the list: the order, its ranges (the capped settings, as "label value"), the lists
--- that have entries ("label: n") and how many settings it holds. Labels are the ones stored with the preset.
--- Returns a list of strings (empty for an unknown key).
function CopyToShip.presetSummary(key)
    local entry, reason = Presets().entry(key)
    local item
    for _, p in ipairs(Presets().list()) do
        if p.key == key then item = p end
    end
    if not item then
        return {}
    end
    local parts = { CopyToShip.orderName(item.orderdef) }
    if not entry then
        if reason == "unusable" then parts[#parts + 1] = ReadText(77000, TEXT.newerPreset) end
        return parts
    end
    local capture = entry.capture
    local capped = (Rules().orders[capture.orderdef] or {}).capped or {}
    local function label(name, source)
        return (type(source.text) == "string" and source.text ~= "") and source.text or name
    end
    for _, name in ipairs(capture.names) do
        local source = capture.values[name]
        if capped[name] and type(source.value) == "number" then
            parts[#parts + 1] = label(name, source) .. " " .. tostring(source.value)
        end
    end
    for _, name in ipairs(capture.names) do
        local source = capture.values[name]
        if source.type == "list" and type(source.value) == "table" and #source.value > 0 then
            parts[#parts + 1] = label(name, source) .. ": " .. #source.value
        end
    end
    parts[#parts + 1] = (tostring(ReadText(77000, TEXT.settingsCount)):gsub("%%1", tostring(#capture.names)))
    return parts
end

-- --- targets --------------------------------------------------------------------------------------------------

--- The ships the paste covers: the whole map selection when the clicked ship is part of it, else only the
--- clicked ship. Ids as strings, the clicked ship first.
function CopyToShip.targets(clicked, selected)
    clicked = tostring(clicked)
    local inSelection = false
    for _, id in ipairs(selected or {}) do
        if tostring(id) == clicked then inSelection = true end
    end
    local list, seen = { clicked }, { [clicked] = true }
    if inSelection then
        for _, id in ipairs(selected) do
            local key = tostring(id)
            if not seen[key] then
                seen[key] = true
                list[#list + 1] = key
            end
        end
    end
    return list
end

local function flag(value)
    return value == true or value == 1
end

--- One target's facts as MD reports them (md.GT_Context_CopyToShip, a blackboard table with $-keys or plain keys).
function CopyToShip.normalFacts(raw)
    raw = type(raw) == "table" and raw or {}
    local function get(key) local v = raw[key]; if v == nil then v = raw["$" .. key] end; return v end
    local commander = get("Commander")
    return {
        pilot = flag(get("Pilot")), occupied = flag(get("Occupied")), operational = flag(get("Operational")),
        commander = get("CommanderKind") or "none",
        commanderId = commander ~= nil and commander ~= 0 and tostring(ConvertIDTo64Bit(commander)) or nil,
        cap = tonumber(get("Cap")) or 1, level = tonumber(get("Level")), unitsMax = tonumber(get("UnitsMax")) or 0,
    }
end

--- Can this ship take a GT order at all? nil or { status, reason }.
local function blockedShip(target)
    local id, facts, E = target.id, target.facts, Bulk().EDIT_TEXT
    if not IsValidComponent(id64(id)) then
        return { status = "skipped", reason = E.gone }
    end
    if not GetComponentData(id64(id), "isplayerowned") then
        return { status = "skipped" }
    end
    if facts.occupied then
        return { status = "skipped", reason = TEXT.playerShip }
    end
    if not facts.operational then
        return { status = "skipped", reason = TEXT.notReady }
    end
    if not facts.pilot then
        return { status = "incompatible", reason = TEXT.noPilot }
    end
    if facts.commander == "ship" then
        return { status = "incompatible", reason = TEXT.inFleet }
    end
    if defaultOrderdef(id) == "Assist" then
        return { status = "incompatible", reason = E.assist }
    end
    if hasDraft(id) then
        return { status = "skipped", reason = E.draft }
    end
end

local function selectable(orderdef, id)
    return C.IsOrderSelectableFor(orderdef, id64(id)) == true
end

--- The player's stations for MK1's home station, sorted by name: { id, name, idcode, sector }.
function CopyToShip.stations()
    local n = tonumber(C.GetNumAllFactionStations("player")) or 0
    local list = {}
    if n > 0 then
        local buf = ffi.new("UniverseID[?]", n)
        n = tonumber(C.GetAllFactionStations(buf, n, "player")) or 0
        for i = 0, n - 1 do
            local id = tostring(buf[i])
            list[#list + 1] = { id = id, name = nameOf(id), idcode = idcodeOf(id), sector = sectorOf(id) }
        end
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return list
end

local session
local lastPlan = 0
local function nextPlanId()
    lastPlan = lastPlan + 1
    return lastPlan
end

-- A new order's values: the clipboard capped and filtered for this ship. Returns values, notes, ownBasket.
local function newOrderValues(capture, target)
    local Rule = Rules().orders[capture.orderdef] or {}
    local capped = Rule.capped or {}
    local values, notes, ownBasket = {}, { capped = {}, dropped = 0, wares = 0 }, false
    for _, name in ipairs(capture.names) do
        local source = capture.values[name]
        local want = source.value
        if source.type == "list" then
            local kept = {}
            for _, item in ipairs(want) do
                if source.itemType == "object" then
                    if IsValidComponent(id64(item)) then kept[#kept + 1] = item else notes.dropped = notes.dropped + 1 end
                elseif source.itemType == "ware" then
                    if (tonumber(GetWareCapacity(id64(target.id), item, true)) or 0) > 0 then
                        kept[#kept + 1] = item
                    else
                        notes.wares = notes.wares + 1
                    end
                else
                    kept[#kept + 1] = item
                end
            end
            want = kept
            if name == "resourceBasket" and #kept == 0 then
                ownBasket, want = true, nil
            end
        elseif type(want) == "number" then
            local limit = capped[name] and target.facts.cap
                or (name == "maxCollectorDronesToBuy" and math.max(target.facts.unitsMax, 0)) or nil
            if limit and want > limit then
                want = limit
                notes.capped[#notes.capped + 1] = { name = name, text = source.text, to = limit }
            end
        end
        if want ~= nil then
            values[#values + 1] = { name = name, type = source.type, to = want, text = source.text }
        end
    end
    return values, notes, ownBasket
end

-- The clipboard as this ship gets it (capped and filtered): a capture for the core write.
local function captureFor(capture, values)
    local out = { schema = capture.schema, orderdef = capture.orderdef, names = {}, values = {} }
    for _, v in ipairs(values) do
        local source = capture.values[v.name]
        out.names[#out.names + 1] = v.name
        out.values[v.name] = { type = source.type, itemType = source.itemType, value = v.to, text = source.text,
                               min = source.min, step = source.step }
    end
    return out
end

-- What Apply would do to one target.
local function planTarget(target)
    local s = session
    if s.source.unusable then
        return { status = "rejected", reason = TEXT.newerPreset }
    end
    local blocked = blockedShip(target)
    if blocked then
        return blocked
    end
    local orderdef = s.source.orderdef
    if not selectable(orderdef, target.id) then
        return { status = "incompatible", reason = TEXT.cannotRun }
    end
    local current = defaultOrderdef(target.id)
    if current == orderdef then
        local planned = Fleet().planTarget(s.source.capture, nil, { id = target.id }, Bulk().readTarget({ id = target.id }))
        planned.current = current
        return planned
    end
    local values, notes, ownBasket = newOrderValues(s.source.capture, target)
    local home
    if orderdef == "GalaxyTraderMK1" then
        local station = target.facts.commander == "station" and target.facts.commanderId or s.homeStation
        if not station then
            return { status = "rejected", reason = TEXT.needsHome, needsHome = true }
        end
        home = { kind = "station", id = station }
    elseif orderdef == "GalaxyTraderMK3" or orderdef == "GalaxyTraderMK4Supply" then
        home = { kind = "sector", text = sectorOf(target.id) }
    end
    if s.source.list then
        local after, byValue = {}, {}
        for _, v in ipairs(values) do byValue[v.name] = v.to end
        for _, entry in ipairs(s.source.list) do
            local value = byValue[entry.name]
            if value == nil then value = entry.value end
            after[#after + 1] = { name = entry.name, value = value }
        end
        local message = Fleet().newError(orderdef, {}, after)
        if message then
            return { status = "rejected", reason = Bulk().EDIT_TEXT.check, arg = message }
        end
    end
    return { status = "change", newOrder = true, current = current, orderdef = orderdef, values = values, notes = notes,
             ownBasket = ownBasket, home = home, count = #values, queued = 0 }
end

--- Opens the paste onto the target ships. kind "clip" (default): the clipboard; "preset": the preset list, starting
--- with the first preset. factsList: MD's list in the order of `ids`. Returns false with nothing to paste. Replaces
--- an open paste.
function CopyToShip.open(ids, factsList, kind)
    kind = kind == "preset" and "preset" or "clip"
    local key = defaultSourceKey(kind)
    local source = key ~= nil and sourceEntry(key)
    if not source then
        return false
    end
    local targets = {}
    for i, id in ipairs(ids) do
        targets[i] = { id = tostring(id), name = nameOf(id), idcode = idcodeOf(id),
                       facts = CopyToShip.normalFacts(factsList and factsList[i]) }
    end
    session = { id = nextPlanId(), state = "preview", kind = kind, targets = targets, source = source, sourceKey = key,
                page = 1, pending = {} }
    return true
end

--- Pastes from another source (a key of CopyToShip.sources()) in the open preview. Returns true when it changed.
function CopyToShip.setSource(key)
    local s = session
    if not s or s.state ~= "preview" or s.sourceKey == key or (key == "clip") ~= (s.kind == "clip") then
        return false
    end
    local source = sourceEntry(key)
    if not source then
        return false
    end
    s.source, s.sourceKey, s.id = source, key, nextPlanId()
    return true
end

--- After the open preview's preset was renamed (keepKey = its key) or deleted (keepKey = nil): re-read the source;
--- a deleted one falls back to the first preset left. Returns false when none is left (the caller closes the window).
function CopyToShip.sourcesChanged(keepKey)
    local s = session
    if not s then
        return false
    end
    local key = keepKey
    if key == nil then
        key = defaultSourceKey(s.kind)
    end
    local source = key ~= nil and sourceEntry(key) or nil
    if not source then
        return false
    end
    s.source, s.sourceKey, s.id = source, key, nextPlanId()
    return true
end

function CopyToShip.close()
    session = nil
end

--- MK1's home station for targets that are not assigned to a station (a station id or nil).
function CopyToShip.setHomeStation(id)
    local s = session
    if not s or s.state == "applied" then
        return false
    end
    s.homeStation, s.id = id and tostring(id) or nil, nextPlanId()
    return true
end

function CopyToShip.setPage(page)
    if not session or session.page == page then
        return false
    end
    session.page = page
    return true
end

-- One debug line per pasted ship and its result (pending ships log again when MD reports back).
local function logPaste(s, target)
    local outcome = target.outcome or {}
    DebugError(string.format("[GT CopyToShip] paste %s (%s) -> %s (%s): %s%s", tostring(s.source.name),
        tostring(s.source.idcode), tostring(target.name), tostring(target.idcode), tostring(outcome.status),
        outcome.reason and (" (text " .. tostring(outcome.reason) .. ")") or ""))
end

local function requestCreate(target, planned)
    local params = { ship = ConvertStringToLuaID(target.id), orderId = planned.orderdef }
    if planned.home and planned.home.kind == "station" then
        params.homeStation = ConvertStringToLuaID(planned.home.id)
    end
    AddUITriggeredEvent("GT_CopyToShip", "Create", params)
end

--- Applies plan `planId` once. Same-order targets are written now; new-order targets are sent to MD and wait
--- (status "pending") until CopyToShip.created reports them. A target that already has the settings is
--- confirmed as "already".
function CopyToShip.apply(planId)
    local s = session
    if not s or s.id ~= planId or s.state ~= "preview" or not CopyToShip.view().canApply then
        return false
    end
    s.state = "applied"
    local E = Bulk().EDIT_TEXT
    for _, target in ipairs(s.targets) do
        local planned = planTarget(target)
        if planned.status == "same" then
            target.outcome = { status = "already" }
        elseif planned.status ~= "change" then
            target.outcome = Fleet().outcomeOf(planned)
        elseif planned.newOrder then
            target.outcome = { status = "pending", planned = planned }
            s.pending[target.id] = target
            requestCreate(target, planned)
        else
            local fresh = Bulk().readTarget({ id = target.id })
            if fresh.blocked or fresh.orderdef ~= planned.current then
                target.outcome = { status = "skipped", reason = E.orderChanged }
            else
                local again = Fleet().planTarget(s.source.capture, nil, { id = target.id }, fresh)
                if again.status == "same" then
                    target.outcome = { status = "already" }
                else
                    target.outcome = again.status == "change" and Fleet().write({ id = target.id }, fresh.orderdef, again.changes)
                        or Fleet().outcomeOf(again)
                end
                if target.outcome.status == "applied" then
                    target.outcome.changes, target.outcome.notes = again.changes, again.notes
                end
            end
        end
        logPaste(s, target)
    end
    return true
end

--- MD created (or refused) the bare order of a pending target: write the clipboard's settings onto it with the
--- core write (which reads them back). Returns true when the ship was pending.
function CopyToShip.created(shipId)
    local s = session
    local key = tostring(ConvertIDTo64Bit(shipId))
    local target = s and s.pending[key]
    if not target then
        return false
    end
    s.pending[key] = nil
    local planned, E = target.outcome.planned, Bulk().EDIT_TEXT
    local fresh = Bulk().readTarget({ id = key })
    if fresh.blocked or fresh.orderdef ~= planned.orderdef then
        target.outcome = { status = "rejected", reason = E.refused, planned = planned }
        logPaste(s, target)
        return true
    end
    local wanted = captureFor(s.source.capture, planned.values)
    local again = Fleet().planTarget(wanted, nil, { id = key }, fresh)
    local outcome
    if again.status == "change" then
        outcome = Fleet().write({ id = key }, fresh.orderdef, again.changes)
    elseif again.status == "same" then
        outcome = { status = "applied" }
    else
        outcome = Fleet().outcomeOf(again)
    end
    outcome.planned = planned
    target.outcome = outcome
    logPaste(s, target)
    return true
end

--[[
The open paste, or nil:
  id (plan id for apply), state "preview" | "applied", total
  source        the clipboard entry { kind, id, name, idcode, orderdef, capture, list }
  needsHome     a target needs MK1's home station picked (homeStation: the picked station id or nil)
  counts        by status; ships: this page { target, status, reason, arg, changes, notes, queued, autoRange,
                newOrder, current, orderdef, count, home, ownBasket, capped (a range was lowered) }
  page, pageCount, canApply, pending (targets still waiting for MD)
  Apply is on while a ship would change or already has the settings (it then confirms "already").
]]
function CopyToShip.view()
    local s = session
    if not s then
        return nil
    end
    local view = { id = s.id, state = s.state, kind = s.kind, total = #s.targets, source = s.source, sourceKey = s.sourceKey,
                   homeStation = s.homeStation,
                   counts = {}, ships = {}, page = 1, pageCount = 1, needsHome = false, pending = 0 }
    for _ in pairs(s.pending) do view.pending = view.pending + 1 end
    local all = {}
    for i, target in ipairs(s.targets) do
        local item = target.outcome or planTarget(target)
        local planned = item.planned or item
        local notes = item.notes or planned.notes
        view.needsHome = view.needsHome or item.needsHome == true
        all[i] = { target = target, status = item.status, reason = item.reason, arg = item.arg,
                   changes = item.changes, notes = notes, queued = item.queued,
                   autoRange = item.autoRange, newOrder = planned.newOrder, current = planned.current,
                   orderdef = planned.orderdef, count = planned.count, home = planned.home, ownBasket = planned.ownBasket,
                   capped = notes ~= nil and notes.capped ~= nil and #notes.capped > 0 }
        view.counts[item.status] = (view.counts[item.status] or 0) + 1
    end
    local size = CopyToShip.PAGE_SIZE
    view.pageCount = math.max(1, math.ceil(#all / size))
    view.page = math.max(1, math.min(s.page, view.pageCount))
    for i = (view.page - 1) * size + 1, math.min(#all, view.page * size) do
        view.ships[#view.ships + 1] = all[i]
    end
    view.canApply = s.state == "preview" and ((view.counts.change or 0) + (view.counts.same or 0)) > 0
        and not view.needsHome
    return view
end

_G.GT_CopyToShip = CopyToShip
return CopyToShip
