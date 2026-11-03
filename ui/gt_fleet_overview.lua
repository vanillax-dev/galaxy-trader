--[[
GalaxyTrader fleet screen - FleetOverview
Tab state of the fleet screen and the projections of the Pilots and Profit tabs over the accepted snapshot
(FleetData). Pure: no engine calls, no rendering, no data access.

  newView()                  tab "fleet", pilots sorted by level and rankings by profit (highest first)
  setTab(view, tab)          "fleet" | "pilots" | "profit"; true when it changed
  setPilotSort(view, column) "name" | "level" | "profit"; the same column again flips the direction
  setPilotMarked(view, pilotId, on), clearPilotMarks(view)  pilots marked for a pilot exchange
  setPilotFilter(view, fit)  nil | "unqualified" | "overqualified"; applies only while qualification is shown
  setProfitSort(view, ranking, column)  ranking "ships" | "wares", column "name" | "profit" | "trades"
  projectPilots(state, view) { status, error, rows, sort, marked = { ids, ships }, qualification }; marked.ships
                             lists the current ship of every marked pilot that has one (filtered out or not);
                             qualification = { shown, filter, fit = { [row] = fit }, counts = { [fit] = n } }
  projectProfit(state, view) { status, error, summary, ships, wares, sort = { ships, wares } }
]]

local Overview = { TABS = { fleet = true, pilots = true, profit = true } }

function Overview.newView()
    return {
        tab = "fleet",
        pilotSort = { column = "level", descending = true },
        pilotMarked = {},
        pilotFilter = nil,
        profitSort = { ships = { column = "profit", descending = true }, wares = { column = "profit", descending = true } },
    }
end

function Overview.setPilotMarked(view, pilotId, on)
    on = on or nil
    if view.pilotMarked[pilotId] == on then
        return false
    end
    view.pilotMarked[pilotId] = on
    return true
end

local FITS = { unqualified = true, overqualified = true }

function Overview.setPilotFilter(view, fit)
    assert(fit == nil or FITS[fit], "unknown pilot filter " .. tostring(fit))
    if view.pilotFilter == fit then
        return false
    end
    view.pilotFilter = fit
    return true
end

-- How a pilot fits the ship they fly, from that ship's qualification facts (MD's thresholds): "unqualified"
-- below the first bonus tier of the class, "overqualified" at or above the first tier of the next larger class
-- (they could carry a bigger ship), nil otherwise or without a ship / known facts.
local function pilotFit(pilot, snapshot)
    local ship = pilot.shipId and snapshot.byId[pilot.shipId]
    local q = ship and ship.qualification
    if not q or not q.state then
        return nil
    end
    if q.state == "unqualified" then
        return "unqualified"
    end
    if q.state == "qualified" and q.nextLevel and q.pilotLevel >= q.nextLevel then
        return "overqualified"
    end
    return nil
end

function Overview.clearPilotMarks(view)
    if next(view.pilotMarked) == nil then
        return false
    end
    view.pilotMarked = {}
    return true
end

function Overview.setTab(view, tab)
    assert(Overview.TABS[tab], "unknown fleet screen tab " .. tostring(tab))
    if view.tab == tab then
        return false
    end
    view.tab = tab
    return true
end

-- Pilots whose name the registry did not record sort as unnamed (nil) rows.
local function nameKey(row)
    return row.name and string.lower(row.name)
end

local PILOT_KEYS = {
    name = nameKey,
    level = function(row) return row.level end,
    profit = function(row) return row.profit end,
}

function Overview.setPilotSort(view, column)
    assert(PILOT_KEYS[column], "unknown pilot sort column " .. tostring(column))
    local sort = view.pilotSort
    if sort.column == column then
        sort.descending = not sort.descending
    else
        view.pilotSort = { column = column, descending = column ~= "name" }
    end
    return true
end

-- Compares one key; nil (not recorded) follows in either direction. Returns nil on a tie.
local function before(ka, kb, descending)
    if ka == kb then
        return nil
    elseif ka == nil then
        return false
    elseif kb == nil then
        return true
    end
    if descending then
        return ka > kb
    end
    return ka < kb
end

-- Sort key, then name, then id (pilots without a live entity carry none).
local function comparator(key, descending)
    return function(a, b)
        local result = before(key(a), key(b), descending)
        if result == nil then
            result = before(nameKey(a), nameKey(b), false)
        end
        if result == nil then
            result = before(a.id, b.id, false)
        end
        return result == true
    end
end

local function sorted(list, key, descending)
    local rows = {}
    for i, row in ipairs(list) do
        rows[i] = row
    end
    table.sort(rows, comparator(key, descending))
    return rows
end

local function notReady(state)
    return { status = state.status, error = state.error }
end

function Overview.projectPilots(state, view)
    if state.status ~= "ready" then
        return notReady(state)
    end
    local sort = view.pilotSort
    local all = sorted(state.snapshot.pilots, PILOT_KEYS[sort.column], sort.descending)
    local shown = state.modifications ~= nil and state.modifications.effective == true
    local filter = shown and view.pilotFilter or nil
    local fit, counts, rows, ships = {}, { unqualified = 0, overqualified = 0 }, {}, {}
    for _, row in ipairs(all) do
        local f = shown and pilotFit(row, state.snapshot) or nil
        if f then
            fit[row], counts[f] = f, counts[f] + 1
        end
        if not filter or f == filter then
            rows[#rows + 1] = row
        end
        if row.id and view.pilotMarked[row.id] and row.shipId then
            ships[#ships + 1] = row.shipId
        end
    end
    return { status = "ready", rows = rows, sort = sort, marked = { ids = view.pilotMarked, ships = ships },
             qualification = { shown = shown, filter = filter, fit = fit, counts = counts } }
end

local RANKING_KEYS = {
    name = nameKey,
    profit = function(row) return row.profit end,
    trades = function(row) return row.trades end,
}

function Overview.setProfitSort(view, ranking, column)
    assert(view.profitSort[ranking] and RANKING_KEYS[column], "unknown profit sort " .. tostring(ranking) .. "/" .. tostring(column))
    local sort = view.profitSort[ranking]
    if sort.column == column then
        sort.descending = not sort.descending
    else
        view.profitSort[ranking] = { column = column, descending = column ~= "name" }
    end
    return true
end

-- Fleet summary over the listed GT ships: sums of the recorded lifetime statistics; the average is nil without
-- a recorded trade.
function Overview.projectProfit(state, view)
    if state.status ~= "ready" then
        return notReady(state)
    end
    local snapshot = state.snapshot
    local recorded, profit, trades = {}, 0, 0
    for _, ship in ipairs(snapshot.ships) do
        if ship.profit ~= nil then
            recorded[#recorded + 1] = ship
            profit, trades = profit + ship.profit, trades + ship.trades
        end
    end
    local sort = view.profitSort
    return {
        status = "ready",
        summary = { ships = #snapshot.ships, profit = profit, trades = trades,
                    average = trades > 0 and profit / trades or nil },
        ships = sorted(recorded, RANKING_KEYS[sort.ships.column], sort.ships.descending),
        wares = sorted(snapshot.wares, RANKING_KEYS[sort.wares.column], sort.wares.descending),
        sort = sort,
    }
end

_G.GT_FleetOverview = Overview
return Overview
