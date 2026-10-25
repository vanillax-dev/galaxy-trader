-- MK3 order-owned faction filter. All writes go to planneddefault; the native
-- Default Behaviour Confirm/Cancel buttons are the only activation path.
local ffi = require("ffi")
local C = ffi.C
ffi.cdef[[
    uint64_t GetPlayerID(void);
    bool GetDefaultOrder(Order* result, uint64_t controllableid);
    bool GetPlannedDefaultOrder(Order* result, uint64_t controllableid);
    bool IsComponentClass(uint64_t componentid, const char* classname);
]]
local menu = Helper.getMenu("MapMenu")
if not menu or not GT_UI then
    DebugError("[GT Faction Filter] MapMenu or GT_UI unavailable")
    return
end
local MODE = "gt_mk3_faction_blacklist"
local PARAM = "factionblacklist"
local session, requestSerial = nil, 0

-- Player-visible text: page 77000, ids 33301-33315 ("%1" is substituted).
local function T(id, ...)
    local values = { ... }
    return (tostring(ReadText(77000, id) or ""):gsub("%%(%d+)", function(index)
        local value = values[tonumber(index)]
        if value ~= nil then return tostring(value) end
        return "%" .. index
    end))
end
local createFrame

-- Unlike gt_order_settings.lua's id64 (which also resolves numeric-string order
-- parameter values), this only ever receives cdata/number/LuaID values.
local function id64(value)
    if not value then return 0 end
    -- FFI functions and MapMenu already return UniverseIDs; the legacy
    -- ConvertIDTo64Bit function only accepts a LuaID.
    if type(value) == "cdata" or type(value) == "number" then return value end
    return ConvertIDTo64Bit(value)
end
local function luaId(value)
    return ConvertStringToLuaID(tostring(id64(value)))
end
local function sameShip(a, b)
    return id64(a) == id64(b)
end
local function orderId(ship, planned)
    local buf = ffi.new("Order")
    local found
    if planned then found = C.GetPlannedDefaultOrder(buf, id64(ship))
    else found = C.GetDefaultOrder(buf, id64(ship)) end
    return found and ffi.string(buf.orderdef) or nil
end
local function parameter(ship, kind)
    for index, param in ipairs(GetOrderParams(luaId(ship), kind) or {}) do
        if param.name == PARAM then return param, index end
    end
end
local function selection(value)
    local result = {}
    for _, id in ipairs(type(value) == "table" and value or {}) do
        if type(id) == "string" and id ~= "" then result[id] = true end
    end
    return result
end
local function ids(selected)
    local result = {}
    for id, blocked in pairs(selected) do
        if blocked then result[#result + 1] = id end
    end
    table.sort(result)
    return result
end
local function fingerprint(value)
    return table.concat(ids(selection(value)), "\n")
end

-- Faction-filter contract: follow Assist wings to the highest MK3/MK4 commander
-- (the chain owner), stopping at unrelated orders/stations and cycles. This is
-- deliberately NOT the immediate-commander, per-field inheritance that
-- gt_order_settings.lua uses for general settings. The live commander is
-- authoritative for inheritance.
local function inheritedOwner(ship, planned)
    local current, owner, visited = id64(ship), nil, {}
    for _ = 1, 32 do
        if current == 0 or visited[tostring(current)] or not C.IsComponentClass(current, "ship") then break end
        visited[tostring(current)] = true
        local def = orderId(current, planned and sameShip(current, ship))
        if def == "GalaxyTraderMK3" or def == "GalaxyTraderMK4Supply" then
            owner = current
        elseif def ~= "Assist" then
            break
        end
        current = id64(GetCommander(luaId(current)))
    end
    return owner and not sameShip(owner, ship) and owner or nil
end
local function refresh(instance)
    if instance == "right" then menu.refreshInfoFrame2()
    else menu.refreshInfoFrame() end
end
local function closePicker()
    local instance = session and session.instance
    session = nil
    menu.closeContextMenu()
    if instance then refresh(instance) end
end
local function validSession(s)
    return s and sameShip(menu.infoSubmenuObject, s.ship)
        and orderId(s.ship, true) == "GalaxyTraderMK3"
        and not inheritedOwner(s.ship, true)
        and menu.isInfoModeValidFor(s.ship, "orderqueue")
end
local function applyDraft()
    local s = session
    local param, index
    if validSession(s) then param, index = parameter(s.ship, "planneddefault") end
    -- Do not overwrite a replaced plan or changes made elsewhere while the picker
    -- was open. Cancel/close and stale async replies never write any order values.
    if param and not s.loading and not s.failed and (param.value == nil) == s.upgrading and fingerprint(param.value) == s.baseline then
        SetOrderParam(ConvertStringToLuaID(tostring(s.ship)), "planneddefault", index, nil, ids(s.selected))
    else
        DebugError("[GT Faction Filter] Editing context changed; draft discarded")
    end
    closePicker()
end
local function openPicker(ship, kind, instance, discardConfirmed)
    if not sameShip(menu.infoSubmenuObject, ship)
        or not menu.isInfoModeValidFor(ship, "orderqueue") then return end
    local owner = inheritedOwner(ship, kind == "planneddefault")
    local planned = orderId(ship, true)
    -- Reuse MK3 drafts. Navigating to a commander or replacing another behaviour
    -- goes through the native discard question, preserving unrelated pending edits.
    if owner or (planned and planned ~= "GalaxyTraderMK3") then
        if planned then
            menu.infoTablePersistentData[instance].orderqueuemode = { mode = "plandefaultorder", curobject = id64(ship) }
        end
        if not menu.handlePlannedDefaultOrder(instance, discardConfirmed, function()
            openPicker(ship, kind, instance, true)
        end) then return end
        if owner then
            menu.setInfoSubmenuObjectAndRefresh(id64(owner))
            if orderId(owner) == "GalaxyTraderMK3" then openPicker(owner, "default", instance) end
            return
        end
        planned = orderId(ship, true)
    end
    if not planned then
        if orderId(ship) ~= "GalaxyTraderMK3" then return end
        menu.copyDefaultOrderForPlanning(instance)
    else
        menu.infoTablePersistentData[instance].orderqueuemode = { mode = "plandefaultorder", curobject = id64(ship) }
    end
    if orderId(ship, true) ~= "GalaxyTraderMK3" then return end
    local param = parameter(ship, "planneddefault")
    if not param then return end
    requestSerial = requestSerial + 1
    session = {
        ship = id64(ship), instance = instance, token = requestSerial,
        selected = selection(param.value), baseline = fingerprint(param.value),
        rows = {}, loading = true, upgrading = param.value == nil,
    }
    createFrame()
    AddUITriggeredEvent("GT_MK3FactionBlacklist", "RequestChoices", {
        token = requestSerial, ship = luaId(ship),
    })
end

createFrame = function()
    if not session then return end
    local s = session
    local width = math.min(Helper.viewWidth * 0.62, Helper.scaleX(640))
    local height = math.min(Helper.viewHeight * 0.60, Helper.scaleY(560))
    local xpos, ypos = (Helper.viewWidth - width) / 2, (Helper.viewHeight - height) / 2
    Helper.removeAllWidgetScripts(menu, 2)
    menu.contextMenuMode = MODE
    menu.contextMenuData = { xoffset = xpos, yoffset = ypos, width = width }
    menu.contextFrame = Helper.createFrameHandle(menu, {
        x = xpos, y = ypos, width = width, height = height, layer = 2,
        standardButtons = { close = true }, closeOnUnhandledClick = false,
    })
    menu.contextFrame:setBackground("solid", { color = Color["frame_background_semitransparent"] })
    local innerWidth = width - 2 * Helper.borderSize
    local title = menu.contextFrame:addTable(1, {
        x = Helper.borderSize, y = Helper.borderSize, width = innerWidth,
        reserveScrollBar = false, highlightMode = "off",
    })
    title:addRow(nil, { fixed = true })[1]:createText(T(33301), {
        font = Helper.headerRow1Font, fontsize = Helper.headerRow1FontSize, halign = "center",
    })
    title:addRow(nil, { fixed = true })[1]:createText(T(33302), { wordwrap = true })
    local headerY = title.properties.y + title:getFullHeight() + Helper.borderSize
    local footerHeight = Helper.scaleY(42)
    local list = GT_UI.createScrollTable(menu.contextFrame, 2, {
        x = Helper.borderSize, y = headerY, width = innerWidth,
        maxVisibleHeight = height - headerY - footerHeight - 2 * Helper.borderSize,
        tabOrder = 1, highlightMode = "off",
    })
    GT_UI.setColPercents(list, { 70 })
    if s.failed then GT_UI.addEmptyRow(list, T(33303), 2)
    elseif s.loading then GT_UI.addEmptyRow(list, T(33304), 2)
    elseif #s.rows == 0 then GT_UI.addEmptyRow(list, T(33305), 2) end
    for _, entry in ipairs(s.rows) do
        local factionId = entry.id
        local row = list:addRow(true, {})
        row[1]:createText(entry.name, { wordwrap = true })
        row[2]:createButton({ active = true }):setText(s.selected[factionId] and T(33306) or T(33307), {
            halign = "center",
            color = s.selected[factionId] and Color["text_negative"] or Color["text_positive"],
        })
        row[2].handlers.onClick = function()
            if session ~= s then return end
            s.selected[factionId] = not s.selected[factionId] or nil
            createFrame()
        end
    end
    -- Fit short lists and loading/error states; long lists retain the scroll cap.
    height = math.min(height, headerY + list:getFullHeight() + footerHeight + 2 * Helper.borderSize)
    ypos = (Helper.viewHeight - height) / 2
    menu.contextFrame.properties.height = height
    menu.contextFrame.properties.y = ypos
    menu.contextMenuData.yoffset = ypos
    local footer = menu.contextFrame:addTable(2, {
        x = Helper.borderSize, y = height - footerHeight, width = innerWidth,
        reserveScrollBar = false, tabOrder = 2,
    })
    local row = footer:addRow(true, { fixed = true })
    row[1]:createButton({ active = not s.loading and not s.failed }):setText(T(33308), { halign = "center" })
    row[1].handlers.onClick = applyDraft
    row[2]:createButton({ active = true }):setText(ReadText(1001, 64), { halign = "center" })
    row[2].handlers.onClick = closePicker
    menu.contextFrame:display()
end

RegisterEvent("gt.mk3FactionFilterChoices", function(_, token)
    local s = session
    if not s or tonumber(token) ~= s.token or menu.contextMenuMode ~= MODE or not validSession(s) then return end
    local player = GT_PlayerBridge.GetPlayerBlackboardId()
    local data = GetNPCBlackboard(player, "$GT_MK3FBL_Choices")
    if type(data) ~= "string" then
        s.loading, s.failed = false, true
        DebugError("[GT Faction Filter] Faction choices missing from player blackboard")
        createFrame()
        return
    end
    if s.upgrading then
        s.selected = selection(GetNPCBlackboard(player, "$GT_MK3FBL_LegacyIds"))
    end
    local found = {}
    s.rows = {}
    for _, entry in ipairs(GT_UI.split(data, "@@")) do
        local fields = GT_UI.split(entry, "||")
        local id = fields[1]
        if id and id ~= "" and not found[id] then
            found[id] = true
            s.rows[#s.rows + 1] = { id = id, name = fields[2] or id }
        end
    end
    -- Retain selected IDs missing from discovery (inactive, newly hostile, or
    -- removed mods). They stay blocked until the user explicitly clears them.
    for id in pairs(s.selected) do
        if not found[id] then s.rows[#s.rows + 1] = { id = id, name = T(33309, id) } end
    end
    table.sort(s.rows, function(a, b) return a.name == b.name and a.id < b.id or a.name < b.name end)
    s.loading = false
    createFrame()
end)

local function addFilterRow(ftable, kind, instance, order)
    if not order then return end
    local ship = menu.infoSubmenuObject
    local owner = inheritedOwner(ship, kind == "planneddefault")
    -- Assist subordinates link to the owner's editor, which exists for MK3 only
    -- (MK4 has no native filter editor, so an MK4 owner would give a dead link).
    local assistOfMk3 = kind == "default" and order.orderdef == "Assist" and owner and orderId(owner) == "GalaxyTraderMK3"
    if order.orderdef ~= "GalaxyTraderMK3" and not assistOfMk3 then return end
    local editKind = not owner and orderId(ship, true) == "GalaxyTraderMK3" and "planneddefault" or kind
    local param = parameter(owner or ship, owner and "default" or editKind)
    if not param and not owner then return end
    local count = param and #ids(selection(param.value)) or 0
    local text = T(33310, count)
    if param and param.value == nil then text = T(33311) end
    if owner then text = T(33312, tostring(GetComponentData(luaId(owner), "name"))) end
    local active = menu.isInfoModeValidFor(ship, "orderqueue")
    local row = ftable:addRow({kind, "gt_faction_filter"}, {})
    row[2]:setColSpan(3):createText(T(33313))
    row[5]:setColSpan(8):createButton({ active = active,
        mouseOverText = owner and T(33314) or T(33315),
    }):setText(text, { halign = "center" })
    row[5].handlers.onClick = function() openPicker(ship, kind, instance) end
    return row
end

-- Insert next to the existing faction-priority setting, before native Confirm/Cancel.
local originalDisplayParam = menu.displayOrderParam
function menu.displayOrderParam(ftable, kind, order, paramidx, param, listidx, instance, ...)
    local result = originalDisplayParam(ftable, kind, order, paramidx, param, listidx, instance, ...)
    if not menu.gtOrderSettingsRendering and order and order.orderdef == "GalaxyTraderMK3" and param and param.name == "factionpriority"
        and (kind == "default" or kind == "planneddefault") then
        addFilterRow(ftable, kind, instance, order)
    end
    return result
end
-- The order-settings adapter inserts this independently of parameter visibility.
Mods = Mods or {}; Mods.GalaxyTrader = Mods.GalaxyTrader or {}
Mods.GalaxyTrader.AddFactionFilterRow = addFilterRow
-- Assist uses different native parameters: link to the effective commander's filter.
local originalDisplayDefault = menu.displayDefaultBehaviour
function menu.displayDefaultBehaviour(ftable, mode, titlerow, instance, ...)
    local result = originalDisplayDefault(ftable, mode, titlerow, instance, ...)
    local order = menu.infoTableData[instance].defaultorder
    if order and order.orderdef == "Assist" then
        local row = addFilterRow(ftable, "default", instance, order)
        if row then
            titlerow[1].properties.helpOverlayHeight = titlerow[1].properties.helpOverlayHeight + row:getHeight() + Helper.borderSize
            -- Same global "Show setting help" switch as the GT order editors.
            if Mods.GalaxyTrader.ApplyFactionRowHelp then Mods.GalaxyTrader.ApplyFactionRowHelp(row) end
        end
    end
    return result
end
-- Closing via X/Escape/back or another menu discards only the local picker draft.
local originalClose = menu.closeContextMenu
function menu.closeContextMenu(...)
    if menu.contextMenuMode == MODE then session = nil end
    return originalClose(...)
end
if menu.registerCallback then
    local function customFrame(_, mode)
        if mode ~= MODE then return false end
        createFrame()
        return true
    end
    menu.registerCallback("createContextFrame_on_custom_mode", customFrame, "galaxytrader_faction_blacklist")
    menu.registerCallback("refreshContextFrame_on_custom_mode", customFrame, "galaxytrader_faction_blacklist")
end
