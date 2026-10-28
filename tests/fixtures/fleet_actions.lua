-- Extra doubles for the fleet action tests; loaded after fleet_ui.lua.
-- MD side of md/gt_fleet_actions.xml: the reply to a launch request.

ALL_OK = { Diagnose = "ok", Academy = "ok", Rename = "ok", Promote = "ok", Exchange = "ok" }

-- A snapshot row as md.GT_Fleet_Data publishes it, with the action availability codes.
function actShip(i, codes, o)
    local row = mdShip(i, o)
    codes = codes or ALL_OK
    for _, key in ipairs({ "Diagnose", "Academy", "Rename", "Promote", "Exchange" }) do
        row["Act" .. key] = codes[key] -- missing stays missing (unknown availability)
    end
    return row
end

function selectShip(i)
    rowChanged({ "gt_fleet_ship", shipRows()[i].id })
    tick(2)
end

-- Launch requests sent to MD.
function launches()
    local found = {}
    for _, e in ipairs(uiEvents) do
        if e.screen == "gt_fleet_action" then found[#found + 1] = e end
    end
    return found
end

local function cellText(cell)
    local t = cell and cell.text
    if type(t) == "function" then t = t() end
    return t
end

-- The action row of the detail pane whose button carries `label`.
function actionRow(label)
    for _, t in ipairs(menu.infoFrame.tables) do
        for _, row in ipairs(t.rows) do
            local cell = rawget(row, 1)
            if cell and cell.button and cellText(cell) == label then
                local note = rawget(row, 2)
                return { active = cell.button.active ~= false, note = cellText(note) or "", click = cell.handlers.onClick }
            end
        end
    end
    return nil
end

function respondAction(request, outcome, reason)
    board["$GT_FleetActionResult"] = { Request = request, Outcome = outcome, Reason = reason }
    raise("gt.fleetActionResult", request)
end
