--[[
GalaxyTrader fleet screen - FleetView
Renders a FleetModel projection into a MapMenu info frame with the shared GT_UI helpers:
title band (title, live status line, notices, Refresh) on top, selected-ship detail pinned
at the bottom, ship list as the scroll viewport between them. The list is the frame's first
table so MapMenu binds it as menu.infoTable. No data access, eligibility or mutation here.

List rows carry rowdata { ROW_TAG, shipId }.
]]

local FleetView = { ROW_TAG = "gt_fleet_ship" }

local PAGE = 77000
local TXT = {
    title = 8000, shipId = 8100, pilot = 8101, ship = 8102, location = 8108, refresh = 8200,
    role = 8602, subordinate = 8603, loading = 8604, empty = 8605, malformed = 8606,
    unsupported = 8607, selectHint = 8610, noPilot = 8613, notRegistered = 8614,
    commander = 8615, shipGone = 8616, actions = 8704,
    -- ticket 05 detail section. home and training reuse existing texts (Home sector, Training).
    activity = 8617, destination = 8618, cargo = 8619, home = 31011, buy = 8630, sell = 8631,
    showOnMap = 8632, openOrders = 8633, unknown = 8629,
}
local ACTIVITY_TEXT = {
    working = 8621, waiting = 8622, searching = 8623, training = 8302, repair = 8625,
    resupply = 8626, retreat = 8627, exchange = 8628, unknown = 8629,
}

local function T(id)
    return GT_UI.safeReadText(PAGE, id)
end

local function format1(id, value)
    return (string.gsub(T(id), "%%1", function() return value end))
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

local function addListRows(list, projection)
    GT_UI.addHeaderRow(list, { T(TXT.ship), T(TXT.role), T(TXT.pilot) })
    local message
    if projection.status == "loading" then
        message = T(TXT.loading)
    elseif projection.status == "error" then
        message = T(projection.error == "unsupported" and TXT.unsupported or TXT.malformed)
    elseif projection.status == "empty" then
        message = T(TXT.empty)
    end
    if message then
        GT_UI.addEmptyRow(list, message, 3)
        return nil
    end
    local selectedIndex
    for _, row in ipairs(projection.rows) do
        local added = GT_UI.addDataRow(list, {
            row.name .. " (" .. row.idcode .. ")",
            roleText(row),
            pilotText(row),
        }, { rowData = { FleetView.ROW_TAG, row.id } })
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

local function addActionRows(detail, projection, ctx)
    local row = projection.selected
    if not row then
        return
    end
    GT_UI.addDataRow(detail, { { text = T(TXT.actions), colSpan = 2, halign = "center" } },
        { selectable = false, bgColor = GT_UI.COLORS.headerBg })
    for _, item in ipairs(ctx.actions(row)) do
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
end

--[[
ctx:
  width, height  info frame size
  status()       live status line text ("" when nothing to report); drawn every frame
  notices        player-visible capability notices (strings)
  onRefresh()    Refresh button handler
  onShowMap(shipId), onOpenOrders(shipId)  native navigation for the selected ship (ticket 05)
  actions(row)   FleetActions items for the selected ship (see GT_FleetActions.describe)
  onAction(shipId, actionId)  action button handler
  topRow         list top row to restore, or nil
]]
function FleetView.render(frame, projection, ctx)
    local border = Helper.borderSize
    local innerWidth = ctx.width - 2 * border

    local list = GT_UI.createScrollTable(frame, 3, { tabOrder = 2, x = border, width = innerWidth })
    GT_UI.setColPercents(list, { 45, 30 })

    local title = frame:addTable(1, { tabOrder = 1, x = border, y = border, width = innerWidth, reserveScrollBar = false })
    title:addRow(nil, { fixed = true })[1]:createText(T(TXT.title), Helper.headerRowCenteredProperties)
    title:addRow(nil, { fixed = true })[1]:createText(ctx.status, { wordwrap = true })
    for _, notice in ipairs(ctx.notices or {}) do
        GT_UI.addCaptionRow(title, notice, { color = GT_UI.COLORS.textWarning })
    end
    GT_UI.createButton(title:addRow(true, { fixed = true })[1], T(TXT.refresh), { onClick = ctx.onRefresh })

    local detail = GT_UI.createScrollTable(frame, 2, { tabOrder = 3, x = border, width = innerWidth })
    GT_UI.setColPercents(detail, { 30 })
    addDetailRows(detail, projection, ctx)
    addActionRows(detail, projection, ctx)
    detail.properties.y = ctx.height - detail:getFullHeight() - border

    list.properties.y = title.properties.y + title:getFullHeight() + border
    local budget = detail.properties.y - list.properties.y - border
    list.properties.maxVisibleHeight = math.max(budget, 4 * Helper.standardTextHeight)
    local selectedIndex = addListRows(list, projection)
    if ctx.topRow then
        list:setTopRow(ctx.topRow)
    end
    if selectedIndex then
        list:setSelectedRow(selectedIndex)
    end

    title:addConnection(1, 2, true)
    list:addConnection(2, 2)
    detail:addConnection(3, 2)
end

_G.GT_FleetView = FleetView
return FleetView
