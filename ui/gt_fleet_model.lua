--[[
GalaxyTrader fleet screen - FleetModel
Pure projection of a FleetData session state plus view state into ordered rows and the
selected ship. Selection is held by ship identity, never by row index. No engine calls.
]]

local FleetModel = {}

function FleetModel.newView()
    return { selectedId = nil }
end

--- Returns true when the selection changed.
function FleetModel.select(view, shipId)
    if view.selectedId == shipId then
        return false
    end
    view.selectedId = shipId
    return true
end

local function before(a, b)
    local an, bn = string.lower(a.name), string.lower(b.name)
    if an ~= bn then
        return an < bn
    end
    if a.idcode ~= b.idcode then
        return a.idcode < b.idcode
    end
    return a.id < b.id
end

--[[
Projection:
  status        "loading" | "error" | "empty" | "ready"
  error         FleetData error code of the latest reply ("malformed" | "unsupported"), or nil
  rows          snapshot rows in display order (shared read-only rows)
  selected      row of the selected ship, or nil
  selectedGone  a ship was selected but is not in the accepted snapshot
]]
function FleetModel.project(state, view)
    local projection = { status = state.status, error = state.error, rows = {} }
    local snapshot = state.snapshot
    if not snapshot then
        return projection
    end
    for i, row in ipairs(snapshot.ships) do
        projection.rows[i] = row
    end
    table.sort(projection.rows, before)
    projection.status = (#projection.rows == 0) and "empty" or "ready"
    if view.selectedId then
        projection.selected = snapshot.byId[view.selectedId]
        projection.selectedGone = projection.selected == nil
    end
    return projection
end

_G.GT_FleetModel = FleetModel
return FleetModel
