--[[
GalaxyTrader fleet screen - MapMenu entry
Composes FleetData (snapshots), FleetModel (projection), FleetView (rendering), FleetActions (ship
actions), FleetBulkEdit (bulk edit) and FleetMenuAdapter (MapMenu hosting). Holds the per-session view
state only.
]]

local PAGE = 77000
local TXT = {
    sidebar = 8000, sidebarHelp = 8001, refreshFailed = 8609, stale = 8608, loading = 8604,
    selectionUnavailable = 8611, unavailable = 8612,
}

local function T(id)
    return GT_UI.safeReadText(PAGE, id)
end

local function format1(id, value)
    return (string.gsub(T(id), "%%1", function() return value end))
end

local menu = Helper.getMenu("MapMenu")
if not menu then
    DebugError("[GT Fleet] MapMenu not found - fleet screen unavailable")
    return
end

local Data, Model, View, Adapter, Actions = GT_FleetData, GT_FleetModel, GT_FleetView, GT_FleetMenuAdapter, GT_FleetActions
local Bulk = GT_FleetBulkEdit
local view = Model.newView()
local renderedListVersion = view.listVersion
local notices = {}

local function statusLine(session)
    local state = Data.view(session)
    if state.status ~= "ready" then
        return ""
    end
    if state.pending then
        return T(TXT.loading)
    end
    if state.error then
        return T(TXT.refreshFailed)
    end
    if Data.age(state.snapshot) > Data.STALE_AFTER then
        return T(TXT.stale)
    end
    return ""
end

local host = {}

function host.entry()
    return { name = T(TXT.sidebar), icon = "mapst_ol_fleets", helpOverlayID = "gt_fleet_sidebar",
             helpOverlayText = T(TXT.sidebarHelp) }
end

-- Per-frame handler, attached only while a session is open: bounded refresh of stale data
-- (FleetData.refreshIfStale requests at most once per STALE_AFTER).
local openSession
local function onUpdate()
    Data.refreshIfStale(openSession)
end

function host.onOpen(session)
    view = Model.newView()
    renderedListVersion = view.listVersion
    Data.open(session)
    Data.request(session)
    if not openSession then
        SetScript("onUpdate", onUpdate)
    end
    openSession = session
end

function host.onClose(session)
    Actions.close(session)
    Bulk.close(session)
    Data.close(session)
    if openSession == session then
        RemoveScript("onUpdate", onUpdate)
        openSession = nil
    end
end

-- A jump that did nothing means the ship is no longer there: collect a fresh snapshot (bounded to one
-- outstanding request) so the list and the selected-ship line catch up.
local function jump(session, go)
    return function(shipId)
        if not go(shipId) then
            Data.request(session)
        end
    end
end

-- The snapshot an action is judged against: the latest accepted one of the session.
local function launchAction(session, shipId, actionId)
    local snapshot = Data.view(session).snapshot
    local row = snapshot and snapshot.byId[shipId]
    if row and Actions.launch(session, row, actionId, snapshot) then
        Adapter.invalidate(session)
    end
end

-- Bulk edit intents. Apply is followed by one snapshot request so the list shows the new state.
local function editIntent(session, name, ...)
    if name == "open" then
        return Bulk.openEdit(session, ...)
    elseif name == "value" then
        return Bulk.setEditValue(session, ...)
    elseif name == "page" then
        return Bulk.setEditPage(session, ...)
    elseif name == "apply" then
        if Bulk.applyEdit(session, ...) then
            Data.request(session)
            return true
        end
        return false
    elseif name == "close" then
        return Bulk.closeEdit(session)
    end
    error("unknown edit intent " .. tostring(name))
end

function host.render(frame, session, ctx)
    local sameList = view.listVersion == renderedListVersion
    -- Qualification hidden (modifications effectively off): drop an active Unqualified filter first, so
    -- the list is never left filtered by something that is not shown. Bumps listVersion when it clears.
    local state = Data.view(session)
    if Model.syncQualification(view, state) then
        sameList = false
    end
    Model.syncOrder(view, state)
    renderedListVersion = view.listVersion
    View.render(frame, Model.project(state, view), {
        width = ctx.width,
        height = ctx.height,
        topRow = sameList and ctx.topRow or nil,
        notices = notices,
        status = function() return statusLine(session) end,
        onRefresh = function()
            Model.resort(view)
            Data.request(session)
        end,
        onShowMap = jump(session, Adapter.showOnMap),
        onOpenOrders = jump(session, function(shipId) return Adapter.openOrders(shipId) end),
        onIntent = function(name, ...)
            if Model[name](view, ...) then
                Adapter.invalidate(session)
            end
        end,
        onEditing = function(editing) Adapter.setEditing(session, editing) end,
        actions = function(row) return Actions.describe(row, Data.view(session).snapshot) end,
        onAction = function(shipId, actionId) launchAction(session, shipId, actionId) end,
        edit = function() return Bulk.editView(session) end,
        onEdit = function(name, ...)
            if editIntent(session, name, ...) then
                Adapter.invalidate(session)
            end
        end,
    })
end

function host.onRowSelected(session, rowdata)
    if rowdata[1] == View.ROW_TAG and Model.select(view, rowdata[2]) then
        Adapter.invalidate(session)
    end
end

function host.onUnavailable(missing)
    local names = table.concat(missing, ", ")
    DebugError("[GT Fleet] fleet screen not installed, missing UI Extensions callbacks: " .. names)
    AddUITriggeredEvent("gt_fleet_ui", "Unavailable", names)
end

local caps = Adapter.install(menu, host)
if caps then
    if not caps.ic_onRowChanged then
        notices[#notices + 1] = format1(TXT.selectionUnavailable, "ic_onRowChanged")
    end
    Data.setListener(Adapter.invalidate)
    Actions.setListener(Adapter.invalidate)
end
