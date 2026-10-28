-- Engine doubles for ui/gt_context_redistribute.lua (pilot exchange planner and preview).
-- Ships are plain numbers. shipsById[id] = { idcode, name, class = "ship_s".."ship_xl",
-- order, commander, subordinates, pilot, level }; the GT pilot data bridge reports `level`.

board, events, uiEvents, errors = {}, {}, {}, {}
shipsById, overlay, elapsed = {}, nil, 100

local C = {}
C.IsComponentClass = function(id, class)
    local ship = shipsById[tonumber(id)]
    return ship ~= nil and (class == "ship" or ship.class == class)
end
C.GetDefaultOrder = function(buf, id)
    local ship = shipsById[tonumber(id)]
    if not ship then return false end
    buf.orderdef = ship.order
    return true
end
C.GetNumOrders = function() return 1 end
C.GetOrders = function() return 0 end
C.GetPlayerOccupiedShipID = function() return 0 end
package.preload.ffi = function()
    return { C = C, cdef = function() end, new = function() return {} end, string = function(v) return v end }
end

ConvertIDTo64Bit = function(v) return tonumber(tostring(v)) end
ConvertStringTo64Bit = function(v) return tonumber(tostring(v)) end
ConvertStringToLuaID = function(v) return tonumber(tostring(v)) end
GetComponentData = function(id, key)
    local ship = shipsById[tonumber(id)]
    if not ship then return nil end
    if key == "assignedpilot" then return ship.pilot end
    if key == "isplayerowned" then return true end
    return ship[key]
end
GetSubordinates = function(id) return (shipsById[tonumber(id)] or {}).subordinates or {} end
GetCommander = function(id) return (shipsById[tonumber(id)] or {}).commander end

GT_PlayerBridge = { GetPlayerBlackboardId = function() return "player" end, IsDebugLoggingEnabled = function() return false end }
GetNPCBlackboard = function(player, key) assert(player == "player"); return board[key] end
SetNPCBlackboard = function(_, key, value) board[key] = value end
AddUITriggeredEvent = function(screen, control, value) uiEvents[#uiEvents + 1] = { screen = screen, control = control } end
RegisterEvent = function(name, fn) events[name] = fn end
SetScript = function() end
DebugError = function(message) errors[#errors + 1] = tostring(message) end
getElapsedTime = function() return elapsed end
Helper = { getMenu = function() return nil end }

texts = {}
ReadText = function(page, id) return texts[page .. "/" .. id] or ("{" .. page .. "," .. id .. "}") end

Mods = { GalaxyTrader = { PilotData = {
    getPilots = function()
        local pilots = {}
        for _, ship in pairs(shipsById) do
            pilots[#pilots + 1] = { shipId = ship.idcode, level = ship.level }
        end
        return pilots
    end,
    getLastUpdate = function() return elapsed end,
    isInitialized = function() return true end,
    requestRefresh = function() end,
} } }

GT_PilotExchangePlan = { openOverlay = function(sections) overlay = sections; return true end }

-- A fleet: commander first, then subordinates; each entry { idcode, class, level }.
function fleet(entries)
    shipsById = {}
    local commander = 1000
    local subs = {}
    for i, e in ipairs(entries) do
        local id = 1000 + i - 1
        shipsById[id] = { idcode = e[1], name = "Ship " .. e[1], class = "ship_" .. e[2], level = e[3],
                          pilot = 5000 + i, order = (i == 1) and "GalaxyTraderMK3" or "Assist",
                          commander = (i > 1) and commander or nil }
        if i > 1 then subs[#subs + 1] = id end
    end
    shipsById[commander].subordinates = subs
    return commander
end

-- What MD publishes before raising the exchange event (GT_PE_PublishModThreshold).
function publishThreshold(effective)
    board["$GT_PilotExchange_ModThreshold"] = { Effective = effective, Levels = { s = 2, m = 4, l = 7, xl = 10 } }
end

function openCommanderFleetExchange(commander)
    overlay = nil
    events["gt.redistributePilotsCommanderFleet"]("gt.redistributePilotsCommanderFleet", commander)
    assert(overlay, "no preview opened")
    return table.concat(overlay.swapLines, "\n")
end
