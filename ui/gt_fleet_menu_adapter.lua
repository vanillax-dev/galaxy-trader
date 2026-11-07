--[[
GalaxyTrader fleet screen - FleetMenuAdapter
Hosts one GT info-table mode inside the native MapMenu through UI Extensions callbacks.
Owns capability detection, callback registration, session open/close and the single safe
refresh point. Native code keeps frame display, focus, navigation, planned-order guards and
cleanup; nothing native is replaced.

Hooks (feature-detected with menu.uix_isCallbackSupported, registered once with stable ids):
  required  createSideBar_on_start, createInfoFrame_on_menu_infoTableMode
  optional  buttonToggleObjectList_on_start  session ends when the player leaves the mode
            on_menu_cleanup                  session ends when the map closes
            onUpdate_on_end                  refresh point after the native update; without it
                                             invalidation schedules the native menu.refreshIF
            ic_onRowChanged                  row selection is forwarded to the host

Host contract (install(menu, host)):
  host.entry()                         sidebar entry fields (name, icon, helpOverlayID, helpOverlayText)
  host.onOpen(session)                 a new view session starts (first render of the mode)
  host.onClose(session)                the session ended; later data for it must be ignored
  host.render(frame, session, ctx)     build the info frame; ctx = { width, height, topRow, frameborder, iconSize }
  host.onRowSelected(session, rowdata) a row of the GT list became current
  host.onUnavailable(missing)          required capabilities are missing; nothing was installed

No automatic rebuilds: while the fleet screen is shown the adapter holds menu.noupdate, so the native
update never rebuilds it (only the player's own actions do); leaving the mode releases it.
Editing guard: while a text input of the frame has focus or a dropdown is open (Adapter.setEditing),
invalidations only mark the view dirty. That one pending rebuild runs when editing ends. A render ends
editing, because the rebuilt input is not focused.

Native navigation (ticket 05), both through code the native MapMenu already runs:
  Adapter.showOnMap(shipId)   C.SetFocusMapComponent on the map holomap (the call every native Show on
                              map button makes); the fleet screen stays open
  Adapter.openOrders(shipId)  menu.handlePlannedDefaultOrder (native discard question for an outstanding
                              planned default order), then menu.openDetails on the order queue tab.
                              The fleet session stays alive, so returning through the sidebar restores
                              selection and rows without a new collection.
  Adapter.renameFleet(commanderId, name)  C.SetFleetName on the top-level fleet commander, the call the
                              native Rename Fleet menu makes; it also works for a fleet attached to a
                              station, which the native menu does not offer.
All return false when nothing was done (ship gone or not orderable), so the caller can refresh.
]]

local ffi = require("ffi")
local C = ffi.C
pcall(ffi.cdef, "typedef uint64_t UniverseID;")
ffi.cdef[[
    void SetFleetName(UniverseID controllableid, const char* fleetname);
    void SetFocusMapComponent(UniverseID holomapid, UniverseID componentid, bool resetplayerpan);
    void SetMapStationInfoBoxMargin(UniverseID holomapid, const char* margin, uint32_t width);
]]

local CONTEXT_BORDER = 5 -- menu_map config.contextBorder

-- The native info panel is as wide as the player-info column, too narrow for the fleet table. The fleet
-- frame doubles it, leaving room for the right-hand info panel. menu.infoTableWidth itself is not changed:
-- other info modes and native context menus read it.
local function frameWidth(m)
    local available = Helper.viewWidth - m.infoTableOffsetX - Helper.playerInfoConfig.width
        - Helper.minorPanelSpacing - 2 * m.borderOffset
    return math.max(m.infoTableWidth, math.min(2 * m.infoTableWidth, math.floor(available)))
end

local Adapter = {
    MODE = "gt_fleet", -- must not contain "objectlist" or "propertyowned" (UIX matches those by substring)
    REQUIRED = { "createSideBar_on_start", "createInfoFrame_on_menu_infoTableMode" },
    OPTIONAL = { "buttonToggleObjectList_on_start", "on_menu_cleanup", "onUpdate_on_end", "ic_onRowChanged" },
}

local IDS = {
    createSideBar_on_start = "gt_fleet_sidebar",
    createInfoFrame_on_menu_infoTableMode = "gt_fleet_infoframe",
    buttonToggleObjectList_on_start = "gt_fleet_toggle",
    on_menu_cleanup = "gt_fleet_cleanup",
    onUpdate_on_end = "gt_fleet_update",
    ic_onRowChanged = "gt_fleet_rowchanged",
}

local state = {
    menu = nil,
    host = nil,
    caps = {},
    session = nil,
    generation = 0,
    dirty = false,
    rendering = false,
    editing = false,
    holdsNoUpdate = false,
}

local function isOurMode()
    return state.menu.infoTableMode == Adapter.MODE
end

-- The fleet screen never rebuilds on its own: while it is shown, menu.noupdate stops every automatic native
-- rebuild (the right panel's order queue watch, input mode changes). Each render sets it again, since native
-- code clears it after sliders and context menus. Only a flag this adapter set is cleared again.
local function holdNativeRefresh(hold)
    local m = state.menu
    if hold and not m.noupdate then
        m.noupdate, state.holdsNoUpdate = true, true
    elseif not hold and state.holdsNoUpdate then
        m.noupdate, state.holdsNoUpdate = false, false
    end
end

local function setInputActive(active)
    state.editing = active
end

local function closeSession()
    local session = state.session
    if not session then
        return
    end
    setInputActive(false)
    holdNativeRefresh(false)
    state.session, state.dirty = nil, false
    state.host.onClose(session)
end

local function onSideBar(config)
    local bar = config and config.leftBar
    if type(bar) ~= "table" then
        return
    end
    local insertAt = #bar + 1
    for i, entry in ipairs(bar) do
        if entry.mode == Adapter.MODE then
            return
        end
        if entry.mode == "info" then
            insertAt = i + 1
        end
    end
    local entry = state.host.entry()
    entry.mode = Adapter.MODE
    table.insert(bar, insertAt, { spacing = true })
    table.insert(bar, insertAt + 1, entry)
end

local function onInfoFrame(frame)
    if not isOurMode() then
        holdNativeRefresh(false)
        return
    end
    local m = state.menu
    -- Native menu.refreshInfoFrame stores the list's top row in menu.settoprow before every rebuild, whoever
    -- asked for it (this adapter, the order queue watch of the right panel, other menus); every native info
    -- mode consumes and clears it. On the first render of a session it belongs to the previous mode.
    local topRow = m.settoprow
    m.settoprow = nil
    if not state.session then
        state.generation = state.generation + 1
        state.session = state.generation
        state.host.onOpen(state.session)
        topRow = nil
    end
    state.dirty = false
    setInputActive(false)
    state.rendering = true
    frame = frame or m.infoFrame
    local width = frameWidth(m)
    frame.properties.width = width
    if m.holomap and m.holomap ~= 0 then
        C.SetMapStationInfoBoxMargin(m.holomap, "left", m.infoTableOffsetX + width + CONTEXT_BORDER)
    end
    -- The panel border every native left-panel mode draws (menu_map createObjectList / createInfoSubmenu).
    local border = frame:addFrameBorder(Adapter.MODE, {
        offset = 0,
        active = m.panelState.leftmenu,
        color = Helper.getFrameBorderColor(m, m.panelState.leftmenu, m.panelPins.leftmenu),
        linewidth = Helper.getFrameBorderLineWidth(m, m.panelState.leftmenu),
    })
    Helper.setFrameBorderIcon(m, border, "left", m.sideBarWidth / 2)
    local ctx = {
        width = width,
        height = Helper.viewHeight - m.infoTableOffsetY - m.borderOffset,
        topRow = topRow,
        frameborder = border.id,
        iconSize = m.sideBarWidth,
    }
    local ok, err = pcall(state.host.render, frame, state.session, ctx)
    state.rendering = false
    holdNativeRefresh(true)
    if not ok then
        DebugError("[GT Fleet] render failed: " .. tostring(err))
    end
end

local function onToggle()
    if state.session and isOurMode() then
        closeSession()
    end
end

local function onUpdateEnd()
    if state.holdsNoUpdate and not isOurMode() then
        holdNativeRefresh(false) -- left the fleet screen without closing the session (Open orders, map details)
    end
    if not state.dirty or not state.session or state.editing then
        return
    end
    local m = state.menu
    -- A noupdate this adapter holds stops native rebuilds, not the player's own.
    if not isOurMode() or m.createInfoFrameRunning or (m.noupdate and not state.holdsNoUpdate) then
        return
    end
    -- One attempt per invalidation: if native code declines to rebuild, the next one renders.
    state.dirty = false
    m.refreshInfoFrame()
end

local function onRowChanged(_, rowdata)
    if state.session and isOurMode() and type(rowdata) == "table" then
        state.host.onRowSelected(state.session, rowdata)
    end
end

local HANDLERS = {
    createSideBar_on_start = onSideBar,
    createInfoFrame_on_menu_infoTableMode = onInfoFrame,
    buttonToggleObjectList_on_start = onToggle,
    on_menu_cleanup = closeSession,
    onUpdate_on_end = onUpdateEnd,
    ic_onRowChanged = onRowChanged,
}

--- Installs once. Returns the capability table, or nil when required capabilities are missing.
function Adapter.install(menu, host)
    if state.menu then
        return state.caps
    end
    local missing = {}
    local canDetect = type(menu.registerCallback) == "function" and type(menu.uix_isCallbackSupported) == "function"
    if not canDetect then
        missing[1] = "uix_isCallbackSupported"
    else
        for _, name in ipairs(Adapter.REQUIRED) do
            if not menu.uix_isCallbackSupported(name) then
                missing[#missing + 1] = name
            end
        end
    end
    if #missing > 0 then
        host.onUnavailable(missing)
        return nil
    end
    state.menu, state.host = menu, host
    for _, list in ipairs({ Adapter.REQUIRED, Adapter.OPTIONAL }) do
        for _, name in ipairs(list) do
            if menu.uix_isCallbackSupported(name) then
                state.caps[name] = true
                menu.registerCallback(name, HANDLERS[name], IDS[name])
            end
        end
    end
    return state.caps
end

-- The native id of a ship the engine still reports as operational, or nil.
local function liveShip(shipId)
    local id = ConvertStringTo64Bit(shipId)
    if IsComponentOperational(id) then
        return id
    end
    return nil
end

-- Runs a native call; an error is logged and reported as "nothing done" instead of reaching the frame.
local function guarded(label, fn)
    local ok, result = pcall(fn)
    if not ok then
        DebugError("[GT Fleet] " .. label .. " failed: " .. tostring(result))
        return false
    end
    return result
end

function Adapter.showOnMap(shipId)
    local m = state.menu
    local id = liveShip(shipId)
    if not id or not m.holomap or m.holomap == 0 then
        return false
    end
    return guarded("show on map", function()
        C.SetFocusMapComponent(m.holomap, id, true)
        return true
    end)
end

function Adapter.renameFleet(commanderId, name)
    local id = liveShip(commanderId)
    if not id then
        return false
    end
    return guarded("rename fleet", function()
        C.SetFleetName(id, name)
        return true
    end)
end

function Adapter.openOrders(shipId, confirmed)
    local m = state.menu
    local id = liveShip(shipId)
    if not id then
        return false
    end
    return guarded("open orders", function()
        -- A false answer means the native discard question is showing; its confirmation re-enters here.
        if not m.handlePlannedDefaultOrder("left", confirmed, function() Adapter.openOrders(shipId, true) end) then
            return true
        end
        if not m.isInfoModeValidFor(id, "orderqueue") then
            return false
        end
        holdNativeRefresh(false) -- the native order queue updates itself again
        m.infoMode.left = "orderqueue"
        m.openDetails(id)
        return true
    end)
end

-- Without onUpdate_on_end the native menu.refreshIF is the refresh point; with it, onUpdateEnd is.
local function scheduleRebuild()
    if state.rendering or state.editing or state.caps.onUpdate_on_end or not isOurMode() then
        return
    end
    -- The native refresh point honours noupdate: release the hold for this one rebuild (the render sets it again).
    holdNativeRefresh(false)
    state.menu.refreshIF = getElapsedTime()
end

--- Marks the session's view dirty. The rebuild happens later at the safe point, never here.
function Adapter.invalidate(session)
    if not state.session or session ~= state.session then
        return
    end
    state.dirty = true
    scheduleRebuild()
end

--- A text input of the frame gained focus or a dropdown opened (true); focus lost or the dropdown closed
--- (false). Ending it releases the pending rebuild.
function Adapter.setEditing(session, editing)
    if not state.session or session ~= state.session then
        return
    end
    setInputActive(editing)
    if not editing and state.dirty then
        scheduleRebuild()
    end
end

_G.GT_FleetMenuAdapter = Adapter
return Adapter
