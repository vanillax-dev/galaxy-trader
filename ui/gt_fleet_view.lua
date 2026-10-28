--[[
GalaxyTrader fleet screen - FleetView
Renders a FleetModel projection into a MapMenu info frame with the shared GT_UI helpers:
title band (title, live status line, notices, Refresh) on top, then the controls band
(grouping, role filter, search, pager, multi-selection), selected-ship detail pinned at the
bottom, ship list as the scroll viewport between them. The list is the frame's first table so
MapMenu binds it as menu.infoTable. No data access, eligibility or mutation here; controls only
report FleetModel intents through ctx.onIntent.

List rows carry rowdata { ROW_TAG, shipId }; column LIST_COLS is the multi-selection check box.
Group header rows carry no rowdata and are not selectable.
]]

local FleetView = { ROW_TAG = "gt_fleet_ship" }

local PAGE = 77000
local TXT = {
    title = 8000, shipId = 8100, pilot = 8101, ship = 8102, location = 8108, refresh = 8200,
    role = 8602, subordinate = 8603, loading = 8604, empty = 8605, malformed = 8606,
    unsupported = 8607, selectHint = 8610, noPilot = 8613, notRegistered = 8614,
    commander = 8615, shipGone = 8616, actions = 8704,
    groupNone = 8680, groupCommander = 8681, groupHomeStation = 8682, groupHomeSector = 8683,
    groupRole = 8684, independent = 8685, noHomeStation = 8686, noHomeSector = 8687,
    groupTotal = 8688, allRoles = 8689, searchHint = 8690, matching = 8691, previous = 8692, next = 8693,
    noMatch = 8694, markedCount = 8695, markedGone = 8696, markAll = 8697, clearMarked = 8698, markColumn = 8699,
    -- ticket 04 qualification (ids 8740-8753; "Status" and "Unknown" reuse the existing 8103 and 8629).
    qualification = 8740, shipClass = 8741, pilotLevel = 8742, requiredLevel = 8743, qualified = 8744,
    unqualified = 8745, status = 8103, researchNeeded = 8747, researchTier = 8748, unknownPilot = 8749,
    unknownClass = 8750, onlyUnqualified = 8751, showAll = 8752, qualSummary = 8753,
    -- ticket 05 detail section. Training and the home labels reuse existing texts (30010 Home Station,
    -- 31011 Home Sector); the home values are the ticket 03 row fields.
    activity = 8617, destination = 8618, cargo = 8619, home = 31011, homeStation = 30010, buy = 8630, sell = 8631,
    showOnMap = 8632, openOrders = 8633, unknown = 8629,
    -- ticket 06 attention view and activity filter (ids 8790-8806; "Unqualified" reuses 8745, "Show all ships" 8752).
    attention = 8790, attentionCount = 8791, allActivities = 8792, lasting = 8803, lastingAtLeast = 8804,
    noDuration = 8805, staleReason = 8806,
    -- ticket 08 bulk edit (ids 8760-8786; "Close" reuses 8205, "Unknown" 8629).
    editRange = 8760, editScope = 8761, keep = 8762, current = 8763, mixed = 8764, previewSummary = 8765,
    apply = 8766, cancel = 8767, close = 8205, changeLine = 8768, now = 8769, afterQueued = 8770,
    appliedSummary = 8784, autoRange = 8785,
    -- ticket 09 (ids 8820-8823; yes/no reuse the native order editor's 1001/2617 and 1001/2618).
    editNotifications = 8820, editTrading = 8821, mixedYesNo = 8822,
}
-- Bulk edit buttons in the controls band: setting id of GT_FleetBulkEdit.SETTINGS, button text, column.
local EDIT_BUTTONS = {
    { setting = "notifications", text = TXT.editNotifications, col = 2 },
    { setting = "trading", text = TXT.editTrading, col = 3 },
    { setting = "range", text = TXT.editRange, col = 4 },
}
local EDIT_STATUS = {
    change = 8771, same = 8772, skipped = 8773, applied = 8774, rejected = 8775, incompatible = 8776, unknown = 8629,
}
local ACTIVITY_TEXT = {
    working = 8621, waiting = 8622, searching = 8623, training = 8302, repair = 8625,
    resupply = 8626, retreat = 8627, exchange = 8628, unknown = 8629,
}
-- One text per GT_FleetModel.ATTENTION code.
local REASON_TEXT = {
    unqualified = 8745, training_funds = 8800, training_station = 8801, funds = 8794, no_trade = 8793,
    trade_rules = 8795, route_blocked = 8796, no_home = 8797, unreachable = 8798, cargo_unsellable = 8799,
    no_trade_unknown = 8802,
}
local ALL = "all"
local ALL_ACTIVITIES = "all_activities"
-- Ship, Role, Pilot, selection check box (always last). A qualification badge column (while qualification is
-- shown) and an attention column (while the Attention needed filter is on) precede the check box.
local LIST_COLS = 4
local GROUPINGS = {
    { id = "none", text = TXT.groupNone }, { id = "commander", text = TXT.groupCommander },
    { id = "homeStation", text = TXT.groupHomeStation }, { id = "homeSector", text = TXT.groupHomeSector },
    { id = "role", text = TXT.groupRole },
}
local NONE_GROUP = { commander = TXT.independent, homeStation = TXT.noHomeStation, homeSector = TXT.noHomeSector }

local function T(id)
    return GT_UI.safeReadText(PAGE, id)
end

local function format1(id, value)
    return (string.gsub(T(id), "%%1", function() return value end))
end

--- Replaces %1..%9 in one pass, so values may contain "%" themselves.
local function formatN(id, ...)
    local values = { ... }
    return (string.gsub(T(id), "%%(%d)", function(n) return tostring(values[tonumber(n)]) end))
end

local function roleText(row)
    local role = row.roleName or row.roleOrderId
    return row.isSubordinate and format1(TXT.subordinate, role) or role
end

local function pilotText(row)
    if row.pilotName then
        return row.pilotName
    end
    return row.pilotId and "?" or T(TXT.noPilot)
end

local function shipLabel(name, idcode)
    return idcode and (name .. " (" .. idcode .. ")") or name
end

-- Qualification badge of a list row (only while qualification is shown). Qualified ships carry none.
-- Facts come from the snapshot row; the view holds no thresholds.
local function badgeCell(row)
    local q = row.qualification
    if q.state == "unqualified" then
        return { text = T(TXT.unqualified), color = GT_UI.COLORS.textWarning }
    elseif q.state == "qualified" then
        return q.researchTier > 0 and T(TXT.researchNeeded) or ""
    end
    return "?"
end

-- Attention texts: reason, and how long it has lasted up to the snapshot (unknown when no start was recorded).
local function reasonText(reason)
    return T(REASON_TEXT[reason.code])
end

local function durationText(reason)
    if not reason.duration then
        return T(TXT.noDuration)
    end
    return format1(reason.sinceExact and TXT.lasting or TXT.lastingAtLeast, ConvertTimeString(reason.duration, "%h:%M:%S"))
end

-- Number of list columns: the badge column exists only while qualification is shown, the attention
-- column only while the Attention needed filter is on.
local function listColumns(projection)
    local cols = LIST_COLS
    if projection.qualification.shown then
        cols = cols + 1
    end
    if projection.filters.attention then
        cols = cols + 1
    end
    return cols
end

-- Width percents of every column but the check box.
local function listPercents(projection)
    local badge, attention = projection.qualification.shown, projection.filters.attention
    if badge and attention then
        return { 24, 15, 14, 12, 25 }
    elseif badge then
        return { 34, 22, 20, 14 }
    elseif attention then
        return { 28, 18, 16, 28 }
    end
    return { 40, 26, 24 }
end

-- Non-selectable group header inside the scroll list (not fixed: fixed rows pin to the top).
local function addGroupRow(list, group, groupBy, cols)
    local name
    if group.key == nil then
        name = T(NONE_GROUP[groupBy])
    else
        name = shipLabel(group.name or "?", group.idcode)
    end
    local row = list:addRow(nil, { bgColor = GT_UI.COLORS.headerBg })
    row[1]:setColSpan(cols):createText(formatN(TXT.groupTotal, name, group.count),
                                       { font = Helper.standardFontBold })
end

local function addListRows(list, projection, intent)
    local cols = listColumns(projection)
    local badge = projection.qualification.shown
    local function sortable(textId, column)
        return { text = T(textId), sortColumn = column, currentSort = projection.sort,
                 onSort = function() intent("setSort", column) end }
    end
    local headers
    if projection.status == "ready" then
        headers = { sortable(TXT.ship, "name"), sortable(TXT.role, "role"), sortable(TXT.pilot, "pilot") }
    else
        headers = { T(TXT.ship), T(TXT.role), T(TXT.pilot) }
    end
    if badge then
        headers[#headers + 1] = T(TXT.qualification)
    end
    local attention = projection.filters.attention and projection.attention.byId
    if attention then
        headers[#headers + 1] = T(TXT.attention)
    end
    headers[#headers + 1] = T(TXT.markColumn)
    GT_UI.addHeaderRow(list, headers)
    local message
    if projection.status == "loading" then
        message = T(TXT.loading)
    elseif projection.status == "error" then
        message = T(projection.error == "unsupported" and TXT.unsupported or TXT.malformed)
    elseif projection.status == "empty" then
        message = T(TXT.empty)
    elseif #projection.rows == 0 then
        message = T(TXT.noMatch)
    end
    if message then
        GT_UI.addEmptyRow(list, message, cols)
        return nil
    end
    local page = projection.page
    local groupAt = {}
    for _, group in ipairs(projection.groups or {}) do
        groupAt[group.first] = group
        if group.first < page.first and group.first + group.count > page.first then
            groupAt[page.first] = group
        end
    end
    local selectedIndex
    for i = page.first, page.last do
        local row = projection.rows[i]
        if groupAt[i] then
            addGroupRow(list, groupAt[i], projection.groupBy, cols)
        end
        local cells = { shipLabel(row.name, row.idcode), roleText(row), pilotText(row) }
        if badge then
            cells[#cells + 1] = badgeCell(row)
        end
        if attention then
            local main = attention[row.id].reasons[1]
            cells[#cells + 1] = reasonText(main) .. " - " .. durationText(main)
        end
        local added = GT_UI.addDataRow(list, cells, { rowData = { FleetView.ROW_TAG, row.id } })
        local shipId = row.id
        added[cols]:createCheckBox(projection.marked.ids[shipId] == true,
                                   { width = GT_UI.DEFAULTS.rowHeight, height = GT_UI.DEFAULTS.rowHeight })
        added[cols].handlers.onClick = function(_, checked) intent("setMarked", shipId, checked) end
        if projection.selected == row then
            selectedIndex = added.index
        end
    end
    return selectedIndex
end

-- Detail value texts. A field the snapshot did not observe reads as unknown, never as idle,
-- empty or healthy.
local function unknownText()
    return T(TXT.unknown)
end

local function activityText(row)
    return T(ACTIVITY_TEXT[row.activity])
end

local function destinationText(row)
    if not row.destinationName then
        return unknownText()
    end
    local where = row.destinationSector and (row.destinationName .. ", " .. row.destinationSector) or row.destinationName
    if row.destinationLeg == "buy" then
        return format1(TXT.buy, where)
    elseif row.destinationLeg == "sell" then
        return format1(TXT.sell, where)
    end
    return where
end

local function number(n)
    return ConvertIntegerString(math.floor(n + 0.5), true, 0, true)
end

local function cargoText(row)
    if not row.cargoCapacity then
        return unknownText()
    end
    local text = number(row.cargoUsed) .. " / " .. number(row.cargoCapacity)
    local wares = {}
    for i, ware in ipairs(row.cargoWares) do
        wares[i] = ware.name .. " x" .. number(ware.count)
    end
    if #wares > 0 then
        text = text .. " - " .. table.concat(wares, ", ")
    end
    return text
end

-- Information section of the detail pane (ticket 05).
local function addInfoRows(detail, row)
    local function line(labelId, value)
        GT_UI.addDataRow(detail, { T(labelId), { text = value, wordwrap = true } }, { selectable = false })
    end
    line(TXT.ship, row.name)
    line(TXT.shipId, row.idcode)
    line(TXT.role, roleText(row))
    if row.isSubordinate then
        line(TXT.commander, row.commanderName or unknownText())
    end
    line(TXT.activity, activityText(row))
    line(TXT.destination, destinationText(row))
    line(TXT.cargo, cargoText(row))
    local pilot = row.pilotName or (row.pilotId and unknownText() or T(TXT.noPilot))
    if row.pilotId and not row.pilotKnown then
        line(TXT.pilot, pilot .. " (" .. T(TXT.notRegistered) .. ")")
    else
        line(TXT.pilot, pilot)
    end
    if row.homeStationName then
        line(TXT.homeStation, row.homeStationName)
    end
    line(TXT.home, row.homeSectorName or unknownText())
    line(TXT.location, row.sector or unknownText())
end

-- Native navigation (ticket 05). Both buttons only ask the host to jump; the view never calls the engine.
local function addNavigationRows(detail, row, ctx)
    local function button(label, handler)
        GT_UI.createButton(detail:addRow(true, { fixed = true })[2], label, {
            onClick = function() handler(row.id) end,
        })
    end
    button(T(TXT.showOnMap), ctx.onShowMap)
    button(T(TXT.openOrders), ctx.onOpenOrders)
end

-- Information and navigation sections of the detail pane. The gameplay action buttons (ticket 07)
-- are a separate section, addActionRows below, so the two do not share code.
local function addDetailRows(detail, projection, ctx)
    local row = projection.selected
    if not row then
        if projection.selectedGone then
            GT_UI.addCaptionRow(detail, T(TXT.shipGone), { colSpan = 2 })
        elseif projection.status == "ready" then
            GT_UI.addCaptionRow(detail, T(TXT.selectHint), { colSpan = 2 })
        end
        return
    end
    addInfoRows(detail, row)
    addNavigationRows(detail, row, ctx)
end

-- Qualification section of the detail pane (its own section, only while qualification is shown).
-- Every fact is the snapshot's: state, class and levels come from the shared MD read, so unknown
-- pilot / unknown class are reported as unknown and never as qualified or unqualified. No penalty
-- or installed-effect line exists: the snapshot carries no authoritative data for them.
local function addQualificationRows(detail, projection)
    local row = projection.selected
    if not row or not projection.qualification.shown then
        return
    end
    local q = row.qualification
    GT_UI.addDataRow(detail, { { text = T(TXT.qualification), colSpan = 2, halign = "center" } },
        { selectable = false, bgColor = GT_UI.COLORS.headerBg })
    local function line(labelId, value)
        GT_UI.addDataRow(detail, { T(labelId), value }, { selectable = false })
    end
    local function note(text)
        GT_UI.addDataRow(detail, { { text = text, colSpan = 2, wordwrap = true, color = Color["text_inactive"] } },
            { selectable = false })
    end
    local status = T(TXT.unknown)
    if q.state == "unqualified" then
        status = T(TXT.unqualified)
    elseif q.state == "qualified" then
        status = q.researchTier > 0 and T(TXT.researchNeeded) or T(TXT.qualified)
    end
    line(TXT.status, status)
    if q.class then
        line(TXT.shipClass, string.upper(q.class))
    end
    if q.pilotLevel then
        line(TXT.pilotLevel, tostring(q.pilotLevel))
    end
    if q.requiredLevel then
        line(TXT.requiredLevel, tostring(q.requiredLevel))
    end
    if q.state == "unknown_pilot" then
        note(T(TXT.unknownPilot))
    elseif q.state == "unknown_class" then
        note(T(TXT.unknownClass))
    elseif q.state == "qualified" and q.researchTier > 0 then
        note(format1(TXT.researchTier, tostring(q.researchTier)))
    end
end

-- Search, grouping, filter, paging and multi-selection controls (only with an accepted snapshot).
local function dropdownOption(id, text)
    return { id = id, text = text, icon = "", displayremoveoption = false }
end

local function addControlRows(controls, projection, intent, ctx)
    local row = controls:addRow(true, { fixed = true })
    local groupings = {}
    for _, g in ipairs(GROUPINGS) do
        groupings[#groupings + 1] = dropdownOption(g.id, T(g.text))
    end
    row[1]:createDropDown(groupings, { startOption = projection.groupBy, height = GT_UI.DEFAULTS.rowHeight })
    row[1].handlers.onDropDownConfirmed = function(_, id) intent("setGroup", id) end
    local roles = { dropdownOption(ALL, T(TXT.allRoles)) }
    for _, role in ipairs(projection.roles) do
        roles[#roles + 1] = dropdownOption(role.id, formatN(TXT.groupTotal, role.name, role.count))
    end
    row[2]:createDropDown(roles, { startOption = projection.filters.role or ALL, height = GT_UI.DEFAULTS.rowHeight })
    row[2].handlers.onDropDownConfirmed = function(_, id)
        intent("setFilter", "role", id ~= ALL and id or nil)
    end
    row[3]:createEditBox({ description = T(TXT.searchHint), defaultText = T(TXT.searchHint),
                           height = GT_UI.DEFAULTS.rowHeight })
        :setText(projection.search, { halign = "left" })
    row[3].handlers.onEditBoxActivated = function() ctx.onEditing(true) end
    row[3].handlers.onEditBoxDeactivated = function(_, text)
        ctx.onEditing(false)
        intent("setSearch", text)
    end
    GT_UI.createButton(row[4], "X", { onClick = function() intent("setSearch", "") end })

    local page = projection.page
    row = controls:addRow(true, { fixed = true })
    row[1]:setColSpan(2):createText(formatN(TXT.matching, #projection.rows, projection.total, page.number, page.count))
    GT_UI.createButton(row[3], T(TXT.previous), { active = page.number > 1,
                       onClick = function() intent("setPage", page.number - 1) end })
    GT_UI.createButton(row[4], T(TXT.next), { active = page.number < page.count,
                       onClick = function() intent("setPage", page.number + 1) end })

    local marked = projection.marked
    row = controls:addRow(true, { fixed = true })
    row[1]:setColSpan(2):createText(formatN(TXT.markedCount, marked.shown + marked.hidden, marked.hidden))
    local matching = {}
    for i, r in ipairs(projection.rows) do
        matching[i] = r.id
    end
    GT_UI.createButton(row[3], T(TXT.markAll), { onClick = function() intent("markAll", matching) end })
    GT_UI.createButton(row[4], T(TXT.clearMarked), { active = next(marked.ids) ~= nil or marked.gone > 0,
                       onClick = function() intent("clearMarked") end })
    if marked.gone > 0 then
        row = controls:addRow(nil, { fixed = true })
        row[1]:setColSpan(4):createText(formatN(TXT.markedGone, marked.gone), { color = GT_UI.COLORS.textWarning })
    end
    row = controls:addRow(true, { fixed = true })
    local canEdit = #marked.rows > 0 and ctx.edit() == nil
    for _, button in ipairs(EDIT_BUTTONS) do
        local setting = button.setting
        GT_UI.createButton(row[button.col], T(button.text), { active = canEdit,
                           onClick = function() ctx.onEdit("open", setting, marked) end })
    end

    -- Qualification summary and the Unqualified filter toggle (only while qualification is shown).
    local qualification = projection.qualification
    if qualification.shown then
        row = controls:addRow(true, { fixed = true })
        row[1]:setColSpan(3):createText(formatN(TXT.qualSummary, qualification.unqualified, qualification.research,
                                                qualification.unknown), { wordwrap = true })
        local active = projection.filters.unqualified == true
        GT_UI.createButton(row[4], T(active and TXT.showAll or TXT.onlyUnqualified), {
            onClick = function() intent("setFilter", "unqualified", (not active) or nil) end })
    end
end

-- Actions section: below the information rows. One button per action; the reason an action is not
-- available (or the state of its request) is the text next to it. Availability comes from ctx.actions.
local function actionNote(item)
    if not item.note then
        return ""
    end
    if item.noteArg then
        return format1(item.note, T(item.noteArg))
    end
    return T(item.note)
end

local function addActionButton(detail, row, item, ctx)
    local line = detail:addRow(true, {})
    GT_UI.createButton(line[1], T(item.label), {
        active = item.state == "available",
        onClick = function() ctx.onAction(row.id, item.id) end,
    })
    local note = actionNote(item)
    if note ~= "" then
        line[2]:createText(note, { wordwrap = true, color = Color["text_inactive"] })
    end
end

local function addActionRows(detail, projection, ctx)
    local row = projection.selected
    if not row then
        return
    end
    GT_UI.addDataRow(detail, { { text = T(TXT.actions), colSpan = 2, halign = "center" } },
        { selectable = false, bgColor = GT_UI.COLORS.headerBg })
    for _, item in ipairs(ctx.actions(row)) do
        addActionButton(detail, row, item, ctx)
    end
end

-- Attention section of the detail pane (ticket 06), only for a ship with an attention entry: each recorded
-- reason with its duration (a stale one says so), then the actions relevant to these reasons with the same
-- availability, notes and request handling as the actions band.
local function addAttentionRows(detail, projection, ctx)
    local row = projection.selected
    local entry = row and projection.attention.byId[row.id]
    if not entry then
        return
    end
    GT_UI.addDataRow(detail, { { text = T(TXT.attention), colSpan = 2, halign = "center" } },
        { selectable = false, bgColor = GT_UI.COLORS.headerBg })
    for _, reason in ipairs(entry.reasons) do
        GT_UI.addDataRow(detail, { { text = reasonText(reason), wordwrap = true, color = GT_UI.COLORS.textWarning },
                                   durationText(reason) }, { selectable = false })
        if reason.stale then
            GT_UI.addDataRow(detail, { { text = T(TXT.staleReason), colSpan = 2, wordwrap = true,
                                         color = Color["text_inactive"] } }, { selectable = false })
        end
    end
    for _, item in ipairs(ctx.actions(row)) do
        if entry.actions[item.id] then
            addActionButton(detail, row, item, ctx)
        end
    end
end

-- Activity filter and the Attention needed toggle (one controls row, only with an accepted snapshot).
local function addAttentionControls(controls, projection, intent)
    local row = controls:addRow(true, { fixed = true })
    local options = { dropdownOption(ALL_ACTIVITIES, T(TXT.allActivities)) }
    for _, activity in ipairs(projection.activities) do
        options[#options + 1] = dropdownOption(activity.id, formatN(TXT.groupTotal, T(ACTIVITY_TEXT[activity.id]), activity.count))
    end
    row[1]:createDropDown(options, { startOption = projection.filters.activity or ALL_ACTIVITIES,
                                     height = GT_UI.DEFAULTS.rowHeight })
    row[1].handlers.onDropDownConfirmed = function(_, id)
        intent("setFilter", "activity", id ~= ALL_ACTIVITIES and id or nil)
    end
    row[2]:setColSpan(2):createText(format1(TXT.attentionCount, projection.attention.count))
    local active = projection.filters.attention == true
    GT_UI.createButton(row[4], T(active and TXT.showAll or TXT.attention), {
        onClick = function() intent("setFilter", "attention", (not active) or nil) end })
end

-- Bulk edit section (ticket 08): replaces the detail pane while an edit is open. Shows the scope,
-- one value choice per field with the current values (mixed when they differ), what Apply would do
-- to each ship, then the per-ship outcome after Apply. Plan facts come from ctx.edit().
local function valueText(scale, value)
    if scale.type == "bool" then
        return GT_UI.safeReadText(1001, value and 2617 or 2618)
    end
    return tostring(value)
end

-- Current values of the compatible ships: one value, or mixed (range for numbers, counts for bool).
local function currentText(field)
    local current = field.current
    if current.count == 0 then
        return "-"
    end
    if field.scale.type == "bool" then
        if current.yes == 0 or current.yes == current.count then
            return valueText(field.scale, current.yes > 0)
        end
        return formatN(TXT.mixedYesNo, current.yes, current.count - current.yes)
    end
    return current.low == current.high and tostring(current.low) or formatN(TXT.mixed, current.low, current.high)
end

local function valueOptions(field)
    local options = { dropdownOption("keep", T(TXT.keep)) }
    if field.scale.type == "bool" then
        options[2] = dropdownOption("true", valueText(field.scale, true))
        options[3] = dropdownOption("false", valueText(field.scale, false))
    elseif field.max then
        for value = field.scale.min, field.max, field.scale.step do
            options[#options + 1] = dropdownOption(tostring(value), tostring(value))
        end
    end
    return options
end

local function chosenValue(field, id)
    if id == "keep" then
        return nil
    end
    if field.scale.type == "bool" then
        return id == "true"
    end
    return tonumber(id)
end

local function editShipText(ship)
    if ship.status == "change" then
        local parts = {}
        for i, change in ipairs(ship.changes) do
            local scale = change.field.scale
            parts[i] = formatN(TXT.changeLine, GT_UI.safeReadText(change.field.page, change.field.text),
                               valueText(scale, change.from), valueText(scale, change.to))
        end
        local text = table.concat(parts, "; ") .. " - "
            .. (ship.queued > 0 and format1(TXT.afterQueued, ship.queued) or T(TXT.now))
        if ship.autoRange then
            text = text .. " - " .. T(TXT.autoRange)
        end
        return text
    end
    if not ship.reason then
        return ""
    end
    return format1(ship.reason, ship.arg ~= nil and tostring(ship.arg) or "")
end

local function addEditRows(detail, edit, ctx)
    local function text(value, options)
        options = options or {}
        local row = detail:addRow(nil, { bgColor = options.bgColor })
        row[1]:setColSpan(2):createText(value, { wordwrap = true, halign = options.halign,
                                                 color = options.color })
    end
    text(T(edit.setting.label), { halign = "center", bgColor = GT_UI.COLORS.headerBg })
    text(formatN(TXT.editScope, edit.total, edit.hidden, edit.gone))
    for _, field in ipairs(edit.fields) do
        local row = detail:addRow(true, {})
        row[1]:createText(GT_UI.safeReadText(field.page, field.text) .. " - " .. format1(TXT.current, currentText(field)),
                          { wordwrap = true })
        local chosen = field.value ~= nil
        if edit.state == "preview" then
            row[2]:createDropDown(valueOptions(field), { startOption = chosen and tostring(field.value) or "keep",
                                                         height = GT_UI.DEFAULTS.rowHeight })
            row[2].handlers.onDropDownConfirmed = function(_, id)
                ctx.onEdit("value", field.param, chosenValue(field, id))
            end
        else
            row[2]:createText(chosen and valueText(field.scale, field.value) or T(TXT.keep))
        end
    end
    local c = edit.counts
    if edit.state == "preview" then
        text(formatN(TXT.previewSummary, c.change or 0, c.same or 0, c.incompatible or 0, c.skipped or 0, c.rejected or 0))
        local row = detail:addRow(true, { fixed = true })
        local id = edit.id
        GT_UI.createButton(row[1], T(TXT.apply), { active = edit.canApply, onClick = function() ctx.onEdit("apply", id) end })
        GT_UI.createButton(row[2], T(TXT.cancel), { onClick = function() ctx.onEdit("close") end })
    else
        text(formatN(TXT.appliedSummary, c.applied or 0, c.skipped or 0, c.rejected or 0, c.unknown or 0))
        GT_UI.createButton(detail:addRow(true, { fixed = true })[1], T(TXT.close),
                           { onClick = function() ctx.onEdit("close") end })
    end
    for _, ship in ipairs(edit.ships) do
        local row = detail:addRow(nil, {})
        local warn = ship.status == "rejected" or ship.status == "unknown"
        row[1]:createText(shipLabel(ship.row.name, ship.row.idcode), { wordwrap = true })
        local status = T(EDIT_STATUS[ship.status])
        local detailText = editShipText(ship)
        row[2]:createText(detailText ~= "" and (status .. ": " .. detailText) or status,
                          { wordwrap = true, color = warn and GT_UI.COLORS.textWarning or nil })
    end
    if edit.pageCount > 1 then
        local row = detail:addRow(true, { fixed = true })
        GT_UI.createButton(row[1], T(TXT.previous), { active = edit.page > 1,
                           onClick = function() ctx.onEdit("page", edit.page - 1) end })
        GT_UI.createButton(row[2], T(TXT.next), { active = edit.page < edit.pageCount,
                           onClick = function() ctx.onEdit("page", edit.page + 1) end })
    end
end

--[[
ctx:
  width, height  info frame size
  status()       live status line text ("" when nothing to report); drawn every frame
  notices        player-visible capability notices (strings)
  onRefresh()    Refresh button handler
  onShowMap(shipId), onOpenOrders(shipId)  native navigation for the selected ship (ticket 05)
  onIntent(name, ...)  view intent; name is a FleetModel intent (setSearch, ...)
  actions(row)   FleetActions items for the selected ship (see GT_FleetActions.describe)
  onAction(shipId, actionId)  action button handler
  edit()         the open bulk edit (GT_FleetBulkEdit.editView) or nil
  onEdit(name, ...)  bulk edit intent: open(settingId, marked) | value(param, n|nil) | apply(planId)
                 | close() | page(n)
  topRow         list top row to restore, or nil
]]
function FleetView.render(frame, projection, ctx)
    local border = Helper.borderSize
    local innerWidth = ctx.width - 2 * border

    local list = GT_UI.createScrollTable(frame, listColumns(projection), { tabOrder = 2, x = border, width = innerWidth })
    GT_UI.setColPercents(list, listPercents(projection))

    local title = frame:addTable(1, { tabOrder = 1, x = border, y = border, width = innerWidth, reserveScrollBar = false })
    title:addRow(nil, { fixed = true })[1]:createText(T(TXT.title), Helper.headerRowCenteredProperties)
    title:addRow(nil, { fixed = true })[1]:createText(ctx.status, { wordwrap = true })
    for _, notice in ipairs(ctx.notices or {}) do
        GT_UI.addCaptionRow(title, notice, { color = GT_UI.COLORS.textWarning })
    end
    GT_UI.createButton(title:addRow(true, { fixed = true })[1], T(TXT.refresh), { onClick = ctx.onRefresh })

    local listTop = title.properties.y + title:getFullHeight() + border
    local controls
    if projection.status == "ready" then
        controls = frame:addTable(4, { tabOrder = 4, x = border, y = listTop, width = innerWidth, reserveScrollBar = false })
        GT_UI.setColPercents(controls, { 30, 30, 30 })
        addControlRows(controls, projection, ctx.onIntent, ctx)
        addAttentionControls(controls, projection, ctx.onIntent)
        listTop = listTop + controls:getFullHeight() + border
    end

    -- The detail table is created only when it gets rows: an empty table pinned to the frame bottom has no
    -- vertical space and the widget system skips it with an error.
    local edit = ctx.edit()
    local detail
    local listBottom = ctx.height
    if edit or projection.selected or projection.selectedGone or projection.status == "ready" then
        detail = GT_UI.createScrollTable(frame, 2, { tabOrder = 3, x = border, width = innerWidth })
        GT_UI.setColPercents(detail, { edit and 45 or 30 })
        local detailHeight
        if edit then
            addEditRows(detail, edit, ctx)
            detail.properties.maxVisibleHeight = math.floor(ctx.height / 2)
            detailHeight = math.min(detail:getFullHeight(), detail.properties.maxVisibleHeight)
        else
            addDetailRows(detail, projection, ctx)
            addQualificationRows(detail, projection)
            addAttentionRows(detail, projection, ctx)
            addActionRows(detail, projection, ctx)
            detailHeight = detail:getFullHeight()
        end
        detail.properties.y = ctx.height - detailHeight - border
        listBottom = detail.properties.y
    end

    list.properties.y = listTop
    local budget = listBottom - list.properties.y - border
    list.properties.maxVisibleHeight = math.max(budget, 4 * Helper.standardTextHeight)
    local selectedIndex = addListRows(list, projection, ctx.onIntent)
    if ctx.topRow then
        list:setTopRow(ctx.topRow)
    end
    if selectedIndex then
        list:setSelectedRow(selectedIndex)
    end

    title:addConnection(1, 2, true)
    if controls then
        controls:addConnection(2, 2)
    end
    list:addConnection(3, 2)
    if detail then
        detail:addConnection(4, 2)
    end
end

_G.GT_FleetView = FleetView
return FleetView
