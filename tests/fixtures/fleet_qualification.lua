-- Extra doubles for the fleet qualification tests; loaded after fleet_ui.lua.
-- MD side of md/gt_fleet_data.xml: the per-ship qualification facts, the effective flag in the
-- snapshot header and the settings-changed notification.

-- A snapshot row with its qualification facts as md.GT_Fleet_Data publishes them. `q` overrides
-- single keys (a nil value leaves the key out, like an MD table without it).
function qualShip(i, state, q, o)
    local row = mdShip(i, o)
    local facts = { State = state, Class = "m", PilotLevel = 4, RequiredLevel = 4, ResearchTier = 0 }
    for k, v in pairs(q or {}) do facts[k] = (v ~= false) and v or nil end
    if state == "unknown_pilot" then facts.Class, facts.PilotLevel, facts.RequiredLevel = nil, nil, nil end
    if state == "unknown_class" then facts.Class, facts.RequiredLevel = nil, nil end
    row.QualState, row.QualClass, row.QualPilotLevel = facts.State, facts.Class, facts.PilotLevel
    row.QualRequiredLevel, row.QualResearchTier = facts.RequiredLevel, facts.ResearchTier
    return row
end

-- Answers the outstanding request with the header flag set.
function respondMods(rows, effective, reason)
    respond(rows, { ModificationsEffective = effective,
                    ModificationsReason = reason or (effective and "enabled" or "toggle_off") })
end

-- The settings menu changed the toggle / vanilla-XP-only mode: MD publishes the new effective state.
function settingsChanged(effective, reason)
    board["$GT_FleetModifications"] = { Effective = effective,
                                        ReasonCode = reason or (effective and "enabled" or "toggle_off") }
    raise("gt.fleetModificationsChanged")
end

function selectShip(i)
    rowChanged({ "gt_fleet_ship", shipRows()[i].id })
    tick(2)
end

local function cellText(cell)
    local t = cell and cell.text
    if type(t) == "function" then t = t() end
    return t
end

-- Badge column texts of the listed ships (column 4 while qualification is shown), nil when absent.
function badges()
    local found = {}
    for _, row in ipairs(menu.infoFrame.tables[1].rows) do
        if type(row.rowdata) == "table" and row.rowdata[1] == "gt_fleet_ship" then
            found[#found + 1] = menu.infoFrame.tables[1].cols == 5 and (cellText(rawget(row, 4)) or "") or nil
        end
    end
    return found
end

function listColumns() return menu.infoFrame.tables[1].cols end

-- The detail table's qualification section as "label: value" lines, or nil when it is not shown.
function qualificationLines(header)
    local detail = menu.infoFrame.tables[#menu.infoFrame.tables]
    local lines, inside = {}, false
    for _, row in ipairs(detail.rows) do
        local first = cellText(rawget(row, 1))
        if first == header then
            inside = true
        elseif inside then
            if rawget(row, 1) and rawget(row, 1).button then break end
            if first == "Ship actions" then break end
            lines[#lines + 1] = (first or "") .. "|" .. (cellText(rawget(row, 2)) or "")
        end
    end
    return inside and lines or nil
end
