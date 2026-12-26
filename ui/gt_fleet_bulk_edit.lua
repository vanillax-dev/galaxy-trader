--[[
GalaxyTrader fleet screen - FleetBulkEdit
Bulk edit of one default-order setting on the selected ships of the fleet screen.

The plan is GT-owned data until Apply: openEdit reads each target's default order once (read-only
engine calls), editView projects the plan for the chosen values, closeEdit drops it. Nothing is
written before Apply, and closing the screen only drops the plan.

Apply revalidates every target and writes through the shared writer VX_OrderSettingsCopy.write
(ui/vx_order_settings_copy.lua), the native planned-default workflow of the map's order editor:
CreateOrder as planned default, CopyDefaultOrderParamsForPlanning, SetOrderParam on
"planneddefault", EnablePlannedDefaultOrder check, commit. A ship that already has a planned
default (an unconfirmed edit in its order menu or another editor) is skipped and its draft is left
alone. Targets are independent: a failed ship does not undo another one.

A field applies to a role only when the role's order declares a parameter of exactly that name
and scale; a role that names or scales it differently is incompatible, never converted.
Plan ids come from the counter below; an Apply for any other id (a second click, a handler from an
older frame) does nothing.
]]

local FleetBulkEdit = {}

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
FleetBulkEdit.EDIT_TEXT = EDIT_TEXT
FleetBulkEdit.EDIT_PAGE_SIZE = 10

-- Each field names the order parameter and the scale every role must declare for it (type, and for
-- numbers min and step; the upper limit is the engine's per-ship inputparams.max). names: the
-- parameter's name in an order that calls it differently (param stays the plan key). autoRange: the
-- order's autoJumpDistanceByLevel flag rewrites these fields on a pilot level-up.
local RANGE = { type = "number", min = 1, step = 1 }
local BOOL = { type = "bool" }
FleetBulkEdit.SETTINGS = {
    range = {
        label = 8760, autoRange = true,
        fields = {
            { param = "maxbuy", page = 1041, text = 10054, scale = RANGE,
              names = { GalaxyTraderMK4Supply = "jumpDistanceBuy" } },
            { param = "maxsell", page = 1041, text = 10057, scale = RANGE,
              names = { GalaxyTraderMK4Supply = "jumpDistanceCoverage" } },
            -- MK2 has one range for buying and selling.
            { param = "maxDistance", page = 77000, text = 20018, scale = RANGE },
        },
    },
    notifications = {
        label = 8820,
        fields = {
            { param = "notifications", page = 77000, text = 1017, scale = { type = "number", min = 0, step = 1 } },
            { param = "logbookentries", page = 77000, text = 1012, scale = BOOL },
        },
    },
    -- Labels are the order scripts' own param texts; priorityscoremultiplier is the MK3 scale (MK4 differs).
    trading = {
        label = 8821,
        fields = {
            { param = "distancepenalty", page = 77000, text = 1016, scale = { type = "number", min = 0, step = 5 } },
            { param = "backtrackTolerance", page = 77000, text = 1081, scale = { type = "number", min = 0, step = 1 } },
            { param = "allowillegal", page = 77000, text = 1011, scale = BOOL },
            { param = "enforceRouteIllegalLegality", page = 77000, text = 1070, scale = BOOL },
            { param = "ignoretraderules", page = 77000, text = 1058, scale = BOOL },
            { param = "autowares", page = 77000, text = 1015, scale = BOOL },
            { param = "ignoremk1supply", page = 77000, text = 1060, scale = BOOL },
            { param = "ignorecarrieraux", page = 77000, text = 1054, scale = BOOL },
            { param = "ignorebuildstorage", page = 77000, text = 1056, scale = BOOL },
            { param = "ignoreplayerpricing", page = 77000, text = 1092, scale = BOOL },
            { param = "factionpriority", page = 77000, text = 1014, scale = BOOL },
            { param = "idleParking", page = 77000, text = 1096, scale = BOOL },
            { param = "cargotarget", page = 77000, text = 1019, scale = { type = "number", min = 0, step = 5 } },
            { param = "priorityscoremultiplier", page = 77000, text = 1065, scale = { type = "number", min = 125, step = 25 } },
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

--- Engine facts of one target's default order, read without writing anything: { blocked, reason
--- (EDIT_TEXT), orderdef } for a ship that is gone, not GT, Assist, inheriting its commander's settings,
--- has a draft or reports no order; else { orderdef, list (GetOrderParams), queued }. Shared with the
--- settings copy (GT_FleetCopySettings); opts.allowDraft reads a ship with an unconfirmed draft anyway
--- (a copy SOURCE: its saved default order is what is copied).
function FleetBulkEdit.readTarget(row, opts)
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
    if not (opts and opts.allowDraft) and C.GetPlannedDefaultOrder(ffi.new("Order"), id) then
        return { blocked = "skipped", reason = EDIT_TEXT.draft, orderdef = orderdef }
    end
    local list, queued = GetOrderParams(lid, "default"), tonumber(C.GetNumOrders(id))
    if type(list) ~= "table" or not queued then
        DebugError(string.format("[GT Fleet] bulk edit skipped %s: the engine did not report its default order (params %s, queue %s)",
            tostring(row.id), type(list), tostring(queued)))
        return { blocked = "skipped", reason = EDIT_TEXT.refused, orderdef = orderdef }
    end
    return { orderdef = orderdef, list = list, queued = queued }
end

-- Engine facts of one target for a setting, read without writing anything.
local function readFacts(row, setting)
    local P = policy()
    local target = FleetBulkEdit.readTarget(row)
    if target.blocked then
        return target
    end
    local orderdef, list, queued = target.orderdef, target.list, target.queued
    local byName = {}
    for index, entry in ipairs(list) do
        byName[entry.name] = { index = index, entry = entry }
    end
    -- A field the order-settings policy hides for this ship's other values is dormant: not edited.
    -- No component context: the policy then hides only what the order's own values decide.
    local hidden = P.evaluate({ orderdef = orderdef, params = list }, {}).hidden
    local fields, unused = {}, {}
    for _, field in ipairs(setting.fields) do
        local name = field.names and field.names[orderdef] or field.param
        local found = byName[name]
        if found and matchesScale(found.entry, field.scale) then
            if hidden[name] then
                unused[field.param] = true
            else
                local input = found.entry.inputparams
                fields[field.param] = { index = found.index, name = name, value = scaleValue(field.scale, found.entry.value),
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
        edited[change.name] = change.to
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
                changes[#changes + 1] = { field = field, index = have.index, name = have.name, from = have.value, to = want }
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

-- One ship through the shared writer (native planned-default workflow). Every draft it creates is
-- committed or removed before returning; the result is observed by reading the default order back.
local function write(row, facts, changes)
    local planned = {}
    for i, change in ipairs(changes) do
        planned[i] = { name = change.name, index = change.index, type = change.field.scale.type, to = change.to }
    end
    local result = VX_OrderSettingsCopy.write(row.id, facts.orderdef, planned)
    if result.status == "applied" then
        return { status = "applied" }
    end
    if result.status == "rejected" then
        return { status = "rejected", reason = EDIT_TEXT.refused }
    end
    if result.detail == "noReadback" then
        DebugError(string.format("[GT Fleet] bulk edit of %s not confirmed: the engine did not report the new default order", tostring(row.id)))
    end
    return { status = "unknown", reason = EDIT_TEXT.unconfirmed }
end

local edits = {}   -- session -> open bulk edit plan
local lastPlan = 0

local function nextPlanId()
    lastPlan = lastPlan + 1
    return lastPlan
end

--- Drops the session's plan (the screen session ended). Nothing was written for it.
function FleetBulkEdit.close(session)
    edits[session] = nil
end

--- The selected ships with their own setup. A ship whose settings come from its commander (snapshot
--- FollowsCommander: an Assist member, or an inheriting order under a commander running the same order) is
--- never edited here; Apply re-checks the live state per ship (readFacts).
function FleetBulkEdit.commanders(marked)
    local rows = {}
    for _, row in ipairs(marked.rows) do
        if not row.followsCommander then
            rows[#rows + 1] = row
        end
    end
    return rows
end

--- Opens the edit of a setting for the selected fleet commanders (projection.marked of GT_FleetModel).
function FleetBulkEdit.openEdit(session, settingId, marked)
    local setting = FleetBulkEdit.SETTINGS[settingId]
    local commanders = FleetBulkEdit.commanders(marked)
    if not setting or edits[session] or #commanders == 0 then
        return false
    end
    local targets = {}
    for i, row in ipairs(commanders) do
        targets[i] = { row = row, facts = readFacts(row, setting) }
    end
    edits[session] = { id = nextPlanId(), setting = settingId, state = "preview", values = {}, page = 1,
                       targets = targets, hidden = marked.hidden, gone = marked.gone }
    return true
end

--- Chooses a value for one field (nil = leave unchanged). A new value makes a new plan id.
function FleetBulkEdit.setEditValue(session, param, value)
    local edit = edits[session]
    if not edit or edit.state ~= "preview" or edit.values[param] == value then
        return false
    end
    edit.values[param] = value
    edit.id = nextPlanId()
    return true
end

function FleetBulkEdit.setEditPage(session, page)
    local edit = edits[session]
    if not edit or edit.page == page then
        return false
    end
    edit.page = page
    return true
end

--- Applies plan `planId` once. Returns false for any other id or an already applied plan.
function FleetBulkEdit.applyEdit(session, planId)
    local edit = edits[session]
    if not edit or edit.id ~= planId or edit.state ~= "preview" then
        return false
    end
    edit.state = "applied"
    local setting = FleetBulkEdit.SETTINGS[edit.setting]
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

function FleetBulkEdit.closeEdit(session)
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
function FleetBulkEdit.editView(session)
    local edit = edits[session]
    if not edit then
        return nil
    end
    local setting = FleetBulkEdit.SETTINGS[edit.setting]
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
    local size = FleetBulkEdit.EDIT_PAGE_SIZE
    view.pageCount = math.max(1, math.ceil(#all / size))
    view.page = math.max(1, math.min(edit.page, view.pageCount))
    for i = (view.page - 1) * size + 1, math.min(#all, view.page * size) do
        view.ships[#view.ships + 1] = all[i]
    end
    view.canApply = edit.state == "preview" and (view.counts.change or 0) > 0
    return view
end

_G.GT_FleetBulkEdit = FleetBulkEdit
return FleetBulkEdit
