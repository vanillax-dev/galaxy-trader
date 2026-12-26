-- GalaxyTrader - "Copy GT settings from..." window (MapMenu context frame)
--
-- Opened from the right-click entry of md/gt_context_copy_to_ship.xml. The model is GT_CopyToShip
-- (ui/gt_copy_to_ship.lua); this file only gathers the target ships, asks MD for their facts and draws the
-- source picker, the preview and the outcome.
--
-- Events:
--   gt.openCopyToShip (clicked ship)      -> GT_CopyToShip / Facts (request, count, ship1..shipN)
--   gt.copyToShipFacts (request)          -> blackboard $GT_CopyToShip_Facts, the window opens
--   gt.copyToShipCreated (ship)           -> a new order was created (or refused): read back, redraw

local ffi = require("ffi")
local C = ffi.C
pcall(ffi.cdef, [[
    typedef uint64_t UniverseID;
    typedef struct {
        int x;
        int y;
    } Coord2D;
    Coord2D GetCenteredMousePos(void);
    bool IsComponentClass(UniverseID componentid, const char* classname);
]])

local menu = Helper.getMenu("MapMenu")
if not menu then
    DebugError("[GT CopyToShip] MapMenu not found - the copy window will not be available")
    return
end
if not (_G.GT_PlayerBridge and _G.GT_CopyToShip and _G.GT_FleetCopySettings) then
    DebugError("[GT CopyToShip] ERROR: GT_PlayerBridge, GT_CopyToShip or GT_FleetCopySettings not loaded - check ui.xml load order")
    return
end

local Model = GT_CopyToShip
local MODE = "gt_copy_to_ship"
local CALLBACK_ID = "galaxytrader_copy_to_ship"
local MENU_WIDTH = 720
local T = GT_UI.text
local TXT = Model.TEXT
local FLEET = GT_FleetCopySettings.TEXT
-- Shared with the Fleet screen's copy and bulk edit (page 77000).
local SHARED = { selected = 9925, previewSummary = 8765, appliedSummary = 8784, apply = 8766, cancel = 8767,
                 close = 8205, previous = 8692, next = 8693, now = 8769, afterQueued = 8770, autoRange = 8785 }
local STATUS = { change = 8771, same = 8772, skipped = 8773, applied = 8774, rejected = 8775, incompatible = 8776,
                 unknown = 8629, pending = 8874 }

local lastRequest = 0
local waiting   -- { request, ids } while MD gathers the facts

local function shipLabel(name, idcode)
    return (idcode and idcode ~= "") and (name .. " (" .. idcode .. ")") or name
end

local function orderName(orderdef)
    local id = Model.ORDER_NAME[orderdef]
    if id then
        return T(id)
    end
    return orderdef or "-"
end

local function option(id, text)
    return { id = id, text = text, icon = "", displayremoveoption = false }
end

local function isOpen()
    return menu.contextMenuMode == MODE
end

local function redraw()
    if isOpen() and menu.refreshContextFrame then
        menu.refreshContextFrame()
    end
end

local function close()
    Model.close()
    if isOpen() then
        menu.closeContextMenu("back")
    end
end

-- One ship's detail line: what Apply would do (or did).
local function shipText(ship)
    local parts = {}
    if ship.newOrder and (ship.status == "change" or ship.status == "applied" or ship.status == "pending" or ship.status == "unknown") then
        parts[#parts + 1] = T(TXT.orderChange, ship.current and orderName(ship.current) or "-", orderName(ship.orderdef))
        if ship.home then
            if ship.home.kind == "station" then
                parts[#parts + 1] = T(TXT.homeStation, GetComponentData(ConvertStringTo64Bit(ship.home.id), "name") or "?")
            else
                parts[#parts + 1] = T(TXT.homeSector, ship.home.text or "?")
            end
        end
        parts[#parts + 1] = T(TXT.copied, ship.count or 0)
        local notes = ship.notes or {}
        for _, capped in ipairs(notes.capped or {}) do
            parts[#parts + 1] = T(FLEET.capped, capped.text ~= nil and capped.text ~= "" and capped.text or capped.name, capped.to)
        end
        if (notes.dropped or 0) > 0 then
            parts[#parts + 1] = T(FLEET.dropped, notes.dropped)
        end
        if (notes.wares or 0) > 0 then
            parts[#parts + 1] = T(TXT.wares, notes.wares)
        end
        if ship.ownBasket then
            parts[#parts + 1] = T(TXT.ownBasket)
        end
    elseif ship.changes and (ship.status == "change" or ship.status == "applied") then
        local names = {}
        for i, change in ipairs(ship.changes) do
            if i <= Model.NAMES_SHOWN then
                names[#names + 1] = change.text ~= nil and change.text ~= "" and change.text or change.name
            end
        end
        local text = table.concat(names, ", ")
        if #ship.changes > #names then
            text = text .. " " .. T(FLEET.more, #ship.changes - #names)
        end
        parts[#parts + 1] = T(FLEET.changes, #ship.changes, text)
        local notes = ship.notes or {}
        for _, capped in ipairs(notes.capped or {}) do
            parts[#parts + 1] = T(FLEET.capped, capped.text ~= nil and capped.text ~= "" and capped.text or capped.name, capped.to)
        end
        if (notes.dropped or 0) > 0 then
            parts[#parts + 1] = T(FLEET.dropped, notes.dropped)
        end
        if ship.status == "change" then
            parts[#parts + 1] = (ship.queued or 0) > 0 and T(SHARED.afterQueued, ship.queued) or T(SHARED.now)
            if ship.autoRange then
                parts[#parts + 1] = T(SHARED.autoRange)
            end
        end
    end
    if ship.status ~= "change" and ship.status ~= "applied" and ship.reason then
        parts[#parts + 1] = T(ship.reason, ship.arg ~= nil and tostring(ship.arg) or "")
    end
    return table.concat(parts, " - ")
end

local function sourceText(entry)
    if entry.kind == "ship" then
        return orderName(entry.orderdef) .. ": " .. shipLabel(entry.name, entry.idcode) .. " - " .. (entry.sector ~= "" and entry.sector or "-")
    end
    return entry.name or "?"
end

local function addText(tbl, text, color)
    local row = tbl:addRow(false, {})
    row[1]:setColSpan(2):createText(text, { wordwrap = true, color = color })
end

local function buttonRow(tbl, left, right)
    local row = tbl:addRow(true, { fixed = true })
    if left then GT_UI.createButton(row[1], left.text, { onClick = left.onClick, active = left.active }) end
    if right then GT_UI.createButton(row[2], right.text, { onClick = right.onClick, active = right.active }) end
end

function menu.createGTCopyToShipContext(frame)
    local view = Model.view()
    if not view then
        return
    end
    local tbl = frame:addTable(2, { tabOrder = 2, x = Helper.borderSize, y = Helper.borderSize,
                                   width = menu.contextMenuData.width, highlightMode = "off" })
    tbl:setColWidthPercent(1, 38)
    local title = tbl:addRow(nil, { fixed = true })
    title[1]:setColSpan(2):createText(T(TXT.action), Helper.headerRowCenteredProperties)

    if view.total > 1 then
        addText(tbl, T(SHARED.selected, view.total))
    end

    local entries = 0
    for _, group in ipairs(view.groups) do entries = entries + #group.entries end
    if entries == 0 then
        addText(tbl, T(TXT.noSource), Color["text_warning"])
    elseif view.state ~= "applied" then
        local options = { option("", "-") }
        for _, group in ipairs(view.groups) do
            for _, entry in ipairs(group.entries) do
                options[#options + 1] = option(entry.key, sourceText(entry))
            end
        end
        local row = tbl:addRow(true, {})
        row[1]:createText(T(FLEET.choose), { wordwrap = true })
        GT_UI.dropDown(row[2], options, view.source and view.source.key or "", function(key)
            if key ~= "" and Model.chooseSource(key) then redraw() end
        end)
    end
    if view.sourceError then
        addText(tbl, T(view.sourceError, ""), Color["text_warning"])
    end
    if view.source and view.state ~= "pick" then
        addText(tbl, T(FLEET.copyFrom, shipLabel(view.source.name, view.source.idcode)))
    end
    if view.sourceChanged then
        addText(tbl, T(FLEET.sourceChanged), Color["text_warning"])
    end

    -- MK1 home station for targets without a station assignment (shown while one is needed or chosen).
    if view.state == "preview" and (view.needsHome or view.homeStation) then
        local stations = Model.stations()
        if #stations == 0 then
            addText(tbl, T(TXT.noStation), Color["text_warning"])
        else
            local options = { option("", "-") }
            for _, station in ipairs(stations) do
                options[#options + 1] = option(station.id, shipLabel(station.name, station.idcode) .. " - " .. (station.sector ~= "" and station.sector or "-"))
            end
            local row = tbl:addRow(true, {})
            row[1]:createText(T(TXT.pickStation), { wordwrap = true })
            GT_UI.dropDown(row[2], options, view.homeStation or "", function(id)
                if Model.setHomeStation(id ~= "" and id or nil) then redraw() end
            end)
        end
    end

    local c = view.counts
    if view.state == "applied" then
        addText(tbl, T(SHARED.appliedSummary, c.applied or 0, c.skipped or 0, c.rejected or 0, c.unknown or 0))
        if view.pending > 0 then
            addText(tbl, T(TXT.pending))
        end
        buttonRow(tbl, { text = T(SHARED.close), onClick = close })
    else
        if view.state == "preview" then
            addText(tbl, T(SHARED.previewSummary, c.change or 0, c.same or 0, c.incompatible or 0, c.skipped or 0, c.rejected or 0))
            if view.needsHome then
                addText(tbl, T(TXT.needsHome), Color["text_warning"])
            end
        end
        local id = view.id
        buttonRow(tbl,
            { text = T(SHARED.apply), active = view.canApply, onClick = function()
                if Model.apply(id) then redraw() end
            end },
            { text = T(SHARED.cancel), onClick = close })
    end

    if view.state ~= "pick" then
        for _, ship in ipairs(view.ships) do
            local row = tbl:addRow(false, {})
            local warn = ship.status == "rejected" or ship.status == "unknown"
            row[1]:createText(shipLabel(ship.target.name, ship.target.idcode), { wordwrap = true })
            local status = T(STATUS[ship.status] or STATUS.unknown)
            local detail = shipText(ship)
            row[2]:createText(detail ~= "" and (status .. ": " .. detail) or status,
                              { wordwrap = true, color = warn and Color["text_warning"] or nil })
        end
        if view.pageCount > 1 then
            buttonRow(tbl,
                { text = T(SHARED.previous), active = view.page > 1, onClick = function() if Model.setPage(view.page - 1) then redraw() end end },
                { text = T(SHARED.next), active = view.page < view.pageCount, onClick = function() if Model.setPage(view.page + 1) then redraw() end end })
        end
    end

    local needed = tbl.properties.y + tbl:getVisibleHeight()
    if frame.properties.y + needed + Helper.frameBorder > Helper.viewHeight then
        menu.contextMenuData.yoffset = math.max(0, Helper.viewHeight - needed - Helper.frameBorder)
        frame.properties.y = menu.contextMenuData.yoffset
    end
end

local function openWindow()
    local mousepos = C.GetCenteredMousePos()
    menu.contextMenuMode = MODE
    menu.contextMenuData = {
        xoffset = mousepos.x + Helper.viewWidth / 2,
        yoffset = mousepos.y + Helper.viewHeight / 2,
        width = Helper.scaleX(MENU_WIDTH),
    }
    if menu.contextMenuData.xoffset + menu.contextMenuData.width > Helper.viewWidth then
        menu.contextMenuData.xoffset = Helper.viewWidth - menu.contextMenuData.width - Helper.frameBorder
    end
    menu.createContextFrame(menu.contextMenuData.width, nil, menu.contextMenuData.xoffset, menu.contextMenuData.yoffset)
    menu.refreshContextFrame()
end

local function onContextMode(frame, mode)
    if mode ~= MODE then
        return false
    end
    frame = frame or menu.contextFrame
    frame:setBackground("solid", { color = GT_UI.COLORS.frameBg })
    menu.createGTCopyToShipContext(frame)
    frame.properties.height = math.min(Helper.viewHeight - frame.properties.y, frame:getUsedHeight() + Helper.borderSize)
    return true
end

if menu.registerCallback then
    menu.registerCallback("createContextFrame_on_custom_mode", onContextMode, CALLBACK_ID)
    menu.registerCallback("refreshContextFrame_on_custom_mode", onContextMode, CALLBACK_ID)
else
    DebugError("[GT CopyToShip] MapMenu.registerCallback missing")
end

-- The map selection's ships (menu.selectedcomponents holds the clicked ship when it is selected).
local function selectedShips()
    local list = {}
    for id in pairs(menu.selectedcomponents or {}) do
        local id64 = ConvertStringTo64Bit(tostring(id))
        if id64 ~= 0 and C.IsComponentClass(id64, "ship") and GetComponentData(id64, "isplayerowned") then
            list[#list + 1] = tostring(id64)
        end
    end
    table.sort(list)
    return list
end

RegisterEvent("gt.openCopyToShip", function(_, component)
    local clicked = component and ConvertIDTo64Bit(component)
    if not clicked or clicked == 0 then
        return
    end
    local ids = Model.targets(tostring(clicked), selectedShips())
    lastRequest = lastRequest + 1
    waiting = { request = lastRequest, ids = ids }
    local params = { request = lastRequest, count = #ids }
    for i, id in ipairs(ids) do
        params["ship" .. i] = ConvertStringToLuaID(id)
    end
    AddUITriggeredEvent("GT_CopyToShip", "Facts", params)
end)

RegisterEvent("gt.copyToShipFacts", function(_, request)
    if not waiting or tonumber(request) ~= waiting.request then
        return
    end
    local ids = waiting.ids
    waiting = nil
    local facts = GetNPCBlackboard(GT_PlayerBridge.GetPlayerBlackboardId(), "$GT_CopyToShip_Facts")
    Model.open(ids, type(facts) == "table" and facts or {})
    openWindow()
end)

RegisterEvent("gt.copyToShipCreated", function(_, ship)
    if ship and Model.created(ship) then
        redraw()
    end
end)
