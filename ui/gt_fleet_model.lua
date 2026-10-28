--[[
GalaxyTrader fleet screen - FleetModel
Pure projection of a FleetData session state plus view state into ordered rows and the
selected ship. Selection is held by ship identity, never by row index. No engine calls.

View intents (each returns true when the view changed; the caller then invalidates):
  select(view, shipId)        current ship for the detail pane
  setSearch(view, text)       ship name, ship id code or pilot name; plain, case-insensitive
  setSort(view, column)       "name" | "role" | "pilot"; the same column again flips direction
  setFilter(view, kind, v)    kind from FleetModel.FILTERS; nil clears it
  setGroup(view, groupBy)     "none" or a key of FleetModel.GROUPS
  setPage(view, number)       explicit list page (PAGE_SIZE ships each)
  setMarked(view, shipId, on) multi-selection; markAll(view, shipIds); clearMarked(view)
]]

local FleetModel = { PAGE_SIZE = 50 }

-- A view change (search, sort, filter, grouping) drops the explicit page so the list opens on
-- the page of the selected ship. listVersion counts list layout changes: a saved scroll
-- position only applies to the same version.
local function changed(view)
    view.page = nil
    view.listVersion = view.listVersion + 1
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
             groupBy = "none", page = nil, listVersion = 0, marked = {} }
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
-- active kind accepts it.
FleetModel.FILTERS = {
    role = function(row, value) return row.roleOrderId == value end,
    -- Only a known pilot below the first bonus tier of a known class. A research block (qualified), an
    -- unknown pilot and an unknown class never match.
    unqualified = function(row) return row.qualification.state == "unqualified" end,
}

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

local function passesFilters(row, filters)
    for kind, value in pairs(filters) do
        if not FleetModel.FILTERS[kind](row, value) then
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
                         filters = filters, roles = {}, groupBy = view.groupBy,
                         qualification = { shown = false, unqualified = 0, research = 0, unknown = 0 } }
    local snapshot = state.snapshot
    if not snapshot then
        return projection
    end
    projection.qualification = qualificationSummary(snapshot, state.modifications)
    local needle = string.lower(view.search)
    for _, row in ipairs(snapshot.ships) do
        if matchesSearch(row, needle) and passesFilters(row, view.filters) then
            projection.rows[#projection.rows + 1] = row
        end
    end
    table.sort(projection.rows, comparator(view.sort))
    if view.groupBy ~= "none" then
        projection.groups, projection.rows = groupRows(projection.rows, view.groupBy, snapshot)
    end
    projection.roles = roleOptions(snapshot.ships, view.filters.role)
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
