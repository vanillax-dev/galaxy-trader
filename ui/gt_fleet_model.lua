--[[
GalaxyTrader fleet screen - FleetModel
Pure projection of a FleetData session state plus view state into ordered rows and the
selected ship. Selection is held by ship identity, never by row index. No engine calls.

View intents (each returns true when the view changed; the caller then invalidates):
  select(view, shipId)        current ship for the detail pane
  setSearch(view, text)       ship name, ship id code or pilot name; plain, case-insensitive
  setSort(view, column)       "name" | "role" | "pilot" | "sector" (home sector); the same column again flips direction
  setFilter(view, kind, v)    kind from FleetModel.FILTERS; nil clears it
  setGroup(view, groupBy)     "none" or a key of FleetModel.GROUPS
  setPage(view, number)       explicit list page (PAGE_SIZE ships each)
  setMarked(view, shipId, on) multi-selection; markAll(view, shipIds); clearMarked(view)
  resort(view)                re-sort on the next accepted snapshot (explicit Refresh)

Row order is frozen between explicit view changes: syncOrder ranks every ship of the snapshot by the sort
when the order is unset (first snapshot, sort/search/filter/grouping change) or a resort is pending and a
newer snapshot arrived. Background updates keep each listed ship's place even when its sort key changed
(names carry level and XP); ships new to the fleet follow, in sort order.
]]

local FleetModel = { PAGE_SIZE = 50 }

-- A view change (search, sort, filter, grouping) drops the explicit page so the list opens on
-- the page of the selected ship. listVersion counts list layout changes: a saved scroll
-- position only applies to the same version.
local function changed(view)
    view.page = nil
    view.listVersion = view.listVersion + 1
    view.order = nil
    return true
end

--- Explicit page; kept across refreshes (clamped) until the next view change.
function FleetModel.setPage(view, page)
    if view.page == page then
        return false
    end
    view.page = page
    view.listVersion = view.listVersion + 1
    return true
end

function FleetModel.newView()
    return { selectedId = nil, search = "", sort = { column = "name", descending = false }, filters = {},
             groupBy = "none", page = nil, listVersion = 0, marked = {}, order = nil, resortPending = false,
             orderSnapshot = nil }
end

--- Returns true when the selection changed.
function FleetModel.select(view, shipId)
    if view.selectedId == shipId then
        return false
    end
    view.selectedId = shipId
    return true
end

-- Multi-selection (bulk-edit targets): a set of ship ids, independent of the detail ship and
-- of the list layout. Ids of ships that left the fleet stay counted as gone until cleared.
function FleetModel.setMarked(view, shipId, on)
    on = on and true or nil
    if view.marked[shipId] == on then
        return false
    end
    view.marked[shipId] = on
    return true
end

function FleetModel.markAll(view, shipIds)
    local any = false
    for _, id in ipairs(shipIds) do
        if not view.marked[id] then
            view.marked[id], any = true, true
        end
    end
    return any
end

function FleetModel.clearMarked(view)
    if next(view.marked) == nil then
        return false
    end
    view.marked = {}
    return true
end

local function projectMarked(view, rows, snapshot)
    local marked = { rows = {}, ids = {}, shown = 0, hidden = 0, gone = 0 }
    local listed = {}
    for _, row in ipairs(rows) do
        listed[row.id] = true
        if view.marked[row.id] then
            marked.rows[#marked.rows + 1], marked.ids[row.id] = row, true
            marked.shown = marked.shown + 1
        end
    end
    for _, row in ipairs(snapshot.ships) do
        if view.marked[row.id] and not listed[row.id] then
            marked.rows[#marked.rows + 1], marked.ids[row.id] = row, true
            marked.hidden = marked.hidden + 1
        end
    end
    for id in pairs(view.marked) do
        if not snapshot.byId[id] then
            marked.gone = marked.gone + 1
        end
    end
    return marked
end

function FleetModel.setSearch(view, text)
    text = string.match(text or "", "^%s*(.-)%s*$")
    if view.search == text then
        return false
    end
    view.search = text
    return changed(view)
end

-- Filter kinds: view.filters[kind] = value (nil = inactive). A row is listed when every
-- active kind accepts it. ctx.attention is the attention entry per ship id (see attentionEntries).
FleetModel.FILTERS = {
    role = function(row, value) return row.roleOrderId == value end,
    activity = function(row, value) return row.activity == value end,
    -- The ships of the three qualification summary counts: unqualified, research needed (qualified with a
    -- research block) and unknown (no registered pilot, unrecognised class or no data).
    unqualified = function(row)
        local q = row.qualification
        return q.state ~= "qualified" or q.researchTier > 0
    end,
    attention = function(row, _, ctx) return ctx.attention[row.id] ~= nil end,
    -- Ships with their own setup: subordinates that take their settings from a commander are hidden.
    commanders = function(row) return not row.followsCommander end,
}

--[[
Attention needed: reasons the domain recorded for a ship that the player can act on. Nothing is
inferred from idle time; a ship with no recorded reason has no entry, whatever it is doing.
FleetModel.ATTENTION lists the reason codes in display order with the FleetActions ids that are
relevant to them (the entry offers these, with their availability).
Sources (row fields from md GT_Fleet_ReadReasons):
  qualification.state "unqualified"  only while qualification is shown
  trainingState                      training_unavailable_funds / _station (the pilot's last training attempt)
  noTrade                            latest no-trade retry reason of a MK3/MK4 ship. The record outlives the
                                     retry loop (it is cleared only by a found trade), so it is current only
                                     while the ship is waiting or searching, stale when its activity is
                                     unknown, and not shown while the ship is doing anything else
  opUnreachable, opCargoDisposal     op-state flags; not shown while the ship is working (resolving them)
]]
FleetModel.ATTENTION = {
    { code = "unqualified", actions = { academy = true } },
    { code = "training_funds", actions = { academy = true } },
    { code = "training_station", actions = { academy = true } },
    { code = "funds", actions = { diagnose = true } },
    { code = "no_trade", actions = { diagnose = true } },
    { code = "trade_rules", actions = { diagnose = true } },
    { code = "route_blocked", actions = { diagnose = true } },
    { code = "no_home", actions = { diagnose = true } },
    { code = "unreachable", actions = { diagnose = true } },
    { code = "cargo_unsellable", actions = { diagnose = true } },
    { code = "no_trade_unknown", actions = { diagnose = true } },
}

-- No-trade retry reasons ($GT_NoTradeHistory.$Reason) the screen explains; any other recorded code is
-- "no_trade_unknown". busy, busy_batch and home_refresh are system load: the ship retries by itself.
local NO_TRADE_REASONS = {
    no_trade = "no_trade", insufficient_funds = "funds", trade_rules_violation = "trade_rules",
    route_illegal_pre_transit = "route_blocked", no_home_sector = "no_home", no_training_stations = "training_station",
}
local ORDINARY_NO_TRADE = { busy = true, busy_batch = true, home_refresh = true }
local TRAINING_REASONS = { training_unavailable_funds = "training_funds", training_unavailable_station = "training_station" }
local NO_TRADE_ACTIVITY = { waiting = "current", searching = "current", unknown = "stale" }

-- Entry of one ship or nil: { reasons = { { code, since, sinceExact, duration, stale } } in ATTENTION order,
-- actions = { [actionId] = true } }. duration is in game seconds up to the snapshot's observation, nil when
-- the start was not recorded. Two sources of the same code merge: the known start wins, and the reason is
-- stale only when every source is.
local function attentionEntry(row, observedAt, qualificationShown)
    local found = {}
    local function add(code, since, sinceExact, stale)
        local reason = found[code]
        if not reason then
            reason = { code = code, stale = stale }
            found[code] = reason
        else
            reason.stale = reason.stale and stale
        end
        if since and not reason.since then
            reason.since, reason.sinceExact, reason.duration = since, sinceExact, observedAt - since
        end
    end
    if qualificationShown and row.qualification.state == "unqualified" then
        add("unqualified", nil, nil, false)
    end
    if TRAINING_REASONS[row.trainingState] then
        add(TRAINING_REASONS[row.trainingState], nil, nil, false)
    end
    local noTrade, freshness = row.noTrade, NO_TRADE_ACTIVITY[row.activity]
    if noTrade and freshness and not ORDINARY_NO_TRADE[noTrade.reason] then
        add(NO_TRADE_REASONS[noTrade.reason] or "no_trade_unknown", noTrade.since, noTrade.sinceExact, freshness == "stale")
    end
    if row.activity ~= "working" then
        if row.opUnreachable then
            add("unreachable", nil, nil, false)
        end
        if row.opCargoDisposal then
            add("cargo_unsellable", nil, nil, false)
        end
    end
    local entry = { reasons = {}, actions = {} }
    for _, kind in ipairs(FleetModel.ATTENTION) do
        if found[kind.code] then
            entry.reasons[#entry.reasons + 1] = found[kind.code]
            for id in pairs(kind.actions) do
                entry.actions[id] = true
            end
        end
    end
    return entry.reasons[1] and entry or nil
end

local function attentionEntries(snapshot, qualificationShown)
    local attention = { count = 0, byId = {} }
    for _, row in ipairs(snapshot.ships) do
        local entry = attentionEntry(row, snapshot.observedAt, qualificationShown)
        if entry then
            attention.byId[row.id] = entry
            attention.count = attention.count + 1
        end
    end
    return attention
end

--- Qualification is shown only while modifications are effectively on. When they are not, an active
--- Unqualified filter is cleared (the list must not stay filtered by something that is not shown).
--- Called by the entry before every projection; returns true when the filter was cleared.
function FleetModel.syncQualification(view, state)
    local modifications = state.modifications
    if modifications and modifications.effective then
        return false
    end
    return FleetModel.setFilter(view, "unqualified", nil)
end

function FleetModel.setFilter(view, kind, value)
    if not FleetModel.FILTERS[kind] then
        error("unknown filter " .. tostring(kind))
    end
    if view.filters[kind] == value then
        return false
    end
    view.filters[kind] = value
    return changed(view)
end

local function passesFilters(row, filters, ctx)
    for kind, value in pairs(filters) do
        if not FleetModel.FILTERS[kind](row, value, ctx) then
            return false
        end
    end
    return true
end

-- Role filter options over the whole snapshot; an active role no ship has any more stays
-- offered (count 0) so the filter never hides the list invisibly.
local function roleOptions(ships, active)
    local options, byId = {}, {}
    for _, row in ipairs(ships) do
        local option = byId[row.roleOrderId]
        if not option then
            option = { id = row.roleOrderId, name = row.roleName or row.roleOrderId, count = 0 }
            byId[row.roleOrderId] = option
            options[#options + 1] = option
        end
        option.count = option.count + 1
    end
    table.sort(options, function(a, b)
        local an, bn = string.lower(a.name), string.lower(b.name)
        if an ~= bn then
            return an < bn
        end
        return a.id < b.id
    end)
    if active and not byId[active] then
        options[#options + 1] = { id = active, name = active, count = 0 }
    end
    return options
end

-- Activity filter options { id, count } over the whole snapshot, ordered by code; an active activity no
-- ship has any more stays offered with count 0, like the role options.
local function activityOptions(ships, active)
    local options, byId = {}, {}
    for _, row in ipairs(ships) do
        local option = byId[row.activity]
        if not option then
            option = { id = row.activity, count = 0 }
            byId[row.activity] = option
            options[#options + 1] = option
        end
        option.count = option.count + 1
    end
    table.sort(options, function(a, b) return a.id < b.id end)
    if active and not byId[active] then
        options[#options + 1] = { id = active, count = 0 }
    end
    return options
end

-- Grouping keys: return key, name[, idcode] of the row's group; key nil = the "none" group
-- (independent ships, no home station, no home sector), listed last. Display grouping only:
-- it never changes a commander or an assignment.
FleetModel.GROUPS = {
    commander = function(row, byId, leaders)
        if row.isSubordinate and row.commanderId then
            local leader = byId[row.commanderId]
            if leader then
                return leader.id, leader.name, leader.idcode
            end
            return row.commanderId, row.commanderName
        end
        if leaders[row.id] then
            return row.id, row.name, row.idcode
        end
        return nil
    end,
    -- The top-level fleet: ships under one fleet commander (a ship or a station), named by the fleet name.
    fleet = function(row) return row.fleetCommanderId, row.fleetName end,
    homeStation = function(row) return row.homeStationId, row.homeStationName end,
    homeSector = function(row) return row.homeSectorId, row.homeSectorName end,
    role = function(row) return row.roleOrderId, row.roleName or row.roleOrderId end,
}

function FleetModel.setGroup(view, groupBy)
    if groupBy ~= "none" and not FleetModel.GROUPS[groupBy] then
        error("unknown grouping " .. tostring(groupBy))
    end
    if view.groupBy == groupBy then
        return false
    end
    view.groupBy = groupBy
    return changed(view)
end

local function groupBefore(a, b)
    if (a.key == nil) ~= (b.key == nil) then
        return b.key == nil
    end
    local an, bn = string.lower(a.name or ""), string.lower(b.name or "")
    if an ~= bn then
        return an < bn
    end
    return (a.key or "") < (b.key or "")
end

-- Splits sorted rows into groups (each keeps the row order) and returns the groups in display
-- order plus the rows re-concatenated group by group.
local function groupRows(rows, groupBy, snapshot)
    local keyOf = FleetModel.GROUPS[groupBy]
    local leaders = {}
    for _, row in ipairs(snapshot.ships) do
        if row.isSubordinate and row.commanderId then
            leaders[row.commanderId] = true
        end
    end
    local groups, byKey = {}, {}
    for _, row in ipairs(rows) do
        local key, name, idcode = keyOf(row, snapshot.byId, leaders)
        local bucket = key or false
        local group = byKey[bucket]
        if not group then
            group = { key = key, name = name, idcode = idcode, rows = {} }
            byKey[bucket] = group
            groups[#groups + 1] = group
        end
        group.rows[#group.rows + 1] = row
    end
    table.sort(groups, groupBefore)
    local ordered = {}
    for _, group in ipairs(groups) do
        group.first, group.count = #ordered + 1, #group.rows
        for _, row in ipairs(group.rows) do
            ordered[#ordered + 1] = row
        end
        group.rows = nil
    end
    return groups, ordered
end

-- Bounded page of rows; without an explicit page, the page holding the selected ship.
local function page(rows, selected, explicit)
    local size = FleetModel.PAGE_SIZE
    local count = math.max(1, math.ceil(#rows / size))
    local number = explicit
    if not number then
        number = 1
        for i, row in ipairs(rows) do
            if row == selected then
                number = math.ceil(i / size)
                break
            end
        end
    end
    number = math.max(1, math.min(number, count))
    return { number = number, count = count, first = (number - 1) * size + 1, last = math.min(number * size, #rows) }
end

local function matchesSearch(row, needle)
    if needle == "" then
        return true
    end
    for _, value in ipairs({ row.name, row.idcode, row.pilotName or "" }) do
        if string.find(string.lower(value), needle, 1, true) then
            return true
        end
    end
    return false
end

local SORT_KEYS = {
    name = function(row) return string.lower(row.name) end,
    role = function(row) return string.lower(row.roleName or row.roleOrderId) end,
    pilot = function(row) return string.lower(row.pilotName or "") end,
    -- As the column reads: "station - home sector" for a fleet attached to a station.
    sector = function(row)
        local sector = row.homeSectorName or ""
        return string.lower(row.fleetStationName and (row.fleetStationName .. " - " .. sector) or sector)
    end,
}

--- Same column again flips the direction; another column starts ascending.
function FleetModel.setSort(view, column)
    if not SORT_KEYS[column] then
        error("unknown sort column " .. tostring(column))
    end
    if view.sort.column == column then
        view.sort.descending = not view.sort.descending
    else
        view.sort.column, view.sort.descending = column, false
    end
    return changed(view)
end

-- The sort column decides first (in the chosen direction); name, id code and id then break
-- ties ascending, so equal keys keep one stable order.
local function comparator(sort)
    local key, descending = SORT_KEYS[sort.column], sort.descending
    return function(a, b)
        local ka, kb = key(a), key(b)
        if ka ~= kb then
            if descending then
                return ka > kb
            end
            return ka < kb
        end
        local an, bn = string.lower(a.name), string.lower(b.name)
        if an ~= bn then
            return an < bn
        end
        if a.idcode ~= b.idcode then
            return a.idcode < b.idcode
        end
        return a.id < b.id
    end
end

--- Explicit Refresh: the next accepted snapshot is sorted afresh. Returns false (nothing to redraw yet).
function FleetModel.resort(view)
    view.resortPending = true
    return false
end

--- Fixes the row order for this snapshot (see header). Call before project.
function FleetModel.syncOrder(view, state)
    local snapshot = state.snapshot
    if not snapshot or (view.order and not (view.resortPending and snapshot ~= view.orderSnapshot)) then
        return
    end
    local ships = {}
    for i, row in ipairs(snapshot.ships) do
        ships[i] = row
    end
    table.sort(ships, comparator(view.sort))
    local order = {}
    for i, row in ipairs(ships) do
        order[row.id] = i
    end
    view.order, view.orderSnapshot, view.resortPending = order, snapshot, false
end

-- Frozen order: ranked ships keep their rank; unranked (new) ships follow in sort order.
local function frozenComparator(view)
    local order, sorted = view.order, comparator(view.sort)
    return function(a, b)
        local ra, rb = order[a.id], order[b.id]
        if ra and rb then
            return ra < rb
        end
        if ra or rb then
            return ra ~= nil
        end
        return sorted(a, b)
    end
end

-- Counts over the whole snapshot while qualification is shown. The three counts never overlap:
-- unqualified = known pilot below the first tier of a known class; research = qualified but a tier
-- is blocked by Consortium research (not counted as unqualified); unknown = no registered pilot,
-- unrecognised class or no data.
local function qualificationSummary(snapshot, modifications)
    local summary = { shown = modifications ~= nil and modifications.effective == true, unqualified = 0, research = 0,
                      unknown = 0 }
    if not summary.shown then
        return summary
    end
    for _, row in ipairs(snapshot.ships) do
        local q = row.qualification
        if q.state == "unqualified" then
            summary.unqualified = summary.unqualified + 1
        elseif q.state == "qualified" then
            if q.researchTier > 0 then
                summary.research = summary.research + 1
            end
        else
            summary.unknown = summary.unknown + 1
        end
    end
    return summary
end

--[[
Projection:
  status        "loading" | "error" | "empty" | "ready" (ready may still match no ship)
  error         FleetData error code of the latest reply ("malformed" | "unsupported"), or nil
  rows          ships matching search and filters, in display order (shared read-only rows)
  groupBy       "none" or the active grouping
  groups        with a grouping: { key, name, idcode, first, count } in display order; the
                group's ships are rows[first .. first + count - 1]; key nil = the "none" group
  total         ships in the accepted snapshot
  search        the active search text
  sort          { column, descending } (a copy)
  filters       { [kind] = value } active filters (a copy)
  qualification { shown, unqualified, research, unknown } - shown is the effective modifications flag;
                counts are over the whole snapshot and are 0 while not shown
  roles         role filter options { id, name, count } over the whole snapshot
  activities    activity filter options { id, count } over the whole snapshot
  attention     { count, byId = { [shipId] = { reasons, actions } } } over the whole snapshot (see
                attentionEntry); unqualified reasons only while qualification is shown
  commanders    ships with their own setup (not following a commander) over the whole snapshot
  vanillaXp     vanilla XP only mode is on (the Trading Academy has no effect and is not offered)
  selected      row of the selected ship, or nil
  selectedGone  a ship was selected but is not in the accepted snapshot
  page          { number, count, first, last }: the listed slice rows[first .. last]
  marked        multi-selection resolved against the snapshot: rows (each ship once; listed
                ones in display order, then hidden ones), ids (set), shown (listed), hidden
                (in the fleet but filtered out), gone (selected ids no longer in the snapshot)
]]
function FleetModel.project(state, view)
    local filters = {}
    for kind, value in pairs(view.filters) do
        filters[kind] = value
    end
    local projection = { status = state.status, error = state.error, rows = {}, total = 0, search = view.search,
                         sort = { column = view.sort.column, descending = view.sort.descending },
                         filters = filters, roles = {}, activities = {}, groupBy = view.groupBy,
                         qualification = { shown = false, unqualified = 0, research = 0, unknown = 0 },
                         attention = { count = 0, byId = {} }, commanders = 0 }
    local snapshot = state.snapshot
    if not snapshot then
        return projection
    end
    for _, row in ipairs(snapshot.ships) do
        if not row.followsCommander then
            projection.commanders = projection.commanders + 1
        end
    end
    projection.qualification = qualificationSummary(snapshot, state.modifications)
    projection.vanillaXp = state.modifications ~= nil and state.modifications.reason == "vanilla_xp_mode"
    projection.attention = attentionEntries(snapshot, projection.qualification.shown)
    local ctx = { attention = projection.attention.byId }
    local needle = string.lower(view.search)
    for _, row in ipairs(snapshot.ships) do
        if matchesSearch(row, needle) and passesFilters(row, view.filters, ctx) then
            projection.rows[#projection.rows + 1] = row
        end
    end
    table.sort(projection.rows, view.order and frozenComparator(view) or comparator(view.sort))
    if view.groupBy ~= "none" then
        projection.groups, projection.rows = groupRows(projection.rows, view.groupBy, snapshot)
    end
    projection.roles = roleOptions(snapshot.ships, view.filters.role)
    projection.activities = activityOptions(snapshot.ships, view.filters.activity)
    projection.total = #snapshot.ships
    projection.status = (projection.total == 0) and "empty" or "ready"
    if view.selectedId then
        projection.selected = snapshot.byId[view.selectedId]
        projection.selectedGone = projection.selected == nil
    end
    projection.page = page(projection.rows, projection.selected, view.page)
    projection.marked = projectMarked(view, projection.rows, snapshot)
    return projection
end

_G.GT_FleetModel = FleetModel
return FleetModel
