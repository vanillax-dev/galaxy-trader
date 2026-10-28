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
  host.render(frame, session, ctx)     build the info frame; ctx = { width, height, topRow }
  host.onRowSelected(session, rowdata) a row of the GT list became current
  host.onUnavailable(missing)          required capabilities are missing; nothing was installed
]]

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
    topRow = nil,
}

local function isOurMode()
    return state.menu.infoTableMode == Adapter.MODE
end

local function closeSession()
    local session = state.session
    if not session then
        return
    end
    state.session, state.dirty, state.topRow = nil, false, nil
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
        return
    end
    local m = state.menu
    if not state.session then
        state.generation = state.generation + 1
        state.session = state.generation
        state.host.onOpen(state.session)
    end
    state.dirty = false
    state.rendering = true
    local ctx = {
        width = m.infoTableWidth,
        height = Helper.viewHeight - m.infoTableOffsetY - m.borderOffset,
        topRow = state.topRow,
    }
    local ok, err = pcall(state.host.render, frame or m.infoFrame, state.session, ctx)
    state.rendering, state.topRow = false, nil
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
    if not state.dirty or not state.session then
        return
    end
    local m = state.menu
    if not isOurMode() or m.createInfoFrameRunning or m.noupdate then
        return
    end
    -- One attempt per invalidation: if native code declines to rebuild, the next one renders.
    state.dirty = false
    state.topRow = m.infoTable and GetTopRow(m.infoTable) or nil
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

--- Marks the session's view dirty. The rebuild happens later at the safe point, never here.
function Adapter.invalidate(session)
    if not state.session or session ~= state.session then
        return
    end
    state.dirty = true
    if state.rendering or state.caps.onUpdate_on_end or not isOurMode() then
        return
    end
    state.menu.refreshIF = getElapsedTime()
end

_G.GT_FleetMenuAdapter = Adapter
return Adapter
