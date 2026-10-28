-- Extra doubles for the fleet attention tests; loaded after fleet_ui.lua, fleet_qualification.lua and
-- fleet_actions.lua. MD side of md/gt_fleet_data.xml (GT_Fleet_ReadReasons): the recorded reason facts.

ConvertTimeString = function(seconds, format)
    assert(format == "%h:%M:%S", format)
    local s = math.floor(seconds)
    return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor((s % 3600) / 60), s % 60)
end

-- A snapshot row with activity, recorded reasons, qualification and action availability.
-- r: activity, noTrade = { reason, since, exact }, unreachable, disposal, training, qual, codes
function attShip(i, r)
    r = r or {}
    local row = actShip(i, r.codes)
    local q = qualShip(i, r.qual or "qualified")
    row.QualState, row.QualClass, row.QualPilotLevel = q.QualState, q.QualClass, q.QualPilotLevel
    row.QualRequiredLevel, row.QualResearchTier = q.QualRequiredLevel, q.QualResearchTier
    row.Activity = r.activity
    if r.noTrade then
        row.NoTradeReason, row.NoTradeSince = r.noTrade[1], r.noTrade[2]
        row.NoTradeSinceExact = r.noTrade[3] ~= false
    end
    row.OpUnreachable = r.unreachable or false
    row.OpCargoDisposal = r.disposal or false
    row.TrainingState = r.training
    return row
end

local function cellText(cell)
    local t = cell and cell.text
    if type(t) == "function" then t = t() end
    return t
end

-- Detail pane attention section as "label|value" lines (buttons as "[label]|note"), nil when absent.
function attentionLines()
    local detail = menu.infoFrame.tables[#menu.infoFrame.tables]
    local lines, inside = {}, false
    for _, row in ipairs(detail.rows) do
        local first = cellText(rawget(row, 1))
        if first == T(8790) and not inside then
            inside = true
        elseif inside then
            if first == T(8704) then break end
            local cell = rawget(row, 1)
            if cell and cell.button then
                lines[#lines + 1] = "[" .. (first or "") .. (cell.button.active == false and ":off" or "") .. "]|"
                    .. (cellText(rawget(row, 2)) or "")
            else
                lines[#lines + 1] = (first or "") .. "|" .. (cellText(rawget(row, 2)) or "")
            end
        end
    end
    return inside and lines or nil
end

-- Clicks the attention section's button with `label`.
function clickAttentionButton(label)
    local detail = menu.infoFrame.tables[#menu.infoFrame.tables]
    local inside = false
    for _, row in ipairs(detail.rows) do
        local cell = rawget(row, 1)
        local first = cellText(cell)
        if first == T(8790) then inside = true
        elseif inside and first == T(8704) then break
        elseif inside and cell.button and first == label then return cell.handlers.onClick() end
    end
    error("no attention button " .. label)
end

-- Attention column of the listed ships (the column before the check box while the filter is on).
function attentionColumn()
    local list = menu.infoFrame.tables[1]
    local found = {}
    for _, row in ipairs(list.rows) do
        if type(row.rowdata) == "table" and row.rowdata[1] == "gt_fleet_ship" then
            found[#found + 1] = cellText(rawget(row, list.cols - 1)) or ""
        end
    end
    return found
end

function listedNames()
    local names = {}
    for _, row in ipairs(shipRows()) do names[#names + 1] = row.cells[1] end
    return table.concat(names, ",")
end

function fmt(id, ...)
    local values = { ... }
    return (T(id):gsub("%%(%d)", function(n) return tostring(values[tonumber(n)]) end))
end
