--[[
GalaxyTrader - "Copy GT settings from..." on any player ship (right-click on the map)

The model behind the context window (ui/gt_context_copy_to_ship.lua): pick a source, preview what each target
ship would get, apply. A target that already runs the source's order gets the Fleet screen's copy (the shared
core through GT_FleetCopySettings: planned default, check, commit, read back). A target without it (a new
ship, a vanilla order, another GT order) gets the order AND its settings in one step from the MD library
md.GT_OrderCreate.CreateDefaultOrder (copy mode), which creates the default order directly, as Promote does;
Lua then reads the default order back and confirms every planned value.

Rules (the Fleet screen's, ui/gt_settings_copy_rules.lua): never the home fields, MK1's ware basket or
debuglevel; ranges lowered to the target pilot's limit (the cap comes from MD, md.GT_OrderCreate.PilotMaxJumps,
the same library that creates the order); stations and sectors that no longer exist and wares the ship cannot
carry are left out. A new order's home fields: MK1 takes the station the ship is assigned to, otherwise the
station the player picks; MK3/MK4 take the ship's current sector; the others the order's defaults.

Target checks (facts from MD, md.GT_Context_CopyToShip): the ship must exist, be the player's, be operational,
have a pilot, not be the ship the player flies, not be in a fleet under another ship, have no unconfirmed
change in its order menu, and be able to run the order (IsOrderSelectableFor).

Sources: entries of a kind, shown in groups. SOURCE_KINDS sets the group order: saved presets will be a second
kind above the ships (reader not built yet; a preset gives a capture like a ship does, and its new-order path
creates the order with the ship's home fields and then writes the capture with the core, see NOTES). Today
every entry is a GT ship with its own settings, grouped by order type, sorted by name, with its sector.
]]

local ffi = require("ffi")
local C = ffi.C
for _, declaration in ipairs({
    "typedef uint64_t UniverseID;",
    "uint32_t GetNumAllFactionShips(const char* factionid);",
    "uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid);",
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
local function Core() return VX_OrderSettingsCopy end

-- Page 77000. Statuses and most reasons are the Fleet screen's (GT_FleetBulkEdit.EDIT_TEXT, GT_FleetCopySettings.TEXT).
local TEXT = {
    action = 8863, orderChange = 8864, homeSector = 8865, homeStation = 8866, copied = 8867, wares = 8868,
    noPilot = 8869, inFleet = 8870, playerShip = 8871, notReady = 8872, cannotRun = 8873, pending = 8874,
    noSource = 8875, needsHome = 8876, ownBasket = 8877, pickStation = 8878, noStation = 8879,
}
CopyToShip.TEXT = TEXT

--- Source kinds in picker order (presets above ships). Only "ship" has a reader today.
CopyToShip.SOURCE_KINDS = { "preset", "ship" }
--- Order types in group order, with their name text (page 77000, the order XMLs' names).
CopyToShip.ORDERS = { "GalaxyTraderMK1", "GalaxyTraderMK2", "GalaxyTraderMK3", "GalaxyTraderMK4Supply", "GalaxyMiner" }
CopyToShip.ORDER_NAME = { GalaxyTraderMK1 = 30002, GalaxyTraderMK2 = 20002, GalaxyTraderMK3 = 10002,
                          GalaxyTraderMK4Supply = 10007, GalaxyMiner = 31002 }
CopyToShip.PAGE_SIZE = 10
CopyToShip.NAMES_SHOWN = 4

local ORDER_INDEX = {}
for i, orderdef in ipairs(CopyToShip.ORDERS) do ORDER_INDEX[orderdef] = i end
local KIND_INDEX = {}
for i, kind in ipairs(CopyToShip.SOURCE_KINDS) do KIND_INDEX[kind] = i end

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

local function factionObjects(countFn, listFn)
    local n = tonumber(countFn("player")) or 0
    local ids = {}
    if n > 0 then
        local buf = ffi.new("UniverseID[?]", n)
        n = tonumber(listFn(buf, n, "player")) or 0
        for i = 0, n - 1 do
            ids[#ids + 1] = tostring(buf[i])
        end
    end
    return ids
end

local function byName(a, b)
    if a.name ~= b.name then return a.name < b.name end
    return a.id < b.id
end

--- The ships the copy covers: the whole map selection when the clicked ship is part of it, else only the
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
        cap = tonumber(get("Cap")) or 1, unitsMax = tonumber(get("UnitsMax")) or 0,
    }
end

--- Can this ship take a GT order at all? nil or { status, reason } (the same for every source).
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

-- A ship that runs its commander's order with its commander's settings (MK3/MK4 under a ship with the same
-- order): not a source of its own (the Fleet screen's rule, GT_FleetBulkEdit.readTarget).
local function followsCommander(id, orderdef)
    local P = Mods.GalaxyTrader.OrderSettingsPolicy
    if not P.inheritsFromCommander[orderdef] then
        return false
    end
    local commander = GetCommander(ConvertStringToLuaID(id))
    if not commander then
        return false
    end
    local cid = ConvertIDTo64Bit(commander)
    return C.IsComponentClass(cid, "ship") and defaultOrderdef(cid) == orderdef
end

--- Source entries for the targets: every GT ship with its own settings (not following a commander) whose
--- order at least one target can run, grouped (SOURCE_KINDS, then ORDERS) and sorted by name. A single
--- target is never its own source.
function CopyToShip.sources(targets)
    local only = #targets == 1 and targets[1].id or nil
    local groups, byKey = {}, {}
    for _, id in ipairs(factionObjects(C.GetNumAllFactionShips, C.GetAllFactionShips)) do
        if id ~= only then
            local orderdef = defaultOrderdef(id)
            local usable = false
            if ORDER_INDEX[orderdef] and not followsCommander(id, orderdef) then
                for _, target in ipairs(targets) do
                    usable = usable or selectable(orderdef, target.id)
                end
            end
            if usable then
                local key = "ship:" .. orderdef
                local group = byKey[key]
                if not group then
                    group = { kind = "ship", orderdef = orderdef, entries = {} }
                    byKey[key] = group
                    groups[#groups + 1] = group
                end
                group.entries[#group.entries + 1] = { kind = "ship", key = "ship:" .. id, id = id, orderdef = orderdef,
                                                      name = nameOf(id), idcode = idcodeOf(id), sector = sectorOf(id) }
            end
        end
    end
    table.sort(groups, function(a, b)
        if a.kind ~= b.kind then return KIND_INDEX[a.kind] < KIND_INDEX[b.kind] end
        return ORDER_INDEX[a.orderdef] < ORDER_INDEX[b.orderdef]
    end)
    for _, group in ipairs(groups) do
        table.sort(group.entries, byName)
    end
    return groups
end

--- The player's stations for MK1's home station, sorted by name: { id, name, idcode, sector }.
function CopyToShip.stations()
    local list = {}
    for _, id in ipairs(factionObjects(C.GetNumAllFactionStations, C.GetAllFactionStations)) do
        list[#list + 1] = { id = id, name = nameOf(id), idcode = idcodeOf(id), sector = sectorOf(id) }
    end
    table.sort(list, byName)
    return list
end

-- Source readers by kind: { capture, orderdef, list (the source's parameter list) } or { reason }.
local READERS = {
    ship = function(entry)
        local read = Fleet().readSource({ id = entry.id })
        if not read.capture then
            return { reason = read.reason }
        end
        local facts = Bulk().readTarget({ id = entry.id }, { allowDraft = true })
        return { capture = read.capture, orderdef = read.orderdef, list = facts.list }
    end,
}

local function readEntry(entry)
    local reader = READERS[entry.kind]
    if not reader then
        return { reason = Fleet().TEXT.sourceGone }
    end
    return reader(entry)
end

local session
local lastPlan = 0
local function nextPlanId()
    lastPlan = lastPlan + 1
    return lastPlan
end

-- A new order's values: the capture capped and filtered for this ship. Returns values, notes, ownBasket.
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

-- What Apply would do to one target.
local function planTarget(target)
    local s = session
    local blocked = blockedShip(target)
    if blocked then
        return blocked
    end
    local orderdef = s.capture.orderdef
    if target.id == s.source.id then
        return { status = "skipped", reason = Fleet().TEXT.source }
    end
    if not selectable(orderdef, target.id) then
        return { status = "incompatible", reason = TEXT.cannotRun }
    end
    local current = defaultOrderdef(target.id)
    if current == orderdef then
        local planned = Fleet().planTarget(s.capture, s.source.id, { id = target.id }, Bulk().readTarget({ id = target.id }))
        planned.current = current
        return planned
    end
    local values, notes, ownBasket = newOrderValues(s.capture, target)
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
    if s.list then
        local after, byValue = {}, {}
        for _, v in ipairs(values) do byValue[v.name] = v.to end
        for _, entry in ipairs(s.list) do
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

local function planAll()
    for _, target in ipairs(session.targets) do
        target.outcome = nil
    end
end

--- Opens the copy for the target ships. facts: MD's list in the order of `ids`. Replaces an open copy.
function CopyToShip.open(ids, factsList)
    local targets = {}
    for i, id in ipairs(ids) do
        targets[i] = { id = tostring(id), name = nameOf(id), idcode = idcodeOf(id),
                       facts = CopyToShip.normalFacts(factsList and factsList[i]) }
    end
    session = { id = nextPlanId(), state = "pick", targets = targets, groups = CopyToShip.sources(targets), page = 1,
                pending = {} }
    return session.id
end

function CopyToShip.close()
    session = nil
end

local function findEntry(key)
    for _, group in ipairs(session.groups) do
        for _, entry in ipairs(group.entries) do
            if entry.key == key then return entry end
        end
    end
end

--- Chooses the source (an entry key) and builds the preview. A new source makes a new plan id.
function CopyToShip.chooseSource(key)
    local s = session
    if not s or s.state == "applied" or (s.source and s.source.key == key) then
        return false
    end
    local entry = findEntry(key)
    if not entry then
        return false
    end
    s.source, s.sourceChanged, s.page, s.id = entry, false, 1, nextPlanId()
    local read = readEntry(entry)
    if not read.capture then
        s.state, s.capture, s.list, s.sourceError = "pick", nil, nil, read.reason
        return true
    end
    s.state, s.capture, s.list, s.sourceError = "preview", read.capture, read.list, nil
    planAll()
    return true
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

local function requestCreate(target, planned)
    local params = { ship = ConvertStringToLuaID(target.id), source = ConvertStringToLuaID(session.source.id),
                     orderId = planned.orderdef }
    if planned.home and planned.home.kind == "station" then
        params.homeStation = ConvertStringToLuaID(planned.home.id)
    end
    AddUITriggeredEvent("GT_CopyToShip", "Create", params)
end

--- Applies plan `planId` once (see GT_FleetCopySettings.apply: a changed source rebuilds the preview instead).
--- Same-order targets are written now; new-order targets are sent to MD and wait (status "pending") until
--- CopyToShip.created reports them.
function CopyToShip.apply(planId)
    local s = session
    if not s or s.id ~= planId or s.state ~= "preview" or not CopyToShip.view().canApply then
        return false
    end
    local read = readEntry(s.source)
    if not read.capture then
        s.state, s.capture, s.list, s.sourceError, s.id = "pick", nil, nil, read.reason, nextPlanId()
        return true
    end
    if not Fleet().sameCapture(s.capture, read.capture) then
        s.capture, s.list, s.sourceChanged, s.id = read.capture, read.list, true, nextPlanId()
        planAll()
        return true
    end
    s.state, s.sourceChanged = "applied", false
    local E = Bulk().EDIT_TEXT
    for _, target in ipairs(s.targets) do
        local planned = planTarget(target)
        if planned.status ~= "change" then
            target.outcome = Fleet().outcomeOf(planned)
        elseif planned.newOrder then
            if defaultOrderdef(target.id) ~= planned.current or hasDraft(target.id) then
                target.outcome = { status = "skipped", reason = E.orderChanged }
            else
                target.outcome = { status = "pending", planned = planned }
                s.pending[target.id] = target
                requestCreate(target, planned)
            end
        else
            local fresh = Bulk().readTarget({ id = target.id })
            if fresh.blocked or fresh.orderdef ~= planned.current then
                target.outcome = { status = "skipped", reason = E.orderChanged }
            else
                local again = Fleet().planTarget(s.capture, s.source.id, { id = target.id }, fresh)
                target.outcome = again.status == "change" and Fleet().write({ id = target.id }, fresh.orderdef, again.changes)
                    or Fleet().outcomeOf(again)
                if target.outcome.status == "applied" then
                    target.outcome.changes, target.outcome.notes = again.changes, again.notes
                end
            end
        end
    end
    return true
end

--- MD created (or refused) the order of a pending target: read the default order back and confirm.
--- Returns true when the ship was pending.
function CopyToShip.created(shipId)
    local s = session
    local key = tostring(ConvertIDTo64Bit(shipId))
    local target = s and s.pending[key]
    if not target then
        return false
    end
    s.pending[key] = nil
    local planned, E = target.outcome.planned, Bulk().EDIT_TEXT
    if defaultOrderdef(key) ~= planned.orderdef then
        target.outcome = { status = "rejected", reason = E.refused }
        return true
    end
    local params = GetOrderParams(ConvertStringToLuaID(key), "default")
    if type(params) ~= "table" then
        DebugError(string.format("[GT CopyToShip] %s: the engine did not report the new default order", key))
        target.outcome = { status = "unknown", reason = E.unconfirmed }
        return true
    end
    local found = {}
    for _, entry in ipairs(params) do
        if type(entry.name) == "string" then found[entry.name] = entry end
    end
    local confirmed = true
    for _, value in ipairs(planned.values) do
        confirmed = confirmed and Core().confirms(value, found[value.name])
    end
    if planned.home and planned.home.kind == "station" then
        local entry = found.homeStation
        confirmed = confirmed and entry ~= nil and tostring(ConvertIDTo64Bit(entry.value)) == planned.home.id
    end
    if confirmed then
        target.outcome = { status = "applied", planned = planned }
    else
        target.outcome = { status = "unknown", reason = E.unconfirmed, planned = planned }
    end
    return true
end

--[[
The open copy, or nil:
  id (plan id for apply), state "pick" | "preview" | "applied", total
  groups        source picker: { kind, orderdef, entries = { kind, key, id, orderdef, name, idcode, sector } }
  source        the chosen entry or nil; sourceError (text id) when it cannot be copied from
  sourceChanged true when Apply found the source changed and rebuilt the preview instead of writing
  needsHome     a target needs MK1's home station picked (homeStation: the picked station id or nil)
  counts        by status; ships: this page { target, status, reason, arg, changes, notes, queued, autoRange,
                newOrder, current, orderdef, count, home, ownBasket }
  page, pageCount, canApply, pending (targets still waiting for MD)
]]
function CopyToShip.view()
    local s = session
    if not s then
        return nil
    end
    local view = { id = s.id, state = s.state, total = #s.targets, groups = s.groups, source = s.source,
                   sourceError = s.sourceError, sourceChanged = s.sourceChanged, homeStation = s.homeStation,
                   counts = {}, ships = {}, page = 1, pageCount = 1, needsHome = false, pending = 0 }
    for _ in pairs(s.pending) do view.pending = view.pending + 1 end
    if s.state == "pick" then
        view.canApply = false
        return view
    end
    local all = {}
    for i, target in ipairs(s.targets) do
        local item = target.outcome or planTarget(target)
        local planned = item.planned or item
        view.needsHome = view.needsHome or item.needsHome == true
        all[i] = { target = target, status = item.status, reason = item.reason, arg = item.arg,
                   changes = item.changes, notes = item.notes or planned.notes, queued = item.queued,
                   autoRange = item.autoRange, newOrder = planned.newOrder, current = planned.current,
                   orderdef = planned.orderdef, count = planned.count, home = planned.home, ownBasket = planned.ownBasket }
        view.counts[item.status] = (view.counts[item.status] or 0) + 1
    end
    local size = CopyToShip.PAGE_SIZE
    view.pageCount = math.max(1, math.ceil(#all / size))
    view.page = math.max(1, math.min(s.page, view.pageCount))
    for i = (view.page - 1) * size + 1, math.min(#all, view.page * size) do
        view.ships[#view.ships + 1] = all[i]
    end
    view.canApply = s.state == "preview" and (view.counts.change or 0) > 0 and not view.needsHome
    return view
end

_G.GT_CopyToShip = CopyToShip
return CopyToShip
