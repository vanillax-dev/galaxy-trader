--[[
GalaxyTrader fleet screen - MapMenu entry
Composes FleetData (snapshots), FleetModel (fleet tab projection), FleetOverview (tabs, Pilots and Profit
projections), FleetView (rendering), FleetActions (ship actions), FleetBulkEdit (bulk edit),
FleetCopySettings ("Copy settings from...") and FleetMenuAdapter (MapMenu hosting). Holds the per-session view state only.
]]

local TXT = {
    sidebar = 8000, sidebarHelp = 8001, refreshFailed = 8609, stale = 8608, loading = 8604,
    selectionUnavailable = 8611, unavailable = 8612,
}

local T = GT_UI.text

local menu = Helper.getMenu("MapMenu")
if not menu then
    DebugError("[GT Fleet] MapMenu not found - fleet screen unavailable")
    return
end

local Data, Model, View, Adapter, Actions = GT_FleetData, GT_FleetModel, GT_FleetView, GT_FleetMenuAdapter, GT_FleetActions
local Bulk, Overview, CopySettings = GT_FleetBulkEdit, GT_FleetOverview, GT_FleetCopySettings
local view = Model.newView()
local overview = Overview.newView()
local renderedListVersion = view.listVersion
local renderedTab = overview.tab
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
    return { name = T(TXT.sidebar), icon = "gt_sidebar_fleet", helpOverlayID = "gt_fleet_sidebar",
             helpOverlayText = T(TXT.sidebarHelp) }
end

function host.onOpen(session)
    view = Model.newView()
    overview = Overview.newView()
    renderedListVersion, renderedTab = view.listVersion, overview.tab
    Data.open(session)
    Data.request(session)
end

function host.onClose(session)
    Actions.close(session)
    Bulk.close(session)
    CopySettings.close(session)
    Data.close(session)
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
        if CopySettings.view(session) then
            return false
        end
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

-- "Copy settings from..." intents. Only one of bulk edit and copy is open at a time. Open takes the
-- snapshot's ships as source candidates and preselects the ship open in the detail pane. Apply is
-- followed by one snapshot request, as the bulk edit's.
local function copyIntent(session, name, ...)
    if name == "open" then
        local snapshot = Data.view(session).snapshot
        if not snapshot or Bulk.editView(session) then
            return false
        end
        return CopySettings.open(session, (...), snapshot.ships, view.selectedId)
    elseif name == "source" then
        return CopySettings.chooseSource(session, ...)
    elseif name == "page" then
        return CopySettings.setPage(session, ...)
    elseif name == "apply" then
        if CopySettings.apply(session, ...) then
            Data.request(session)
            return true
        end
        return false
    elseif name == "close" then
        return CopySettings.closeCopy(session)
    end
    error("unknown copy intent " .. tostring(name))
end

function host.render(frame, session, ctx)
    local sameList = view.listVersion == renderedListVersion and overview.tab == renderedTab
    -- Qualification hidden (modifications effectively off): drop an active Unqualified filter first, so
    -- the list is never left filtered by something that is not shown. Bumps listVersion when it clears.
    local state = Data.view(session)
    if Model.syncQualification(view, state) then
        sameList = false
    end
    Model.syncOrder(view, state)
    renderedListVersion, renderedTab = view.listVersion, overview.tab
    View.render(frame, Model.project(state, view), {
        width = ctx.width,
        height = ctx.height,
        topRow = sameList and ctx.topRow or nil,
        frameborder = ctx.frameborder,
        iconSize = ctx.iconSize,
        tab = overview.tab,
        onTab = function(tab)
            if Overview.setTab(overview, tab) then
                Adapter.invalidate(session)
            end
        end,
        pilots = Overview.projectPilots(state, overview),
        profit = Overview.projectProfit(state, overview),
        onPilotSort = function(column)
            if Overview.setPilotSort(overview, column) then
                renderedTab = nil
                Adapter.invalidate(session)
            end
        end,
        onProfitSort = function(ranking, column)
            if Overview.setProfitSort(overview, ranking, column) then
                renderedTab = nil
                Adapter.invalidate(session)
            end
        end,
        onPilotMark = function(pilotId, on)
            if Overview.setPilotMarked(overview, pilotId, on) then
                Adapter.invalidate(session)
            end
        end,
        onPilotFilter = function(fit)
            if Overview.setPilotFilter(overview, fit) then
                renderedTab = nil
                Adapter.invalidate(session)
            end
        end,
        onPilotStatus = function(status)
            if Overview.setPilotStatus(overview, status) then
                renderedTab = nil
                Adapter.invalidate(session)
            end
        end,
        onPilotClear = function()
            if Overview.clearPilotMarks(overview) then
                Adapter.invalidate(session)
            end
        end,
        -- The existing pilot exchange planner (ui/gt_context_redistribute.lua) opens its own plan overlay.
        onPilotExchange = function(shipIds)
            local ships
            if shipIds then
                ships = {}
                for i, id in ipairs(shipIds) do
                    ships[i] = ConvertStringTo64Bit(id)
                end
            end
            GT_PilotExchangePlan.requestForShips(ships)
        end,
        -- The GT rename dialog (ui/gt_context_rename.lua) with an explicit ship list, never the map selection.
        onBulkRename = function(shipIds)
            local ships = {}
            for i, id in ipairs(shipIds) do
                ships[i] = ConvertStringTo64Bit(id)
            end
            menu.openGTRenameContext(ships[1], nil, false, ships)
        end,
        notices = notices,
        status = function() return statusLine(session) end,
        onRefresh = function()
            Model.resort(view)
            Data.request(session)
        end,
        onShowMap = jump(session, Adapter.showOnMap),
        -- One snapshot request after the rename shows the new name on every ship of the fleet.
        onRenameFleet = function(commanderId, name)
            Adapter.renameFleet(commanderId, name)
            Data.request(session)
        end,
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
        copy = function() return CopySettings.view(session) end,
        onCopy = function(name, ...)
            if copyIntent(session, name, ...) then
                Adapter.invalidate(session)
            end
        end,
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
    elseif rowdata[1] == View.PILOT_TAG and Overview.setPilotSelected(overview, rowdata[2]) then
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
        notices[#notices + 1] = T(TXT.selectionUnavailable, "ic_onRowChanged")
    end
    Data.setListener(Adapter.invalidate)
end
