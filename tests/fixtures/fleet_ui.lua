-- Engine and MapMenu doubles for the fleet screen tests.
-- The UIX callback registry (registerCallback, uix_supportedCallbacks, uix_isCallbackSupported)
-- is executed from the real local menu_map.xpl by the Python fixture; everything here stands in
-- for the external boundary: engine API, MD responses and the native MapMenu lifecycle.

events, requests, uiEvents, board, errors = {}, {}, {}, {}, {}
blackboardReads, blackboardWrites, signals = 0, 0, 0
gameTime, elapsed = 1000, 0
refreshCalls, frameBuilds = 0, 0

local function u64(decimal)
    return setmetatable({ decimal = decimal }, { __tostring = function(v) return v.decimal .. "ULL" end })
end
-- A LuaID as delivered by the blackboard and raise_lua_event. Its tostring() is not a numeric id string:
-- only ConvertIDTo64Bit converts it, ConvertStringTo64Bit parses numeric strings only.
function luaId(decimal)
    return setmetatable({ decimal = decimal, isLuaId = true }, { __tostring = function(v) return "ID: " .. v.decimal end })
end
ConvertStringTo64Bit = function(s)
    local text = tostring(s)
    local decimal = text:match("^(%d+)ULL$") or text:match("^(%d+)$")
    assert(decimal, "ConvertStringTo64Bit got a non-numeric id string " .. text)
    return u64(decimal)
end
ConvertStringToLuaID = function(s) return luaId((tostring(s):gsub("ULL$", ""))) end
ConvertIDTo64Bit = function(v)
    if type(v) == "table" and v.decimal then
        return u64(v.decimal)
    end
    return ConvertStringTo64Bit(tostring(v))
end

local C = {}
C.GetPlayerID = function() return u64("100") end
C.GetCurrentGameTime = function() return gameTime end
orderNames = {
    GalaxyTraderMK1 = "GalaxyTrader MK1 Sales", GalaxyTraderMK2 = "GalaxyTrader MK2 Distribution",
    GalaxyTraderMK3 = "GalaxyTrader MK3 Trader", GalaxyTraderMK4Supply = "GalaxyTrader MK4 Supply",
    GalaxyMiner = "GalaxyMiner", GalaxyExplorer = "Explorer survey (engine name)",
}
C.GetOrderDefinition = function(buf, id)
    if not orderNames[id] then return false end
    buf.id, buf.name = id, orderNames[id]
    return true
end
package.preload.ffi = function()
    return { C = C, cdef = function() end, new = function() return {} end, string = function(v) return v end }
end

GetNPCBlackboard = function(player, key)
    assert(tostring(player) == "ID: 100", "fleet data reads the player blackboard")
    blackboardReads = blackboardReads + 1
    return board[key]
end
SetNPCBlackboard = function(_, key, value) blackboardWrites = blackboardWrites + 1; board[key] = value end
SignalObject = function() signals = signals + 1 end
RegisterEvent = function(name, fn)
    events[name] = events[name] or {}
    table.insert(events[name], fn)
end
function raise(name, param)
    for _, fn in ipairs(events[name] or {}) do fn(name, param) end
end
AddUITriggeredEvent = function(screen, control, value)
    if screen == "gt_fleet_data" then
        assert(control == "RequestSnapshot")
        requests[#requests + 1] = { session = value.session, request = value.request }
    else
        uiEvents[#uiEvents + 1] = { screen = screen, control = control, value = value }
    end
end
DebugError = function(message) errors[#errors + 1] = tostring(message) end
getElapsedTime = function() return elapsed end
-- The player's scroll (topRows[id]) if set, else the top row the table was built with.
GetTopRow = function(id)
    if topRows and topRows[id] then return topRows[id] end
    for _, t in ipairs(menu.infoFrame and menu.infoFrame.tables or {}) do
        if t.id == id then return t.topRow or 1 end
    end
    return 1
end
ConvertMoneyString = function(v) return tostring(v) end
ConvertIntegerString = function(v) return tostring(v) end

texts = {}
ReadText = function(page, id)
    local t = texts[page .. "/" .. id]
    if t then return t end
    return "{" .. page .. "," .. id .. "}"
end
Color = setmetatable({}, { __index = function(_, k) return k end })

-- Minimal widget model: tables, rows and cells record what the view created.
local nextWidgetId = 0
local function newCell()
    local cell = { handlers = {}, properties = {} }
    function cell:setColSpan(n) self.colSpan = n; return self end
    function cell:createText(text, props) self.text = text; self.textProps = props or {}; return self end
    function cell:createButton(props)
        self.button = props or {}
        local cellRef = self
        return { setText = function(btn, text) cellRef.text = text; return btn end,
                 setIcon = function(btn) return btn end }
    end
    function cell:createEditBox(props)
        self.editbox = props or {}
        local cellRef = self
        return { setText = function(box, text) cellRef.text = text; return box end,
                 setHotkey = function(box) return box end }
    end
    function cell:createDropDown(options, props)
        self.dropdown = { options = options, properties = props or {} }
        return { setTextProperties = function(d) return d end, setText2Properties = function(d) return d end }
    end
    function cell:createCheckBox(checked, props)
        self.checkbox = { checked = checked, properties = props or {} }
        return self
    end
    return cell
end
local function newTable(cols, props)
    nextWidgetId = nextWidgetId + 1
    local t = { id = nextWidgetId, cols = cols, properties = props or {}, rows = {} }
    function t:setDefaultCellProperties() end
    function t:setColWidthPercent(col, pct) self.widths = self.widths or {}; self.widths[col] = pct end
    function t:addRow(rowdata, props)
        local row = setmetatable({ rowdata = rowdata, properties = props or {}, index = #self.rows + 1 },
            { __index = function(r, k)
                if type(k) ~= "number" then return nil end
                local c = newCell(); rawset(r, k, c); return c
            end })
        self.rows[#self.rows + 1] = row
        return row
    end
    function t:getFullHeight() return #self.rows * 20 end
    function t:addConnection() end
    function t:setTopRow(row) self.topRow = row end
    function t:setSelectedRow(row) self.selectedRow = row end
    return t
end
local function newFrame()
    local f = { properties = { y = 0 }, tables = {} }
    function f:addTable(cols, props) local t = newTable(cols, props); self.tables[#self.tables + 1] = t; return t end
    function f:setBackground() end
    return f
end

Helper = {
    viewHeight = 1080, viewWidth = 1920, borderSize = 3, standardTextHeight = 20, standardFontSize = 10,
    playerInfoConfig = { width = 450 }, minorPanelSpacing = 4,
    headerRow1Font = "header", headerRowCenteredProperties = {},
    scaleY = function(v) return v end,
    debugText_forced = function(text) errors[#errors + 1] = tostring(text) end,
}

-- Native MapMenu lifecycle (menu_map.xpl createSideBar / buttonToggleObjectList / createInfoFrame /
-- refreshInfoFrame / viewCreated / onUpdate / cleanup), reduced to the parts the fleet mode touches.
-- Geometry as menu_map onShowMenu derives it from playerInfoConfig.width (450) and the sidebar (40).
menu = { name = "MapMenu", uix_callbacks = {}, infoTableWidth = 406, infoTableOffsetX = 54, infoTableOffsetY = 40,
         borderOffset = 10 }
Helper.getMenu = function(name) assert(name == "MapMenu"); return menu end

-- Native navigation as menu_map.lua defines it (openDetails 5611, isInfoModeValidFor 28846,
-- handlePlannedDefaultOrder 2391, C.SetFocusMapComponent used by every "show on map" button).
-- Tests steer them through deadShips (engine reports the component as gone), notShips (not a
-- player ship) and guardBlocks (a native planned-order confirmation is pending).
menu.holomap = 77
menu.infoMode = { left = "objectinfo", right = "objectinfo" }
focusCalls, openedDetails, guardCalls, deadShips, notShips = {}, {}, {}, {}, {}
guardBlocks, guardCallback = false, nil
C.SetFocusMapComponent = function(holomap, component, reset)
    focusCalls[#focusCalls + 1] = { holomap = holomap, id = tostring(component), reset = reset }
end
marginCalls = {}
C.SetMapStationInfoBoxMargin = function(holomap, side, width)
    marginCalls[#marginCalls + 1] = { holomap = holomap, side = side, width = width }
end
IsComponentOperational = function(component) return not deadShips[(tostring(component):gsub("ULL$", ""))] end
function menu.isInfoModeValidFor(component, mode)
    assert(mode == "orderqueue" or mode == "objectinfo", mode)
    return not notShips[(tostring(component):gsub("ULL$", ""))]
end
function menu.handlePlannedDefaultOrder(instance, confirmed, callback)
    guardCalls[#guardCalls + 1] = { instance = instance, confirmed = confirmed }
    if guardBlocks and not confirmed then
        guardCallback = callback
        return false
    end
    return true
end
function menu.openDetails(component)
    openedDetails[#openedDetails + 1] = { id = tostring(component), mode = menu.infoMode.left }
    menu.infoTableMode = "info"
    menu.infoSubmenuObject = ConvertStringTo64Bit(tostring(component))
    if not menu.isInfoModeValidFor(menu.infoSubmenuObject, menu.infoMode.left) then
        menu.infoMode.left = "objectinfo"
    end
    menu.refreshMainFrame = true
    menu.refreshInfoFrame()
end
config = { leftBar = {
    { mode = "propertyowned" }, { mode = "objectlist" }, { spacing = true },
    { mode = "info" }, { spacing = true }, { mode = "plots" },
} }
local function hooks(name)
    local list = {}
    for _, fn in pairs(menu.uix_callbacks[name] or {}) do list[#list + 1] = fn end
    return list
end
function menu.createSideBar()
    for _, fn in ipairs(hooks("createSideBar_on_start")) do fn(config) end
end
function menu.createInfoFrame()
    menu.createInfoFrameRunning = true
    frameBuilds = frameBuilds + 1
    menu.infoFrame = newFrame()
    if menu.infoTableMode then
        for _, fn in ipairs(hooks("createInfoFrame_on_menu_infoTableMode")) do fn(menu.infoFrame) end
    end
end
function menu.refreshInfoFrame()
    refreshCalls = refreshCalls + 1
    if not menu.createInfoFrameRunning then menu.createInfoFrame() end
end
function viewCreated()
    local first = menu.infoFrame and menu.infoFrame.tables[1]
    menu.infoTable = first and first.id or nil
    menu.createInfoFrameRunning = false
end
function menu.buttonToggleObjectList(mode)
    for _, fn in ipairs(hooks("buttonToggleObjectList_on_start")) do fn(mode, config) end
    menu.infoTableMode = (menu.infoTableMode ~= mode) and mode or nil
    menu.infoTable = nil
    menu.createInfoFrame()
    viewCreated()
end
function menu.onUpdate()
    if menu.refreshIF and menu.refreshIF < elapsed then
        menu.refreshIF = nil
        if not menu.noupdate then menu.refreshInfoFrame() end
    end
    for _, fn in ipairs(hooks("onUpdate_on_end")) do fn() end
end
-- One frame: the engine reports a displayed frame (viewCreated) before the next menu update,
-- unless a test holds the build open.
-- Presentation-wide handlers (SetScript/RemoveScript with two arguments); the engine calls every
-- "onUpdate" handler once per frame.
updateScripts = {}
SetScript = function(kind, fn)
    assert(kind == "onUpdate", "unexpected global script " .. tostring(kind))
    for _, f in ipairs(updateScripts) do assert(f ~= fn, "onUpdate handler attached twice") end
    updateScripts[#updateScripts + 1] = fn
end
RemoveScript = function(kind, fn)
    for i, f in ipairs(updateScripts) do
        if f == fn then table.remove(updateScripts, i); return end
    end
    error("RemoveScript of a handler that is not attached")
end
function tick(n)
    for _ = 1, n or 1 do
        elapsed = elapsed + 0.02
        if menu.createInfoFrameRunning and not holdView then viewCreated() end
        menu.onUpdate()
        for _, fn in ipairs({ table.unpack(updateScripts) }) do fn() end
    end
end
function menu.cleanup()
    for _, fn in ipairs(hooks("on_menu_cleanup")) do fn(menu, config) end
    menu.infoTableMode, menu.infoTable, menu.infoFrame, menu.createInfoFrameRunning = nil, nil, nil, nil
end
function rowChanged(rowdata, source)
    for _, fn in ipairs(hooks("ic_onRowChanged")) do fn(1, rowdata, menu.infoTable, nil, "mouse", source) end
end

-- MD side of md/gt_fleet_data.xml: publish rows, then header, then notify.
function mdShip(i, o)
    o = o or {}
    local row = {
        Ship = luaId(o.id or string.format("1844674407370955%04d", i)),
        IdCode = o.idcode or string.format("GT-%03d", i),
        Name = o.name or string.format("Ship %03d", i),
        RoleOrderId = o.role or "GalaxyTraderMK3",
        IsSubordinate = o.sub or false,
        CommanderName = o.commanderName,
        PilotName = (o.pilotName ~= false) and (o.pilotName or ("Pilot " .. i)) or nil,
        PilotKnown = o.known ~= false,
        Sector = o.sector or "Argon Prime",
    }
    if o.commander then row.Commander = luaId(o.commander) end
    if o.homeStation then row.HomeStation, row.HomeStationName = luaId(o.homeStation), o.homeStationName end
    if o.homeSector then row.HomeSector, row.HomeSectorName = luaId(o.homeSector), o.homeSectorName end
    if o.pilot ~= false then row.Pilot = luaId(o.pilotId or string.format("922337203685477%04d", i)) end
    -- Detail fields (ticket 05). Every one is optional: an absent key is "not observed".
    row.Activity, row.ActivitySource = o.activity, o.activitySource
    if o.destination then row.DestinationStation = luaId(o.destination) end
    row.DestinationName, row.DestinationSector, row.DestinationLeg = o.destinationName, o.destinationSector, o.leg
    row.CargoCapacity, row.CargoUsed, row.CargoWares = o.cargoCapacity, o.cargoUsed, o.cargoWares
    return row
end
function mdShips(n)
    local rows = {}
    for i = 1, n do rows[i] = mdShip(i) end
    return rows
end
function respond(rows, header, req)
    req = req or requests[#requests]
    local h = { Schema = 1, Session = req.session, Request = req.request, ObservedAt = gameTime,
                Complete = true, ShipCount = #rows }
    for k, v in pairs(header or {}) do h[k] = v end
    board["$GT_FleetSnapshotShips"] = rows
    board["$GT_FleetSnapshot"] = h
    raise("gt.fleetSnapshotReady", req.request)
end

-- Inspection helpers over the last built info frame.
local function cellText(cell)
    local t = cell and cell.text
    if type(t) == "function" then t = t() end
    return t
end
function frameText()
    local parts = {}
    for _, t in ipairs(menu.infoFrame and menu.infoFrame.tables or {}) do
        for _, row in ipairs(t.rows) do
            for col = 1, t.cols do
                local text = cellText(rawget(row, col))
                if text and text ~= "" then parts[#parts + 1] = text end
            end
        end
    end
    return table.concat(parts, "\n")
end
function shipRows()
    local found = {}
    for _, t in ipairs(menu.infoFrame and menu.infoFrame.tables or {}) do
        for _, row in ipairs(t.rows) do
            if type(row.rowdata) == "table" and row.rowdata[1] == "gt_fleet_ship" then
                found[#found + 1] = { id = row.rowdata[2], cells = { cellText(rawget(row, 1)), cellText(rawget(row, 2)), cellText(rawget(row, 3)) }, table = t, index = row.index }
            end
        end
    end
    return found
end
function clickButton(label)
    for _, t in ipairs(menu.infoFrame.tables) do
        for _, row in ipairs(t.rows) do
            for col = 1, t.cols do
                local cell = rawget(row, col)
                if cell and cell.button and cellText(cell) == label then
                    assert(cell.button.active ~= false, "button inactive: " .. label)
                    return cell.handlers.onClick()
                end
            end
        end
    end
    error("no button " .. label)
end
local function findCell(match)
    for _, t in ipairs(menu.infoFrame and menu.infoFrame.tables or {}) do
        for _, row in ipairs(t.rows) do
            for col = 1, t.cols do
                local cell = rawget(row, col)
                if cell and match(cell, row) then return cell end
            end
        end
    end
end
local function dropdownWith(optionId)
    local cell = findCell(function(c)
        if not c.dropdown then return false end
        for _, o in ipairs(c.dropdown.options) do if o.id == optionId then return true end end
        return false
    end)
    assert(cell, "no dropdown offers " .. tostring(optionId))
    return cell
end
-- Confirms a dropdown option (the dropdown is found by one of its option ids).
function choose(optionId) return dropdownWith(optionId).handlers.onDropDownConfirmed(nil, optionId) end
function dropdownOptions(optionId)
    local cell = dropdownWith(optionId)
    local list = {}
    for _, o in ipairs(cell.dropdown.options) do list[#list + 1] = o end
    return list, cell.dropdown.properties.startOption
end
-- Types into the search edit box and confirms (onEditBoxDeactivated).
function search(text)
    local cell = findCell(function(c) return c.editbox ~= nil end)
    assert(cell, "no search box")
    return cell.handlers.onEditBoxDeactivated(nil, text, true)
end
function searchText()
    return cellText(findCell(function(c) return c.editbox ~= nil end))
end
-- Focuses the search edit box (onEditBoxActivated) without confirming anything.
function typing()
    local cell = findCell(function(c) return c.editbox ~= nil end)
    assert(cell, "no search box")
    assert(cell.handlers.onEditBoxActivated, "the search box does not report editing")
    return cell.handlers.onEditBoxActivated(nil)
end
local function checkboxOf(shipId)
    return findCell(function(c, row)
        return c.checkbox ~= nil and type(row.rowdata) == "table" and row.rowdata[2] == shipId
    end)
end
-- Ticks or unticks a ship row's selection check box.
function mark(shipId, checked)
    local cell = checkboxOf(shipId)
    assert(cell, "no check box for " .. tostring(shipId))
    return cell.handlers.onClick(nil, checked)
end
function isMarked(shipId) return checkboxOf(shipId).checkbox.checked end
-- The ship list (first table) below its header: group headers and messages as text, ships as ids.
function listEntries()
    local entries = {}
    local list = menu.infoFrame.tables[1]
    for i = 2, #list.rows do
        local row = list.rows[i]
        if type(row.rowdata) == "table" and row.rowdata[1] == "gt_fleet_ship" then
            entries[#entries + 1] = { ship = row.rowdata[2], name = cellText(rawget(row, 1)) }
        else
            entries[#entries + 1] = { text = cellText(rawget(row, 1)) }
        end
    end
    return entries
end
function hasButton(label)
    return findCell(function(c) return c.button ~= nil and cellText(c) == label end) ~= nil
end
-- nil when there is no such button, else whether it is active.
function buttonActive(label)
    local cell = findCell(function(c) return c.button ~= nil and cellText(c) == label end)
    if cell then return cell.button.active ~= false end
end
function listTable() return menu.infoFrame.tables[1] end
function openFleet() menu.buttonToggleObjectList("gt_fleet") end
function sidebarModes()
    local modes = {}
    for _, e in ipairs(config.leftBar) do modes[#modes + 1] = e.spacing and "-" or e.mode end
    return table.concat(modes, ",")
end
