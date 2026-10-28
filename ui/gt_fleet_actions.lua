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

The second half of the module is the bulk edit of one default-order setting on many ships.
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
local edits = {}     -- session -> open bulk edit plan (see the bulk edit section below)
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
    edits[session] = nil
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

--[[
Bulk edit of one default-order setting on the selected ships.

The plan is GT-owned data until Apply: openEdit reads each target's default order once (read-only
engine calls), editView projects the plan for the chosen values, closeEdit drops it. Nothing is
written before Apply, and closing the screen only drops the plan.

Apply revalidates every target and writes through the native planned-default workflow of the
map's order editor (menu_map.lua copyDefaultOrderForPlanning / buttonDefaultOrderConfirm):
CreateOrder as planned default, CopyDefaultOrderParamsForPlanning, SetOrderParam on
"planneddefault", EnablePlannedDefaultOrder check, commit. A ship that already has a planned
default (an unconfirmed edit in its order menu or another editor) is skipped and its draft is left
alone. Targets are independent: a failed ship does not undo another one.

A field applies to a role only when the role's order declares a parameter of exactly that name
and scale; a role that names or scales it differently is incompatible, never converted.
Plan ids come from the request counter above; an Apply for any other id (a second click, a
handler from an older frame) does nothing.
]]

local ffi = require("ffi")
local C = ffi.C
for _, declaration in ipairs({
    "bool GetDefaultOrder(Order* result, UniverseID controllableid);",
    "bool GetPlannedDefaultOrder(Order* result, UniverseID controllableid);",
    "uint32_t CreateOrder(UniverseID controllableid, const char* orderid, bool default);",
    "bool EnablePlannedDefaultOrder(UniverseID controllableid, bool checkonly);",
    "void RemovePlannedDefaultOrder(UniverseID controllableid);",
    "uint32_t GetNumOrders(UniverseID controllableid);",
    "bool IsComponentClass(UniverseID componentid, const char* classname);",
}) do pcall(ffi.cdef, declaration) end

local EDIT_TEXT = {
    assist = 8777, inherited = 8777, noSetting = 8778, draft = 8779, limit = 8780, check = 8781,
    refused = 8782, unconfirmed = 8783, orderChanged = 8786, same = 8772, notGT = 8710, gone = 8720,
    unused = 8823,
}
FleetActions.EDIT_TEXT = EDIT_TEXT
FleetActions.EDIT_PAGE_SIZE = 10

-- Each field names the order parameter and the scale every role must declare for it (type, and for
-- numbers min and step; the upper limit is the engine's per-ship inputparams.max). autoRange: the
-- order's autoJumpDistanceByLevel flag rewrites these fields on a pilot level-up.
local RANGE = { type = "number", min = 1, step = 1 }
FleetActions.SETTINGS = {
    range = {
        label = 8760, autoRange = true,
        fields = {
            { param = "maxbuy", page = 1041, text = 10054, scale = RANGE },
            { param = "maxsell", page = 1041, text = 10057, scale = RANGE },
        },
    },
    notifications = {
        label = 8820,
        fields = {
            { param = "notifications", page = 77000, text = 1017, scale = { type = "number", min = 0, step = 1 } },
            { param = "logbookentries", page = 77000, text = 1012, scale = { type = "bool" } },
        },
    },
    trading = {
        label = 8821,
        fields = {
            { param = "distancepenalty", page = 77000, text = 1016, scale = { type = "number", min = 0, step = 5 } },
            { param = "backtrackTolerance", page = 77000, text = 1081, scale = { type = "number", min = 0, step = 1 } },
        },
    },
}

local function policy()
    return Mods.GalaxyTrader.OrderSettingsPolicy, Mods.GalaxyTrader.OrderSettingsValidation
end

local function defaultOrderdef(id)
    local buf = ffi.new("Order")
    if C.GetDefaultOrder(buf, id) then
        return ffi.string(buf.orderdef)
    end
end

-- Value of an engine order parameter on the field's scale: a number, or for bool parameters
-- true/false (GetOrderParams reports them as 0/1); nil when the engine value does not fit.
local function scaleValue(scale, value)
    if scale.type == "bool" then
        return policy().boolean(value)
    end
    return tonumber(value)
end

local function matchesScale(entry, scale)
    if entry.type ~= scale.type or entry.editable == false or scaleValue(scale, entry.value) == nil then
        return false
    end
    if scale.type == "bool" then
        return true
    end
    local input = entry.inputparams
    return type(input) == "table" and tonumber(input.min) == scale.min and tonumber(input.step) == scale.step
        and tonumber(input.max) ~= nil
end

-- Engine facts of one target, read without writing anything.
local function readFacts(row, setting)
    if row.isSubordinate then
        return { blocked = "incompatible", reason = EDIT_TEXT.assist }
    end
    local P = policy()
    local id, lid = ConvertStringTo64Bit(row.id), ConvertStringToLuaID(row.id)
    if not IsValidComponent(id) then
        return { blocked = "skipped", reason = EDIT_TEXT.gone }
    end
    if not GetComponentData(id, "isplayerowned") then
        return { blocked = "skipped", reason = EDIT_TEXT.notGT }
    end
    local orderdef = defaultOrderdef(id)
    if orderdef == "Assist" then
        return { blocked = "incompatible", reason = EDIT_TEXT.assist }
    end
    if not P.supported[orderdef] then
        return { blocked = "incompatible", reason = EDIT_TEXT.notGT }
    end
    if P.inheritsFromCommander[orderdef] then
        local commander = GetCommander(lid)
        if commander then
            local cid = ConvertIDTo64Bit(commander)
            if C.IsComponentClass(cid, "ship") and defaultOrderdef(cid) == orderdef then
                return { blocked = "incompatible", reason = EDIT_TEXT.inherited, orderdef = orderdef }
            end
        end
    end
    if C.GetPlannedDefaultOrder(ffi.new("Order"), id) then
        return { blocked = "skipped", reason = EDIT_TEXT.draft, orderdef = orderdef }
    end
    local list, queued = GetOrderParams(lid, "default"), tonumber(C.GetNumOrders(id))
    if type(list) ~= "table" or not queued then
        DebugError(string.format("[GT Fleet] bulk edit skipped %s: the engine did not report its default order (params %s, queue %s)",
            tostring(row.id), type(list), tostring(queued)))
        return { blocked = "skipped", reason = EDIT_TEXT.refused, orderdef = orderdef }
    end
    local byName = {}
    for index, entry in ipairs(list) do
        byName[entry.name] = { index = index, entry = entry }
    end
    -- A field the order-settings policy hides for this ship's other values is dormant: not edited.
    -- No component context: the policy then hides only what the order's own values decide.
    local hidden = P.evaluate({ orderdef = orderdef, params = list }, {}).hidden
    local fields, unused = {}, {}
    for _, field in ipairs(setting.fields) do
        local found = byName[field.param]
        if found and matchesScale(found.entry, field.scale) then
            if hidden[field.param] then
                unused[field.param] = true
            else
                local input = found.entry.inputparams
                fields[field.param] = { index = found.index, value = scaleValue(field.scale, found.entry.value),
                                        max = input and tonumber(input.max) }
            end
        end
    end
    local auto = setting.autoRange and byName.autoJumpDistanceByLevel
    return { orderdef = orderdef, list = list, fields = fields, unused = unused, queued = queued,
             autoRange = auto and P.boolean(auto.entry.value) == true }
end

-- First validator error the edit introduces (errors the order already had do not block it).
local function newError(facts, changes)
    local _, V = policy()
    local edited = {}
    for _, change in ipairs(changes) do
        edited[change.field.param] = change.to
    end
    local before, after = {}, {}
    for _, entry in ipairs(facts.list) do
        before[#before + 1] = { name = entry.name, value = entry.value }
        local value = edited[entry.name]
        if value == nil then value = entry.value end
        after[#after + 1] = { name = entry.name, value = value }
    end
    local known = {}
    for _, finding in ipairs(V.evaluate({ orderdef = facts.orderdef, params = before })) do
        if finding.severity == "error" then known[finding.id] = true end
    end
    for _, finding in ipairs(V.evaluate({ orderdef = facts.orderdef, params = after })) do
        if finding.severity == "error" and not known[finding.id] then return finding.message end
    end
end

-- What Apply would do to one target with the plan's values: status change | same | incompatible |
-- skipped | rejected, with a reason text id (and %1 argument) where it is not a change.
local function previewTarget(facts, values, setting)
    if facts.blocked then
        return { status = facts.blocked, reason = facts.reason }
    end
    for _, field in ipairs(setting.fields) do
        if values[field.param] ~= nil and not facts.fields[field.param] then
            return { status = "incompatible", reason = facts.unused[field.param] and EDIT_TEXT.unused or EDIT_TEXT.noSetting }
        end
    end
    local changes = {}
    for _, field in ipairs(setting.fields) do
        local want, have = values[field.param], facts.fields[field.param]
        if want ~= nil then
            if have.max and want > have.max then
                return { status = "rejected", reason = EDIT_TEXT.limit, arg = have.max }
            end
            if want ~= have.value then
                changes[#changes + 1] = { field = field, index = have.index, from = have.value, to = want }
            end
        end
    end
    if #changes == 0 then
        return { status = "same" }
    end
    local message = newError(facts, changes)
    if message then
        return { status = "rejected", reason = EDIT_TEXT.check, arg = message }
    end
    return { status = "change", changes = changes, queued = facts.queued, autoRange = facts.autoRange }
end

local function outcomeOf(planned)
    return { status = planned.status == "rejected" and "rejected" or "skipped",
             reason = planned.reason or EDIT_TEXT.same, arg = planned.arg }
end

-- Native planned-default workflow for one ship. Every draft created here is committed or removed
-- before returning; the result is observed by reading the default order back.
local function write(row, facts, changes)
    local id, lid = ConvertStringTo64Bit(row.id), ConvertStringToLuaID(row.id)
    C.CreateOrder(id, facts.orderdef, true)
    if not C.GetPlannedDefaultOrder(ffi.new("Order"), id) then
        return { status = "rejected", reason = EDIT_TEXT.refused }
    end
    CopyDefaultOrderParamsForPlanning(id)
    for _, change in ipairs(changes) do
        SetOrderParam(lid, "planneddefault", change.index, nil, change.to)
    end
    if not C.EnablePlannedDefaultOrder(id, true) then
        C.RemovePlannedDefaultOrder(id)
        return { status = "rejected", reason = EDIT_TEXT.refused }
    end
    C.EnablePlannedDefaultOrder(id, false)
    if defaultOrderdef(id) == facts.orderdef then
        local params = GetOrderParams(lid, "default")
        if type(params) ~= "table" then
            DebugError(string.format("[GT Fleet] bulk edit of %s not confirmed: the engine did not report the new default order", tostring(row.id)))
            return { status = "unknown", reason = EDIT_TEXT.unconfirmed }
        end
        local confirmed = true
        for _, change in ipairs(changes) do
            local entry = params[change.index]
            if not entry or entry.name ~= change.field.param or scaleValue(change.field.scale, entry.value) ~= change.to then
                confirmed = false
            end
        end
        if confirmed then
            return { status = "applied" }
        end
    end
    return { status = "unknown", reason = EDIT_TEXT.unconfirmed }
end

local function nextPlanId()
    lastRequest = lastRequest + 1
    return lastRequest
end

--- Opens the edit of a setting for the selected ships (projection.marked of GT_FleetModel).
function FleetActions.openEdit(session, settingId, marked)
    local setting = FleetActions.SETTINGS[settingId]
    if not setting or edits[session] or #marked.rows == 0 then
        return false
    end
    local targets = {}
    for i, row in ipairs(marked.rows) do
        targets[i] = { row = row, facts = readFacts(row, setting) }
    end
    edits[session] = { id = nextPlanId(), setting = settingId, state = "preview", values = {}, page = 1,
                       targets = targets, hidden = marked.hidden, gone = marked.gone }
    return true
end

--- Chooses a value for one field (nil = leave unchanged). A new value makes a new plan id.
function FleetActions.setEditValue(session, param, value)
    local edit = edits[session]
    if not edit or edit.state ~= "preview" or edit.values[param] == value then
        return false
    end
    edit.values[param] = value
    edit.id = nextPlanId()
    return true
end

function FleetActions.setEditPage(session, page)
    local edit = edits[session]
    if not edit or edit.page == page then
        return false
    end
    edit.page = page
    return true
end

--- Applies plan `planId` once. Returns false for any other id or an already applied plan.
function FleetActions.applyEdit(session, planId)
    local edit = edits[session]
    if not edit or edit.id ~= planId or edit.state ~= "preview" then
        return false
    end
    edit.state = "applied"
    local setting = FleetActions.SETTINGS[edit.setting]
    for _, target in ipairs(edit.targets) do
        local planned = previewTarget(target.facts, edit.values, setting)
        if planned.status == "change" then
            local fresh = readFacts(target.row, setting)
            if not fresh.blocked and fresh.orderdef ~= target.facts.orderdef then
                fresh = { blocked = "skipped", reason = EDIT_TEXT.orderChanged }
            end
            planned = previewTarget(fresh, edit.values, setting)
            target.outcome = planned.status == "change" and write(target.row, fresh, planned.changes) or outcomeOf(planned)
        else
            target.outcome = outcomeOf(planned)
        end
    end
    return true
end

function FleetActions.closeEdit(session)
    if not edits[session] then
        return false
    end
    edits[session] = nil
    return true
end

--[[
The open edit of a session, or nil:
  id (plan id for applyEdit), setting (SETTINGS entry), state "preview" | "applied",
  total, hidden, gone       selection scope (hidden by search/filter, no longer in the fleet)
  fields  { param, page, text, scale, value (chosen or nil), current { count, low, high, yes }, max }
          numbers: low/high/max over the compatible ships; bool: yes = ships with the value on
  counts  preview: change, same, incompatible, skipped, rejected; applied: applied, skipped,
          rejected, unknown
  ships   this page: { row, status, reason, arg, changes, queued, autoRange }
  page, pageCount, canApply
]]
function FleetActions.editView(session)
    local edit = edits[session]
    if not edit then
        return nil
    end
    local setting = FleetActions.SETTINGS[edit.setting]
    local view = { id = edit.id, setting = setting, state = edit.state, total = #edit.targets,
                   hidden = edit.hidden, gone = edit.gone, fields = {}, counts = {}, ships = {} }
    for i, field in ipairs(setting.fields) do
        local current, max = { count = 0, yes = 0 }, nil
        for _, target in ipairs(edit.targets) do
            local have = not target.facts.blocked and target.facts.fields[field.param]
            if have then
                current.count = current.count + 1
                if field.scale.type == "bool" then
                    current.yes = current.yes + (have.value and 1 or 0)
                else
                    current.low = math.min(current.low or have.value, have.value)
                    current.high = math.max(current.high or have.value, have.value)
                    max = math.max(max or have.max, have.max)
                end
            end
        end
        view.fields[i] = { param = field.param, page = field.page, text = field.text, scale = field.scale,
                           value = edit.values[field.param], current = current, max = max }
    end
    local all = {}
    for i, target in ipairs(edit.targets) do
        local item = target.outcome or previewTarget(target.facts, edit.values, setting)
        all[i] = { row = target.row, status = item.status, reason = item.reason, arg = item.arg,
                   changes = item.changes, queued = item.queued, autoRange = item.autoRange }
        view.counts[item.status] = (view.counts[item.status] or 0) + 1
    end
    local size = FleetActions.EDIT_PAGE_SIZE
    view.pageCount = math.max(1, math.ceil(#all / size))
    view.page = math.max(1, math.min(edit.page, view.pageCount))
    for i = (view.page - 1) * size + 1, math.min(#all, view.page * size) do
        view.ships[#view.ships + 1] = all[i]
    end
    view.canApply = edit.state == "preview" and (view.counts.change or 0) > 0
    return view
end

_G.GT_FleetActions = FleetActions
return FleetActions
