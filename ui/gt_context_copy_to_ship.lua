-- GalaxyTrader - "Copy GT settings" / "Paste GT settings" (right-click entries, MapMenu context frame)
--
-- The entries come from md/gt_context_copy_to_ship.xml. The model and the clipboard are GT_CopyToShip
-- (ui/gt_copy_to_ship.lua); this file stores the copy, gathers the paste's target ships, asks MD for their facts
-- and draws the preview and the outcome.
--
-- Events:
--   gt.copyGTSettings (ship)              -> clipboard; GT_CopyToShip / Copied (source) for MD's Paste entry
--   gt.pasteGTSettings (clicked ship)     -> GT_CopyToShip / Facts (request, count, ship1..shipN); with an empty
--                                            clipboard (UI reloaded) GT_CopyToShip / Clear instead
--   gt.copyToShipFacts (request)          -> blackboard $GT_CopyToShip_Facts, the window opens
--   gt.copyToShipCreated (ship)           -> a bare order was created (or refused): write the settings, redraw
--   gt.saveGTPreset (ship)                -> the name window for "Save copied settings as preset..."; a saved
--                                            preset sends GT_CopyToShip / PresetSaved (name) for MD's notice
--   gt.applyGTPreset (clicked ship)       -> like Paste, but the window lists the presets (GT_CopyPresets,
--                                            ui/gt_copy_presets.lua) with a summary, Rename and Delete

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
if not (_G.GT_PlayerBridge and _G.GT_CopyToShip and _G.GT_FleetCopySettings and _G.GT_CopyPresets) then
    DebugError("[GT CopyToShip] ERROR: GT_PlayerBridge, GT_CopyToShip, GT_FleetCopySettings or GT_CopyPresets not loaded - check ui.xml load order")
    return
end

local Model = GT_CopyToShip
local Presets = GT_CopyPresets
local MODE = "gt_copy_to_ship"
local MODE_SAVE = "gt_copy_preset_save"
local CALLBACK_ID = "galaxytrader_copy_to_ship"
local MENU_WIDTH = 720
local T = GT_UI.text
local TXT = Model.TEXT
local FLEET = GT_FleetCopySettings.TEXT
-- Shared with the Fleet screen's copy and bulk edit (page 77000).
local SHARED = { selected = 9925, previewSummary = 8765, appliedSummary = 8784, apply = 8766, cancel = 8767,
                 close = 8205, previous = 8692, next = 8693, now = 8769, afterQueued = 8770, autoRange = 8785 }
local STATUS = { change = 8771, same = 8772, skipped = 8773, applied = 8774, rejected = 8775, incompatible = 8776,
                 unknown = 8629, pending = 8874, already = TXT.hadAlready }

local lastRequest = 0
local waiting   -- { request, ids, kind } while MD gathers the facts
local editing   -- { kind = "save" | "rename" | "delete", key, text, error } while a name is typed or a delete asked
local pendingEditBox   -- an edit box to activate once it is drawn
local CONFIRM, CANCEL = ReadText(1001, 2821), ReadText(1001, 64)   -- vanilla "Confirm", "Cancel"
local NAME_ERROR = { taken = TXT.nameTaken, readOnly = TXT.newerPreset }

local function shipLabel(name, idcode)
    return (idcode and idcode ~= "") and (name .. " (" .. idcode .. ")") or name
end

local function orderName(orderdef)
    local name = Model.orderName(orderdef)
    return name ~= "" and name or "-"
end

local function option(id, text)
    return { id = id, text = text, icon = "", displayremoveoption = false }
end

local function isOpen()
    return menu.contextMenuMode == MODE or menu.contextMenuMode == MODE_SAVE
end

local function redraw()
    if isOpen() and menu.refreshContextFrame then
        menu.refreshContextFrame()
    end
end

local function close()
    Model.close()
    editing = nil
    if isOpen() then
        menu.closeContextMenu("back")
    end
end

-- Map input after the window closes. While the mouse is over a menu table the map takes no clicks
-- (menu.onTableMouseOver sets menu.picking = false; the matching mouse-out sets it back). A frame that closes
-- under the mouse (Apply's Close, Cancel, Confirm) never sends that mouse-out, so the map stayed deaf until another
-- menu opened. Vanilla resets it in closeContextMenu, but only for its own modes; this does the same for ours, on
-- every way the window closes (our buttons, Esc, the frame's X, a click outside).
local function releaseMapInput()
    menu.currentMouseOverTable = nil
    if menu.holomap and menu.holomap ~= 0 then
        menu.picking = true
    end
end

local originalCloseContextMenu = menu.closeContextMenu
menu.closeContextMenu = function(...)
    local ours = isOpen()
    local result = originalCloseContextMenu(...)
    if ours and not isOpen() then
        releaseMapInput()
    end
    return result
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
    -- A lowered range: say why the ship may wait (the pilot's GT level and its jump limit).
    local facts = ship.target.facts
    if ship.capped and facts.level and (ship.status == "change" or ship.status == "applied" or ship.status == "pending") then
        parts[#parts + 1] = facts.cap == 1 and T(TXT.levelOne, facts.level) or T(TXT.levelMany, facts.level, facts.cap)
    end
    return table.concat(parts, " - ")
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

-- A name box (save or rename): the typed text in editing.text, Enter confirms.
local function nameRow(tbl, onConfirm)
    local row = tbl:addRow(true, { fixed = true })
    pendingEditBox = row[1]:setColSpan(2):createEditBox({ height = Helper.scaleY(Helper.standardTextHeight),
                                                          description = T(TXT.presetName) }):setText(editing.text or "")
    row[1].handlers.onTextChanged = function(_, text) editing.text = text end
    row[1].handlers.onEditBoxDeactivated = function(_, text, _, confirmed)
        if confirmed then
            editing.text = text
            onConfirm()
        end
    end
    if editing.error then
        addText(tbl, T(editing.error), Color["text_warning"])
    end
    buttonRow(tbl, { text = CONFIRM, onClick = onConfirm }, { text = CANCEL, onClick = function()
        if editing.kind == "save" then close() else editing = nil; redraw() end
    end })
end

local function renamePreset()
    local ok, reason = Presets.rename(editing.key, editing.text)
    if ok then
        local key = editing.key
        editing = nil
        Model.sourcesChanged(key)
    elseif reason ~= "empty" then
        editing.error = NAME_ERROR[reason]
    end
    redraw()
end

local function deletePreset()
    local key = editing.key
    editing = nil
    Presets.remove(key)
    if Model.sourcesChanged(nil) then
        redraw()
    else
        close()
    end
end

-- Where the settings come from: the clipboard ship, or (Apply GT preset) the preset list with a short summary of
-- each, the chosen one marked, and Rename and Delete for it.
local function sourceRows(tbl, view)
    local source = view.source
    if view.kind ~= "preset" then
        addText(tbl, T(FLEET.copyFrom, shipLabel(source.name, source.idcode)) .. " - " .. orderName(source.orderdef))
        return
    end
    local choosing = view.state == "preview" and not editing
    for _, item in ipairs(Model.sources()) do
        if item.kind == "preset" then
            local chosen = item.key == view.sourceKey
            local row = tbl:addRow(true, {})
            GT_UI.createButton(row[1], item.name, {
                halign = "left", active = choosing or chosen,
                bgColor = chosen and GT_UI.COLORS.selectedBg or nil,
                onClick = function() if choosing and Model.setSource(item.key) then redraw() end end })
            row[2]:createText(table.concat(Model.presetSummary(item.key), " - "), { wordwrap = true })
        end
    end
    if view.state ~= "preview" then
        return
    end
    if editing and editing.kind == "rename" then
        nameRow(tbl, renamePreset)
    elseif editing and editing.kind == "delete" then
        addText(tbl, T(TXT.deleteAsk, source.name), Color["text_warning"])
        buttonRow(tbl, { text = T(TXT.delete), onClick = deletePreset },
                       { text = CANCEL, onClick = function() editing = nil; redraw() end })
    elseif not Presets.readOnly() then
        buttonRow(tbl,
            { text = T(TXT.rename), onClick = function()
                editing = { kind = "rename", key = view.sourceKey, text = source.name }
                redraw()
            end },
            { text = T(TXT.delete), onClick = function()
                editing = { kind = "delete", key = view.sourceKey }
                redraw()
            end })
    end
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
    title[1]:setColSpan(2):createText(view.kind == "preset" and T(TXT.applyPresetTitle) or T(TXT.paste, view.source.name),
                                      Helper.headerRowCenteredProperties)

    sourceRows(tbl, view)
    if view.total > 1 then
        addText(tbl, T(SHARED.selected, view.total))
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
    if editing then
        -- Renaming or deleting a preset: no Apply until that is done.
    elseif view.state == "applied" then
        addText(tbl, T(SHARED.appliedSummary, c.applied or 0, c.skipped or 0, c.rejected or 0, c.unknown or 0))
        if (c.already or 0) > 0 then
            addText(tbl, T(TXT.alreadySummary, c.already))
        end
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

    do
        for _, ship in ipairs(view.ships) do
            local row = tbl:addRow(false, {})
            local warn = ship.status == "rejected" or ship.status == "unknown"
            row[1]:createText(shipLabel(ship.target.name, ship.target.idcode), { wordwrap = true })
            local status = ship.status == "same" and T(TXT.hasAlready) or T(STATUS[ship.status] or STATUS.unknown)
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

local function openWindow(mode)
    local mousepos = C.GetCenteredMousePos()
    menu.contextMenuMode = mode or MODE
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

local function savePreset()
    local clip = Model.clipboard()
    if not clip then
        close()
        return
    end
    local key, reason = Presets.add(editing.text, clip)
    if key then
        AddUITriggeredEvent("GT_CopyToShip", "PresetSaved", { name = Presets.entry(key).name })
        close()
    elseif reason ~= "empty" then
        editing.error = NAME_ERROR[reason]
        redraw()
    end
end

-- "Save copied settings as preset...": a name for the clipboard.
local function createSaveFrame(frame)
    local clip = Model.clipboard()
    if not clip or not editing then
        return
    end
    local tbl = frame:addTable(2, { tabOrder = 2, x = Helper.borderSize, y = Helper.borderSize,
                                   width = menu.contextMenuData.width, highlightMode = "off" })
    local title = tbl:addRow(nil, { fixed = true })
    title[1]:setColSpan(2):createText(T(TXT.presetName), Helper.headerRowCenteredProperties)
    addText(tbl, T(FLEET.copyFrom, shipLabel(clip.name, clip.idcode)) .. " - " .. orderName(clip.orderdef))
    nameRow(tbl, savePreset)
end

local function onContextMode(frame, mode)
    if mode ~= MODE and mode ~= MODE_SAVE then
        return false
    end
    frame = frame or menu.contextFrame
    frame:setBackground("solid", { color = GT_UI.COLORS.frameBg })
    if mode == MODE_SAVE then
        createSaveFrame(frame)
        frame.properties.height = math.min(Helper.viewHeight - frame.properties.y, frame:getUsedHeight() + Helper.borderSize)
        return true
    end
    menu.createGTCopyToShipContext(frame)
    frame.properties.height = math.min(Helper.viewHeight - frame.properties.y, frame:getUsedHeight() + Helper.borderSize)
    return true
end

if menu.registerCallback then
    menu.registerCallback("createContextFrame_on_custom_mode", onContextMode, CALLBACK_ID)
    menu.registerCallback("refreshContextFrame_on_custom_mode", onContextMode, CALLBACK_ID)
    menu.registerCallback("onUpdate_on_end", function()
        if pendingEditBox and isOpen() then
            ActivateEditBox(pendingEditBox.id)
        end
        pendingEditBox = nil
    end, CALLBACK_ID)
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

RegisterEvent("gt.copyGTSettings", function(_, component)
    local ship = component and ConvertIDTo64Bit(component)
    if not ship or ship == 0 then
        return
    end
    local entry, reason = Model.copy(tostring(ship))
    if entry then
        AddUITriggeredEvent("GT_CopyToShip", "Copied", { source = ConvertStringToLuaID(entry.id) })
    else
        DebugError(string.format("[GT CopyToShip] copy from %s refused (text %s)", tostring(ship), tostring(reason)))
    end
end)

-- Gathers the target ships and asks MD for their facts; the window opens when they arrive. kind "clip" | "preset".
local function requestFacts(clicked, kind)
    editing = nil
    local ids = Model.targets(tostring(clicked), selectedShips())
    lastRequest = lastRequest + 1
    waiting = { request = lastRequest, ids = ids, kind = kind }
    local params = { request = lastRequest, count = #ids }
    for i, id in ipairs(ids) do
        params["ship" .. i] = ConvertStringToLuaID(id)
    end
    AddUITriggeredEvent("GT_CopyToShip", "Facts", params)
end

RegisterEvent("gt.pasteGTSettings", function(_, component)
    local clicked = component and ConvertIDTo64Bit(component)
    if not clicked or clicked == 0 then
        return
    end
    if not Model.clipboard() then
        -- The UI was reloaded since the copy: drop MD's Paste entry.
        AddUITriggeredEvent("GT_CopyToShip", "Clear", {})
        return
    end
    requestFacts(clicked, "clip")
end)

RegisterEvent("gt.applyGTPreset", function(_, component)
    local clicked = component and ConvertIDTo64Bit(component)
    if not clicked or clicked == 0 or Presets.count() == 0 then
        return
    end
    requestFacts(clicked, "preset")
end)

RegisterEvent("gt.copyToShipFacts", function(_, request)
    if not waiting or tonumber(request) ~= waiting.request then
        return
    end
    local ids, kind = waiting.ids, waiting.kind
    waiting = nil
    local facts = GetNPCBlackboard(GT_PlayerBridge.GetPlayerBlackboardId(), "$GT_CopyToShip_Facts")
    if Model.open(ids, type(facts) == "table" and facts or {}, kind) then
        openWindow()
    end
end)

RegisterEvent("gt.saveGTPreset", function()
    local clip = Model.clipboard()
    if not clip then
        AddUITriggeredEvent("GT_CopyToShip", "Clear", {})
        return
    end
    Model.close()
    editing = { kind = "save", text = clip.name }
    openWindow(MODE_SAVE)
end)

RegisterEvent("gt.copyToShipCreated", function(_, ship)
    if ship and Model.created(ship) then
        redraw()
    end
end)
