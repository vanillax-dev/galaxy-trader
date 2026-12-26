--[[
GalaxyTrader fleet screen - FleetCopySettings
"Copy settings from..." on the selected ships of the fleet screen: pick a GT ship, preview what each
selected ship would take over, apply.

Same shape as the bulk edit (ui/gt_fleet_bulk_edit.lua): the plan is GT-owned data until Apply, nothing
is written before it, closing the screen only drops the plan, and a plan id guards Apply. Reading,
planning and writing go through the shared core VX_OrderSettingsCopy (ui/vx_order_settings_copy.lua)
with GT's rules (ui/gt_settings_copy_rules.lua): settings are copied by parameter name, only between
ships with the same order type, never the home or the ship's own station, and never the commander or
fleet assignment. The ship checks (gone, not GT, Assist, uses its commander's settings, unconfirmed
draft) are the bulk edit's (FleetBulkEdit.readTarget), so both refuse the same ships the same way.

At Apply the source is read again: if its settings changed since the preview, nothing is written and
the preview is rebuilt with a new plan id (the player checks it again). Each target is read again
before it is written; a target whose order changed is skipped.
]]

local FleetCopySettings = {}

local Bulk = GT_FleetBulkEdit
local EDIT_TEXT = Bulk.EDIT_TEXT
local TEXT = {
    action = 8851, choose = 8852, copyFrom = 8853, differentOrder = 8854, capped = 8855, changes = 8856,
    more = 8857, source = 8858, dropped = 8859, sourceChanged = 8860, noSource = 8861, sourceGone = 8862,
}
FleetCopySettings.TEXT = TEXT
FleetCopySettings.PAGE_SIZE = Bulk.EDIT_PAGE_SIZE
FleetCopySettings.NAMES_SHOWN = 4

local function core()
    return VX_OrderSettingsCopy, GT_SettingsCopyRules
end

local function policy()
    return Mods.GalaxyTrader.OrderSettingsPolicy, Mods.GalaxyTrader.OrderSettingsValidation
end

-- First validator error the copy introduces (errors the order already had do not block it).
local function newError(orderdef, before, after)
    local _, V = policy()
    local known = {}
    for _, finding in ipairs(V.evaluate({ orderdef = orderdef, params = before })) do
        if finding.severity == "error" then known[finding.id] = true end
    end
    for _, finding in ipairs(V.evaluate({ orderdef = orderdef, params = after })) do
        if finding.severity == "error" and not known[finding.id] then return finding.message end
    end
end

-- A list entry that names a component (station, sector) exists only while the component does.
local function exists(item, itemType)
    if itemType ~= "object" then
        return true
    end
    return IsValidComponent(ConvertStringTo64Bit(tostring(item))) == true
end

local PLAN_ENV = { exists = exists, validate = newError }

-- The source's settings: { capture } or { reason } when it cannot be copied from.
local function readSource(row)
    local Copy, Rules = core()
    local facts = Bulk.readTarget(row, { allowDraft = true })
    if facts.blocked then
        local reason = facts.reason == EDIT_TEXT.inherited and EDIT_TEXT.inherited or TEXT.sourceGone
        return { reason = reason }
    end
    local capture = Copy.capture(facts.orderdef, facts.list, Rules)
    if not capture then
        return { reason = TEXT.sourceGone }
    end
    return { capture = capture, orderdef = facts.orderdef }
end

local function sameCapture(a, b)
    local Copy = core()
    if a.orderdef ~= b.orderdef or #a.names ~= #b.names then
        return false
    end
    for i, name in ipairs(a.names) do
        local x, y = a.values[name], b.values[name]
        if b.names[i] ~= name or not y or Copy.key(x.value) ~= Copy.key(y.value) then
            return false
        end
    end
    return true
end

local function autoRangeOn(list)
    local P = policy()
    for _, entry in ipairs(list) do
        if entry.name == "autoJumpDistanceByLevel" then
            return P.boolean(entry.value) == true
        end
    end
    return false
end

-- What Apply would do to one target: status change | same | incompatible | skipped | rejected, with a
-- reason text id and %1 argument where it is not a change.
local function planTarget(capture, sourceId, row, facts)
    local Copy, Rules = core()
    if row.id == sourceId then
        return { status = "skipped", reason = TEXT.source }
    end
    if facts.blocked then
        return { status = facts.blocked, reason = facts.reason }
    end
    local plan = Copy.plan(capture, { orderdef = facts.orderdef, params = facts.list }, Rules, PLAN_ENV)
    if plan.status == "same" then
        return { status = "same", notes = plan.notes }
    end
    if plan.status == "refused" then
        if plan.reason == "differentOrder" then
            return { status = "incompatible", reason = TEXT.differentOrder, arg = row.roleName or plan.arg }
        elseif plan.reason == "limit" then
            return { status = "rejected", reason = EDIT_TEXT.limit, arg = plan.arg }
        elseif plan.reason == "check" then
            return { status = "rejected", reason = EDIT_TEXT.check, arg = plan.arg }
        end
        return { status = "incompatible", reason = EDIT_TEXT.noSetting }
    end
    local capped, ranged = Rules.orders[facts.orderdef].capped or {}, false
    for _, change in ipairs(plan.changes) do
        ranged = ranged or capped[change.name] == true
    end
    return { status = "change", changes = plan.changes, notes = plan.notes, queued = facts.queued,
             autoRange = ranged and autoRangeOn(facts.list) }
end

local function outcomeOf(planned)
    return { status = planned.status == "rejected" and "rejected" or "skipped",
             reason = planned.reason or EDIT_TEXT.same, arg = planned.arg }
end

local function write(row, orderdef, changes)
    local Copy = core()
    local result = Copy.write(row.id, orderdef, changes)
    if result.status == "applied" then
        return { status = "applied" }
    end
    if result.status == "rejected" then
        return { status = "rejected", reason = EDIT_TEXT.refused }
    end
    if result.detail == "noReadback" then
        DebugError(string.format("[GT Fleet] settings copy to %s not confirmed: the engine did not report the new default order", tostring(row.id)))
    end
    return { status = "unknown", reason = EDIT_TEXT.unconfirmed }
end

local copies = {}   -- session -> open copy
local lastPlan = 0

local function nextPlanId()
    lastPlan = lastPlan + 1
    return lastPlan
end

--- Drops the session's copy (the screen session ended). Nothing was written for it.
function FleetCopySettings.close(session)
    copies[session] = nil
end

local function supported(orderdef)
    local _, Rules = core()
    return orderdef ~= nil and Rules.orders[orderdef] ~= nil
end

--- Ships the selected ships can copy from: GT ships with their own settings (not following a
--- commander) whose order type is one of the selected ships' order types, sorted by order, then name.
--- A selected ship can be the source, unless it is the only selected one. rows: every ship of the snapshot.
function FleetCopySettings.candidates(targets, rows)
    local types = {}
    for _, row in ipairs(targets) do
        if supported(row.roleOrderId) then types[row.roleOrderId] = true end
    end
    local only = #targets == 1 and targets[1].id or nil
    local list = {}
    for _, row in ipairs(rows) do
        if not row.followsCommander and types[row.roleOrderId] and row.id ~= only then
            list[#list + 1] = row
        end
    end
    table.sort(list, function(a, b)
        local ra, rb = a.roleName or a.roleOrderId, b.roleName or b.roleOrderId
        if ra ~= rb then return ra < rb end
        if (a.name or "") ~= (b.name or "") then return (a.name or "") < (b.name or "") end
        return a.id < b.id
    end)
    return list
end

--- Opens "Copy settings from..." for the selected ships (projection.marked of GT_FleetModel). rows: every
--- ship of the snapshot (source candidates); preferredId: the ship open in the detail pane, preselected
--- when it is a candidate.
function FleetCopySettings.open(session, marked, rows, preferredId)
    local targets = Bulk.commanders(marked)
    if copies[session] or #targets == 0 then
        return false
    end
    local candidates = FleetCopySettings.candidates(targets, rows)
    local copy = { id = nextPlanId(), state = "pick", targets = {}, candidates = candidates, page = 1,
                   hidden = marked.hidden, gone = marked.gone }
    for i, row in ipairs(targets) do
        copy.targets[i] = { row = row }
    end
    copies[session] = copy
    for _, row in ipairs(candidates) do
        if row.id == preferredId then
            FleetCopySettings.chooseSource(session, row.id)
        end
    end
    return true
end

-- Reads every target and plans it against the copy's capture.
local function planAll(copy)
    for _, target in ipairs(copy.targets) do
        target.facts = target.row.id == copy.source.id and { blocked = "skipped" } or Bulk.readTarget(target.row)
        target.outcome = nil
    end
end

--- Chooses the ship to copy from (a candidate id) and builds the preview. A new source makes a new plan id.
function FleetCopySettings.chooseSource(session, sourceId)
    local copy = copies[session]
    if not copy or copy.state == "applied" or (copy.source and copy.source.id == sourceId) then
        return false
    end
    local row
    for _, candidate in ipairs(copy.candidates) do
        if candidate.id == sourceId then row = candidate end
    end
    if not row then
        return false
    end
    copy.source, copy.sourceChanged, copy.page = row, false, 1
    local read = readSource(row)
    copy.id = nextPlanId()
    if not read.capture then
        copy.state, copy.capture, copy.sourceError = "pick", nil, read.reason
        return true
    end
    copy.state, copy.capture, copy.sourceError = "preview", read.capture, nil
    planAll(copy)
    return true
end

function FleetCopySettings.setPage(session, page)
    local copy = copies[session]
    if not copy or copy.page == page then
        return false
    end
    copy.page = page
    return true
end

--- Applies plan `planId` once. Returns false for any other id, an already applied plan or a preview without
--- a change. When the
--- source's settings changed since the preview, nothing is written: the preview is rebuilt with a new id.
function FleetCopySettings.apply(session, planId)
    local copy = copies[session]
    if not copy or copy.id ~= planId or copy.state ~= "preview" or not FleetCopySettings.view(session).canApply then
        return false
    end
    local read = readSource(copy.source)
    if not read.capture then
        copy.state, copy.capture, copy.sourceError, copy.id = "pick", nil, read.reason, nextPlanId()
        return true
    end
    if not sameCapture(copy.capture, read.capture) then
        copy.capture, copy.sourceChanged, copy.id = read.capture, true, nextPlanId()
        planAll(copy)
        return true
    end
    copy.state, copy.sourceChanged = "applied", false
    for _, target in ipairs(copy.targets) do
        local planned = planTarget(copy.capture, copy.source.id, target.row, target.facts)
        if planned.status == "change" then
            local fresh = Bulk.readTarget(target.row)
            if not fresh.blocked and fresh.orderdef ~= target.facts.orderdef then
                fresh = { blocked = "skipped", reason = EDIT_TEXT.orderChanged }
            end
            planned = planTarget(copy.capture, copy.source.id, target.row, fresh)
            target.outcome = planned.status == "change" and write(target.row, fresh.orderdef, planned.changes)
                or outcomeOf(planned)
            if target.outcome.status == "applied" then
                target.outcome.changes, target.outcome.notes = planned.changes, planned.notes
            end
        else
            target.outcome = outcomeOf(planned)
        end
    end
    return true
end

function FleetCopySettings.closeCopy(session)
    if not copies[session] then
        return false
    end
    copies[session] = nil
    return true
end

--[[
The open copy of a session, or nil:
  id (plan id for apply), state "pick" | "preview" | "applied", total, hidden, gone (selection scope)
  candidates     rows to copy from (snapshot rows; text built by the view)
  source         the chosen source row or nil; sourceError (text id) when it cannot be copied from
  sourceChanged  true when Apply found the source changed and rebuilt the preview instead of writing
  counts         preview: change, same, incompatible, skipped, rejected; applied: applied, skipped,
                 rejected, unknown
  ships          this page: { row, status, reason, arg, changes, notes, queued, autoRange }
  page, pageCount, canApply
]]
function FleetCopySettings.view(session)
    local copy = copies[session]
    if not copy then
        return nil
    end
    local view = { id = copy.id, state = copy.state, total = #copy.targets, hidden = copy.hidden, gone = copy.gone,
                   candidates = copy.candidates, source = copy.source, sourceError = copy.sourceError,
                   sourceChanged = copy.sourceChanged, counts = {}, ships = {}, page = 1, pageCount = 1 }
    if copy.state == "pick" then
        view.canApply = false
        return view
    end
    local all = {}
    for i, target in ipairs(copy.targets) do
        local item = target.outcome or planTarget(copy.capture, copy.source.id, target.row, target.facts)
        all[i] = { row = target.row, status = item.status, reason = item.reason, arg = item.arg, changes = item.changes,
                   notes = item.notes, queued = item.queued, autoRange = item.autoRange }
        view.counts[item.status] = (view.counts[item.status] or 0) + 1
    end
    local size = FleetCopySettings.PAGE_SIZE
    view.pageCount = math.max(1, math.ceil(#all / size))
    view.page = math.max(1, math.min(copy.page, view.pageCount))
    for i = (view.page - 1) * size + 1, math.min(#all, view.page * size) do
        view.ships[#view.ships + 1] = all[i]
    end
    view.canApply = copy.state == "preview" and (view.counts.change or 0) > 0
    return view
end

-- Shared with "Copy GT settings from..." on any ship (ui/gt_copy_to_ship.lua): the same source read, plan,
-- write and checks, so both places copy by the same rules.
FleetCopySettings.readSource = readSource
FleetCopySettings.sameCapture = sameCapture
FleetCopySettings.planTarget = planTarget
FleetCopySettings.outcomeOf = outcomeOf
FleetCopySettings.write = write
FleetCopySettings.newError = newError
FleetCopySettings.PLAN_ENV = PLAN_ENV

_G.GT_FleetCopySettings = FleetCopySettings
return FleetCopySettings
