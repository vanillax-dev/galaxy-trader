--[[
GalaxyTrader fleet screen - FleetView
Renders a FleetModel projection into a MapMenu info frame with the widgets and styling of the native
map panels (menu_map createObjectList, createInfoSubmenu, the logbook pager, menu_diplomacy sort headers):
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
    -- Pilots and Profit tabs (ids 8825-8838; column and empty texts reuse the former pilot overview's 81xx/83xx/84xx).
    tabFleet = 8825, tabPilots = 8826, tabProfit = 8358, rank = 8104, level = 8105, xp = 8106, lifetimeProfit = 8107,
    tradeCount = 8113, profit = 8358, noPilots = 8400, fleetSummary = 8831, profitByShip = 8832, profitByWare = 8833,
    averageProfit = 8834, ware = 8835, noProfit = 8836, gtShips = 8837, wareSince = 8838,
    -- Pilot exchange from the Pilots tab: marked count, the two planner buttons and their mouse-over texts.
    markedExchange = 8839, exchangeMarked = 8840, exchangeAll = 8841, exchangeMarkedHint = 8842, exchangeAllHint = 8843,
    -- Pilots tab qualification filter ("All Pilots" and "No pilots match filter" are the former overview's).
    allPilots = 8300, noPilotMatch = 8401, overqualified = 8844, fitHint = 8845,
}
local PILOT_STATUS = { active = 8827, paused = 8828, ejected = 8829, crew = 8830 }
-- Rank titles: global.$GT_Config.$XP.$TraderTitles index 1..6 is text 6000 + index.
local RANK_TEXT_BASE = 6000
local TABS = {
    { id = "fleet", text = TXT.tabFleet, icon = "mapst_ol_fleets" },
    { id = "pilots", text = TXT.tabPilots, icon = "pi_personnelmanagement" },
    { id = "profit", text = TXT.tabProfit, icon = "pi_statistics" },
}
-- Bulk edit buttons in the controls band: setting id of GT_FleetBulkEdit.SETTINGS, button text, column.
local EDIT_BUTTONS = {
    { setting = "notifications", text = TXT.editNotifications, col = 1 },
    { setting = "trading", text = TXT.editTrading, col = 2 },
    { setting = "range", text = TXT.editRange, col = 3 },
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

-- menu_map config.mapRowHeight / config.mapFontSize.
local ROW_HEIGHT = Helper.standardTextHeight
local FONT_SIZE = Helper.standardFontSize

-- A table as the native info panels build theirs: inset by the container offset, on the subsection
-- background, inside the shared frame border, with the map's row height and font size as defaults.
local function addPanelTable(frame, cols, ctx, props)
    props.x = Helper.standardContainerOffset
    props.width = ctx.width - 2 * Helper.standardContainerOffset
    props.backgroundID = "solid"
    props.backgroundColor = Color["container_subsection_background"]
    props.backgroundPadding = 0
    props.frameborder = ctx.frameborder
    local t = frame:addTable(cols, props)
    t:setDefaultCellProperties("text", { minRowHeight = ROW_HEIGHT, fontsize = FONT_SIZE })
    t:setDefaultCellProperties("button", { height = ROW_HEIGHT })
    t:setDefaultComplexCellProperties("button", "text", { fontsize = FONT_SIZE })
    return t
end

local function button(cell, text, onClick, active, mouseOverText)
    cell:createButton({ active = active, mouseOverText = mouseOverText }):setText(text, { halign = "center" })
    if active ~= false then
        cell.handlers.onClick = function() onClick() end
    end
end

-- Square icon button as in the native logbook pager.
local function iconButton(cell, icon, mouseOverText, onClick, active)
    local size = Helper.scaleY(ROW_HEIGHT)
    cell:createButton({ active = active, mouseOverText = mouseOverText, scaling = false, width = size, height = size,
                        cellBGColor = Color["row_background"] })
        :setIcon(icon, { width = size, height = size })
    if active ~= false then
        cell.handlers.onClick = function() onClick() end
    end
end

-- Section title row (menu_map createPropertySection).
local function addSectionRow(tbl, title, cols)
    tbl:addRow(false, Helper.headerRowProperties)[1]:setColSpan(cols):createText(title, Helper.headerRowCenteredProperties)
end

-- Explanatory note spanning the table: muted and wrapped on its own row.
local function addNoteRow(tbl, text, cols, color)
    tbl:addRow(false, {})[1]:setColSpan(cols):createText(text, { wordwrap = true, color = color or Color["text_inactive"] })
end

local function dropDown(cell, options, startOption, onConfirmed)
    cell:createDropDown(options, { height = ROW_HEIGHT, startOption = startOption }):setTextProperties({ fontsize = FONT_SIZE })
    cell.handlers.onDropDownConfirmed = function(_, id) onConfirmed(id) end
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
        return T(TXT.unqualified), Color["text_warning"]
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

-- Width percents of the text columns but the last one, which takes the rest; the check box column has a
-- fixed width.
local function listPercents(projection)
    local badge, attention = projection.qualification.shown, projection.filters.attention
    if badge and attention then
        return { 26, 16, 15, 12 }
    elseif badge then
        return { 38, 23, 22 }
    elseif attention then
        return { 30, 19, 18 }
    end
    return { 46, 28 }
end

-- Group header inside the scroll list, styled as a native property section title (not fixed: fixed rows
-- pin to the top).
local function addGroupRow(list, group, groupBy, cols)
    local name
    if group.key == nil then
        name = T(NONE_GROUP[groupBy])
    else
        name = shipLabel(group.name or "?", group.idcode)
    end
    addSectionRow(list, formatN(TXT.groupTotal, name, group.count), cols)
end

-- Column header as the native sortable headers (menu_diplomacy): a button, highlighted with a direction
-- arrow while it is the sort column.
local function addSortHeader(cell, text, column, sort, intent)
    local active = sort.column == column
    local btn = cell:createButton({ height = Helper.sortButtonHeight,
                                    bgColor = active and Color["row_background_selected"] or nil })
        :setText(text, { halign = "center" })
    if active then
        local arrow = Helper.scaleY(Helper.sortButtonHeight)
        btn:setIcon(sort.descending and "table_arrow_inv_up" or "table_arrow_inv_down",
                    { scaling = false, width = arrow, height = arrow, x = cell:getColSpanWidth() - arrow })
    end
    cell.handlers.onClick = function() intent("setSort", column) end
end

local function addHeaderText(cell, text, mouseOverText)
    cell:createText(text, { halign = "center", cellBGColor = Color["row_title_background"], mouseOverText = mouseOverText })
end

local function addListRows(list, projection, intent)
    local cols = listColumns(projection)
    local badge = projection.qualification.shown
    local ready = projection.status == "ready"
    local header = list:addRow(ready or nil, { fixed = true })
    local col = 0
    for _, h in ipairs({ { TXT.ship, "name" }, { TXT.role, "role" }, { TXT.pilot, "pilot" } }) do
        col = col + 1
        if ready then
            addSortHeader(header[col], T(h[1]), h[2], projection.sort, intent)
        else
            addHeaderText(header[col], T(h[1]))
        end
    end
    if badge then
        col = col + 1
        addHeaderText(header[col], T(TXT.qualification))
    end
    local attention = projection.filters.attention and projection.attention.byId
    if attention then
        col = col + 1
        addHeaderText(header[col], T(TXT.attention))
    end
    -- The check box column is one row height wide: its title is the mouse-over text.
    addHeaderText(header[cols], "", T(TXT.markColumn))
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
        list:addRow(false, { interactive = false })[1]:setColSpan(cols):createText(message, { halign = "center" })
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
        local added = list:addRow({ FleetView.ROW_TAG, row.id }, {})
        added[1]:createText(shipLabel(row.name, row.idcode), { x = Helper.standardTextOffsetx })
        added[2]:createText(roleText(row))
        added[3]:createText(pilotText(row))
        local col = 3
        if badge then
            col = col + 1
            local text, color = badgeCell(row)
            added[col]:createText(text, { color = color })
        end
        if attention then
            col = col + 1
            local main = attention[row.id].reasons[1]
            added[col]:createText(reasonText(main) .. " - " .. durationText(main), { color = Color["text_warning"] })
        end
        local shipId = row.id
        added[cols]:createCheckBox(projection.marked.ids[shipId] == true, { width = ROW_HEIGHT, height = ROW_HEIGHT })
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

-- Label / value row of the detail pane, laid out as the native object info rows (menu_map addInfoSubmenuRow).
local function addInfoLine(detail, label, value, color)
    local row = detail:addRow(false, {})
    row[1]:createText(label, { x = Helper.standardTextOffsetx + Helper.standardIndentStep })
    row[2]:createText(value, { halign = "right", wordwrap = true, color = color })
end

-- Information section of the detail pane (ticket 05).
local function addInfoRows(detail, row)
    local function line(labelId, value)
        addInfoLine(detail, T(labelId), value)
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
    local line = detail:addRow(true, {})
    button(line[1], T(TXT.showOnMap), function() ctx.onShowMap(row.id) end)
    button(line[2], T(TXT.openOrders), function() ctx.onOpenOrders(row.id) end)
end

-- Information and navigation sections of the detail pane. The gameplay action buttons (ticket 07)
-- are a separate section, addActionRows below, so the two do not share code.
local function addDetailRows(detail, projection, ctx)
    local row = projection.selected
    if not row then
        if projection.selectedGone then
            addNoteRow(detail, T(TXT.shipGone), 2)
        elseif projection.status == "ready" then
            addNoteRow(detail, T(TXT.selectHint), 2)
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
    addSectionRow(detail, T(TXT.qualification), 2)
    local function line(labelId, value)
        addInfoLine(detail, T(labelId), value)
    end
    local function note(text)
        addNoteRow(detail, text, 2)
    end
    local status, color = T(TXT.unknown), nil
    if q.state == "unqualified" then
        status, color = T(TXT.unqualified), Color["text_warning"]
    elseif q.state == "qualified" then
        status = q.researchTier > 0 and T(TXT.researchNeeded) or T(TXT.qualified)
    end
    addInfoLine(detail, T(TXT.status), status, color)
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

-- Controls grid: two wide columns, then the clear-search and pager icon columns around the page number
-- (the native logbook search / pager row). Wider controls span columns 3 to 8.
local CONTROL_COLS = 8
local ICON_COLS = { 3, 4, 5, 7, 8 }

local function setupControlColumns(controls)
    controls:setColWidthPercent(1, 30)
    controls:setColWidthPercent(2, 30)
    for _, col in ipairs(ICON_COLS) do
        controls:setColWidth(col, Helper.scaleY(ROW_HEIGHT), false)
    end
end

local function addFilterRow(controls, projection, intent)
    local row = controls:addRow(true, { fixed = true })
    local groupings = {}
    for _, g in ipairs(GROUPINGS) do
        groupings[#groupings + 1] = dropdownOption(g.id, T(g.text))
    end
    dropDown(row[1], groupings, projection.groupBy, function(id) intent("setGroup", id) end)
    local roles = { dropdownOption(ALL, T(TXT.allRoles)) }
    for _, role in ipairs(projection.roles) do
        roles[#roles + 1] = dropdownOption(role.id, formatN(TXT.groupTotal, role.name, role.count))
    end
    dropDown(row[2], roles, projection.filters.role or ALL, function(id)
        intent("setFilter", "role", id ~= ALL and id or nil)
    end)
    local activities = { dropdownOption(ALL_ACTIVITIES, T(TXT.allActivities)) }
    for _, activity in ipairs(projection.activities) do
        activities[#activities + 1] = dropdownOption(activity.id,
            formatN(TXT.groupTotal, T(ACTIVITY_TEXT[activity.id]), activity.count))
    end
    dropDown(row[3]:setColSpan(CONTROL_COLS - 2), activities, projection.filters.activity or ALL_ACTIVITIES, function(id)
        intent("setFilter", "activity", id ~= ALL_ACTIVITIES and id or nil)
    end)
end

local function addSearchRow(controls, projection, intent, ctx)
    local row = controls:addRow(true, { fixed = true })
    row[1]:setColSpan(2):createEditBox({ description = T(TXT.searchHint), defaultText = T(TXT.searchHint), height = ROW_HEIGHT })
        :setText(projection.search, { halign = "left", x = Helper.standardTextOffsetx })
    row[1].handlers.onEditBoxActivated = function() ctx.onEditing(true) end
    row[1].handlers.onEditBoxDeactivated = function(_, text)
        ctx.onEditing(false)
        intent("setSearch", text)
    end
    local size = Helper.scaleY(ROW_HEIGHT)
    row[3]:createButton({ scaling = false, width = size, height = size, cellBGColor = Color["row_background"] })
        :setText("X", { halign = "center", font = Helper.standardFontBold })
    row[3].handlers.onClick = function() intent("setSearch", "") end

    local page = projection.page
    local back, forward = page.number > 1, page.number < page.count
    iconButton(row[4], "widget_arrow_skip_left_01", nil, function() intent("setPage", 1) end, back)
    iconButton(row[5], "widget_arrow_left_01", T(TXT.previous), function() intent("setPage", page.number - 1) end, back)
    row[6]:createText(page.number .. " / " .. page.count, { halign = "center" })
    iconButton(row[7], "widget_arrow_right_01", T(TXT.next), function() intent("setPage", page.number + 1) end, forward)
    iconButton(row[8], "widget_arrow_skip_right_01", nil, function() intent("setPage", page.count) end, forward)
end

local function addControlRows(controls, projection, intent, ctx)
    addFilterRow(controls, projection, intent)
    addSearchRow(controls, projection, intent, ctx)
    local page = projection.page
    controls:addRow(false, { fixed = true })[1]:setColSpan(CONTROL_COLS)
        :createText(formatN(TXT.matching, #projection.rows, projection.total, page.number, page.count))

    local marked = projection.marked
    controls:addRow(false, { fixed = true })[1]:setColSpan(CONTROL_COLS)
        :createText(formatN(TXT.markedCount, marked.shown + marked.hidden, marked.hidden))
    if marked.gone > 0 then
        controls:addRow(false, { fixed = true })[1]:setColSpan(CONTROL_COLS)
            :createText(formatN(TXT.markedGone, marked.gone), { color = Color["text_warning"] })
    end
    local matching = {}
    for i, r in ipairs(projection.rows) do
        matching[i] = r.id
    end
    local row = controls:addRow(true, { fixed = true })
    button(row[1], T(TXT.markAll), function() intent("markAll", matching) end)
    button(row[2], T(TXT.clearMarked), function() intent("clearMarked") end, next(marked.ids) ~= nil or marked.gone > 0)
    row = controls:addRow(true, { fixed = true })
    local canEdit = #marked.rows > 0 and ctx.edit() == nil
    for _, edit in ipairs(EDIT_BUTTONS) do
        local setting = edit.setting
        local cell = edit.col == 3 and row[3]:setColSpan(CONTROL_COLS - 2) or row[edit.col]
        button(cell, T(edit.text), function() ctx.onEdit("open", setting, marked) end, canEdit)
    end

    -- Qualification summary and the Unqualified filter toggle (only while qualification is shown).
    local qualification = projection.qualification
    if qualification.shown then
        row = controls:addRow(true, { fixed = true })
        row[1]:setColSpan(2):createText(formatN(TXT.qualSummary, qualification.unqualified, qualification.research,
                                                qualification.unknown), { wordwrap = true })
        local active = projection.filters.unqualified == true
        button(row[3]:setColSpan(CONTROL_COLS - 2), T(active and TXT.showAll or TXT.onlyUnqualified),
               function() intent("setFilter", "unqualified", (not active) or nil) end)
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
    button(line[1], T(item.label), function() ctx.onAction(row.id, item.id) end, item.state == "available")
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
    addSectionRow(detail, T(TXT.actions), 2)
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
    addSectionRow(detail, T(TXT.attention), 2)
    for _, reason in ipairs(entry.reasons) do
        local line = detail:addRow(false, {})
        line[1]:createText(reasonText(reason), { x = Helper.standardTextOffsetx + Helper.standardIndentStep,
                                                 wordwrap = true, color = Color["text_warning"] })
        line[2]:createText(durationText(reason), { halign = "right" })
        if reason.stale then
            addNoteRow(detail, T(TXT.staleReason), 2)
        end
    end
    for _, item in ipairs(ctx.actions(row)) do
        if entry.actions[item.id] then
            addActionButton(detail, row, item, ctx)
        end
    end
end

-- Attention count and the Attention needed toggle (one controls row, only with an accepted snapshot; the
-- activity filter is in the filter row).
local function addAttentionControls(controls, projection, intent)
    local row = controls:addRow(true, { fixed = true })
    row[1]:setColSpan(2):createText(format1(TXT.attentionCount, projection.attention.count))
    local active = projection.filters.attention == true
    button(row[3]:setColSpan(CONTROL_COLS - 2), T(active and TXT.showAll or TXT.attention),
           function() intent("setFilter", "attention", (not active) or nil) end)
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
    local function text(value)
        detail:addRow(false, {})[1]:setColSpan(2):createText(value, { wordwrap = true })
    end
    local indent = Helper.standardTextOffsetx + Helper.standardIndentStep
    addSectionRow(detail, T(edit.setting.label), 2)
    text(formatN(TXT.editScope, edit.total, edit.hidden, edit.gone))
    for _, field in ipairs(edit.fields) do
        local row = detail:addRow(true, {})
        row[1]:createText(GT_UI.safeReadText(field.page, field.text) .. " - " .. format1(TXT.current, currentText(field)),
                          { x = indent, wordwrap = true })
        local chosen = field.value ~= nil
        if edit.state == "preview" then
            dropDown(row[2], valueOptions(field), chosen and tostring(field.value) or "keep", function(id)
                ctx.onEdit("value", field.param, chosenValue(field, id))
            end)
        else
            row[2]:createText(chosen and valueText(field.scale, field.value) or T(TXT.keep), { halign = "right" })
        end
    end
    local c = edit.counts
    if edit.state == "preview" then
        text(formatN(TXT.previewSummary, c.change or 0, c.same or 0, c.incompatible or 0, c.skipped or 0, c.rejected or 0))
        local row = detail:addRow(true, { fixed = true })
        local id = edit.id
        button(row[1], T(TXT.apply), function() ctx.onEdit("apply", id) end, edit.canApply)
        button(row[2], T(TXT.cancel), function() ctx.onEdit("close") end)
    else
        text(formatN(TXT.appliedSummary, c.applied or 0, c.skipped or 0, c.rejected or 0, c.unknown or 0))
        button(detail:addRow(true, { fixed = true })[1], T(TXT.close), function() ctx.onEdit("close") end)
    end
    for _, ship in ipairs(edit.ships) do
        local row = detail:addRow(false, {})
        local warn = ship.status == "rejected" or ship.status == "unknown"
        row[1]:createText(shipLabel(ship.row.name, ship.row.idcode), { x = indent, wordwrap = true })
        local status = T(EDIT_STATUS[ship.status])
        local detailText = editShipText(ship)
        row[2]:createText(detailText ~= "" and (status .. ": " .. detailText) or status,
                          { wordwrap = true, color = warn and Color["text_warning"] or nil })
    end
    if edit.pageCount > 1 then
        local row = detail:addRow(true, { fixed = true })
        button(row[1], T(TXT.previous), function() ctx.onEdit("page", edit.page - 1) end, edit.page > 1)
        button(row[2], T(TXT.next), function() ctx.onEdit("page", edit.page + 1) end, edit.page < edit.pageCount)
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
  frameborder    id of the panel frame border the tables attach to
  iconSize       tab button size (the native sidebar width)
  tab            "fleet" | "pilots" | "profit"; onTab(tab) switches
  pilots, profit GT_FleetOverview projections of the Pilots and Profit tabs; onPilotSort(column),
                 onProfitSort(ranking, column)
  onPilotMark(pilotId, on), onPilotClear()  pilot exchange marks; onPilotFilter(fit | nil) qualification filter
  onPilotExchange(shipIds | nil)  pilot exchange planner for the marked pilots' ships, or every GT ship (nil)
]]

-- Title, tab row and active tab name as the native property panel draws them (menu_map createPropertyOwned),
-- then the live status line with Refresh and the notices. Shared by every tab.
local TITLE_COLS = #TABS + 2

local function addTitleTable(frame, ctx)
    local gap = Helper.standardContainerOffset
    local title = addPanelTable(frame, TITLE_COLS, ctx, { tabOrder = 1, y = gap, reserveScrollBar = false })
    for i = 1, #TABS do
        title:setColWidth(i, ctx.iconSize, false)
    end
    title:setColWidthPercent(TITLE_COLS, 25)
    title:addRow(false, { fixed = true, bgColor = Color["frame_background_black"], borderBelow = false })[1]
        :setColSpan(TITLE_COLS):createText(T(TXT.title), Helper.tabTitleTextProperties)
    local row = title:addRow(true, { fixed = true, bgColor = Color["frame_background_black"], borderBelow = false })
    local activeName, activeCol
    for i, tab in ipairs(TABS) do
        local active = tab.id == ctx.tab
        if active then
            activeName, activeCol = T(tab.text), i
        end
        row[i]:createButton({ width = ctx.iconSize, height = ctx.iconSize, scaling = false, y = gap, mouseOverText = T(tab.text),
                              bgColor = active and Color["row_background_selected"] or Color["row_title_background"] })
            :setIcon(tab.icon)
        row[i].handlers.onClick = function() ctx.onTab(tab.id) end
    end
    row[#TABS + 1]:setColSpan(TITLE_COLS - #TABS):createText(" ", { minRowHeight = ctx.iconSize + 2 * gap, scaling = false })
    -- The widget cursor highlights the selected cell: keep it on the active tab, as the native tab rows do
    -- (menu_map createPropertyOwned tabtable:setSelectedRow / setSelectedCol); otherwise it stays on column 1.
    title:setSelectedRow(row.index)
    title:setSelectedCol(activeCol)
    title:addRow(false, { fixed = true, borderBelow = false })[1]:setColSpan(TITLE_COLS)
        :createText(activeName, Helper.subTabTitleTextProperties)
    row = title:addRow(true, { fixed = true })
    row[1]:setColSpan(TITLE_COLS - 1):createText(ctx.status, { wordwrap = true })
    button(row[TITLE_COLS], T(TXT.refresh), ctx.onRefresh)
    for _, notice in ipairs(ctx.notices or {}) do
        addNoteRow(title, notice, TITLE_COLS, Color["text_warning"])
    end
    return title
end

local function credits(n)
    return ConvertIntegerString(n, true, 0, true) .. " " .. ReadText(1001, 101)
end

local function profitColor(n)
    return n < 0 and Color["text_negative"] or nil
end

-- The one scroll list of the Pilots and Profit tabs, below the title table (and the tab's controls, when
-- addControls(controls) is given) and filling the frame.
local function addTabList(frame, ctx, cols, addControls)
    local gap = Helper.standardContainerOffset
    local list = addPanelTable(frame, cols, ctx, { tabOrder = 2 })
    local title = addTitleTable(frame, ctx)
    local top = title.properties.y + title:getFullHeight() + gap
    title:addConnection(1, 2, true)
    if addControls then
        local controls = addPanelTable(frame, 3, ctx, { tabOrder = 3, y = top, reserveScrollBar = false })
        addControls(controls)
        top = top + controls:getFullHeight() + gap
        controls:addConnection(2, 2)
    end
    list.properties.y = top
    list.properties.maxVisibleHeight = math.max(ctx.height - top - gap, 4 * ROW_HEIGHT)
    list:addConnection(addControls and 3 or 2, 2)
    return list
end

local function addMessageRow(list, text, cols)
    list:addRow(false, { interactive = false })[1]:setColSpan(cols):createText(text, { halign = "center" })
end

-- Loading / rejected snapshot texts shared by the tabs, nil once a snapshot is accepted.
local function snapshotMessage(projection)
    if projection.status == "loading" then
        return T(TXT.loading)
    elseif projection.status == "error" then
        return T(projection.error == "unsupported" and TXT.unsupported or TXT.malformed)
    end
end

-- Pilots tab: every registered GT pilot, also those without a ship. Unknown registry facts read "?". A pilot
-- with a ship can be marked (last column) for the pilot exchange planner; pilots without one cannot swap seats.
local PILOT_COLS = 8

local function pilotStatusText(pilot)
    if pilot.trainingState == "training_in_progress" then
        return T(ACTIVITY_TEXT.training)
    end
    return PILOT_STATUS[pilot.status] and T(PILOT_STATUS[pilot.status]) or T(TXT.unknown)
end

-- Marked count, then the pilot exchange planner for the marked pilots' ships or for every GT ship.
local function addPilotControls(controls, projection, ctx)
    local marked = projection.marked
    local count = marked and #marked.ships or 0
    controls:addRow(false, { fixed = true })[1]:setColSpan(3):createText(format1(TXT.markedExchange, count))
    local row = controls:addRow(true, { fixed = true })
    button(row[1], T(TXT.exchangeMarked), function() ctx.onPilotExchange(marked.ships) end, count >= 2,
           T(TXT.exchangeMarkedHint))
    button(row[2], T(TXT.exchangeAll), function() ctx.onPilotExchange(nil) end, projection.status == "ready",
           T(TXT.exchangeAllHint))
    button(row[3], T(TXT.clearMarked), ctx.onPilotClear, marked ~= nil and next(marked.ids) ~= nil)
    -- Qualification filter, only while qualification is shown (modifications effective), as on the Fleet tab.
    local q = projection.qualification
    if q and q.shown then
        local options = {
            dropdownOption(ALL, T(TXT.allPilots)),
            dropdownOption("unqualified", formatN(TXT.groupTotal, T(TXT.unqualified), q.counts.unqualified)),
            dropdownOption("overqualified", formatN(TXT.groupTotal, T(TXT.overqualified), q.counts.overqualified)),
        }
        row = controls:addRow(true, { fixed = true })
        row[1]:createDropDown(options, { height = ROW_HEIGHT, startOption = q.filter or ALL, mouseOverText = T(TXT.fitHint) })
            :setTextProperties({ fontsize = FONT_SIZE })
        row[1].handlers.onDropDownConfirmed = function(_, id) ctx.onPilotFilter(id ~= ALL and id or nil) end
    end
end

local FIT_COLOR = { unqualified = Color["text_warning"], overqualified = Color["text_positive"] }

local function renderPilots(frame, projection, ctx)
    local list = addTabList(frame, ctx, PILOT_COLS, function(controls) addPilotControls(controls, projection, ctx) end)
    for i, pct in ipairs({ 22, 13, 6, 13, 10, 17 }) do
        list:setColWidthPercent(i, pct)
    end
    list:setColWidth(PILOT_COLS, Helper.scaleY(ROW_HEIGHT), false)
    local message = snapshotMessage(projection)
    if not message and #projection.rows == 0 then
        message = T(projection.qualification.filter and TXT.noPilotMatch or TXT.noPilots)
    end
    local ready = projection.status == "ready"
    local header = list:addRow(ready or nil, { fixed = true })
    local columns = { { TXT.pilot, "name" }, { TXT.rank }, { TXT.level, "level" }, { TXT.xp }, { TXT.status }, { TXT.ship },
                      { TXT.profit, "profit" } }
    for col, c in ipairs(columns) do
        if ready and c[2] then
            addSortHeader(header[col], T(c[1]), c[2], projection.sort, function(_, column) ctx.onPilotSort(column) end)
        else
            addHeaderText(header[col], T(c[1]))
        end
    end
    addHeaderText(header[PILOT_COLS], "", T(TXT.markColumn))
    if message then
        addMessageRow(list, message, PILOT_COLS)
        return
    end
    for _, pilot in ipairs(projection.rows) do
        local row = list:addRow(true, {})
        row[1]:createText((pilot.name and pilot.name ~= "") and pilot.name or "?", { x = Helper.standardTextOffsetx })
        row[2]:createText(pilot.rankIndex and T(RANK_TEXT_BASE + pilot.rankIndex) or "?")
        row[3]:createText(pilot.level and tostring(pilot.level) or "?",
                          { halign = "right", color = FIT_COLOR[projection.qualification.fit[pilot]] })
        local xp = pilot.xp and number(pilot.xp) or "?"
        row[4]:createText(pilot.xpNext and (xp .. " / " .. number(pilot.xpNext)) or xp, { halign = "right" })
        row[5]:createText(pilotStatusText(pilot))
        row[6]:createText(pilot.shipName and shipLabel(pilot.shipName, pilot.shipIdcode) or "-")
        row[7]:createText(pilot.profit and credits(pilot.profit) or "-", { halign = "right", color = pilot.profit and profitColor(pilot.profit) })
        if pilot.id and pilot.shipId then
            local pilotId = pilot.id
            row[8]:createCheckBox(projection.marked.ids[pilotId] == true, { width = ROW_HEIGHT, height = ROW_HEIGHT })
            row[8].handlers.onClick = function(_, checked) ctx.onPilotMark(pilotId, checked) end
        end
    end
end

-- Profit tab: fleet summary over the listed GT ships, then the lifetime rankings by ship and by ware.
local PROFIT_COLS = 3

-- One ranking: section title, sortable column headers (name, lifetime profit, trade count), rows.
local function addRankingRows(list, ranking, ctx, title, nameText, rows, label, note)
    addSectionRow(list, T(title), PROFIT_COLS)
    if note then
        addNoteRow(list, note, PROFIT_COLS)
    end
    local header = list:addRow(true, {})
    local sort = ctx.profit.sort[ranking]
    local function onSort(_, column) ctx.onProfitSort(ranking, column) end
    addSortHeader(header[1], T(nameText), "name", sort, onSort)
    addSortHeader(header[2], T(TXT.lifetimeProfit), "profit", sort, onSort)
    addSortHeader(header[3], T(TXT.tradeCount), "trades", sort, onSort)
    if #rows == 0 then
        addMessageRow(list, T(TXT.noProfit), PROFIT_COLS)
        return
    end
    for _, entry in ipairs(rows) do
        local row = list:addRow(true, {})
        row[1]:createText(label(entry), { x = Helper.standardTextOffsetx })
        row[2]:createText(credits(entry.profit), { halign = "right", color = profitColor(entry.profit) })
        row[3]:createText(number(entry.trades), { halign = "right" })
    end
end

local function renderProfit(frame, projection, ctx)
    local list = addTabList(frame, ctx, PROFIT_COLS)
    list:setColWidthPercent(2, 30)
    list:setColWidthPercent(3, 18)
    local message = snapshotMessage(projection)
    if message then
        addMessageRow(list, message, PROFIT_COLS)
        return
    end
    local summary = projection.summary
    addSectionRow(list, T(TXT.fleetSummary), PROFIT_COLS)
    local function line(labelId, value, color)
        local row = list:addRow(false, {})
        row[1]:createText(T(labelId), { x = Helper.standardTextOffsetx + Helper.standardIndentStep })
        row[2]:setColSpan(2):createText(value, { halign = "right", color = color })
    end
    line(TXT.gtShips, number(summary.ships))
    line(TXT.lifetimeProfit, credits(summary.profit), profitColor(summary.profit))
    line(TXT.tradeCount, number(summary.trades))
    line(TXT.averageProfit, summary.average and credits(math.floor(summary.average + 0.5)) or "-",
         summary.average and profitColor(summary.average))
    addRankingRows(list, "ships", ctx, TXT.profitByShip, TXT.ship, projection.ships,
                   function(ship) return shipLabel(ship.name, ship.idcode) end)
    addRankingRows(list, "wares", ctx, TXT.profitByWare, TXT.ware, projection.wares, function(ware) return ware.name end,
                   T(TXT.wareSince))
end

local function renderFleet(frame, projection, ctx)
    local gap = Helper.standardContainerOffset

    local cols = listColumns(projection)
    local list = addPanelTable(frame, cols, ctx, { tabOrder = 2 })
    for i, pct in ipairs(listPercents(projection)) do
        list:setColWidthPercent(i, pct)
    end
    list:setColWidth(cols, Helper.scaleY(ROW_HEIGHT), false)

    local title = addTitleTable(frame, ctx)

    local listTop = title.properties.y + title:getFullHeight() + gap
    local controls
    if projection.status == "ready" then
        controls = addPanelTable(frame, CONTROL_COLS, ctx, { tabOrder = 4, y = listTop, reserveScrollBar = false })
        setupControlColumns(controls)
        addControlRows(controls, projection, ctx.onIntent, ctx)
        addAttentionControls(controls, projection, ctx.onIntent)
        listTop = listTop + controls:getFullHeight() + gap
    end

    -- The detail table is created only when it gets rows: an empty table pinned to the frame bottom has no
    -- vertical space and the widget system skips it with an error.
    local edit = ctx.edit()
    local detail
    local listBottom = ctx.height
    if edit or projection.selected or projection.selectedGone or projection.status == "ready" then
        detail = addPanelTable(frame, 2, ctx, { tabOrder = 3 })
        detail:setColWidthPercent(1, edit and 45 or 35)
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
        detail.properties.y = ctx.height - detailHeight - gap
        listBottom = detail.properties.y
    end

    list.properties.y = listTop
    local budget = listBottom - list.properties.y - gap
    list.properties.maxVisibleHeight = math.max(budget, 4 * ROW_HEIGHT)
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

function FleetView.render(frame, projection, ctx)
    if ctx.tab == "pilots" then
        renderPilots(frame, ctx.pilots, ctx)
    elseif ctx.tab == "profit" then
        renderProfit(frame, ctx.profit, ctx)
    else
        renderFleet(frame, projection, ctx)
    end
end

_G.GT_FleetView = FleetView
return FleetView
