-- Pure presentation policy for GT default-order settings. This module never
-- changes an order: hidden values remain saved and reappear when relevant.
-- The renderer supplies component facts so unknown/stale game data can keep
-- controls visible rather than guessing ownership or effective sourcing mode.
Mods = Mods or {}
Mods.GalaxyTrader = Mods.GalaxyTrader or {}
local P = {}
Mods.GalaxyTrader.OrderSettingsPolicy = P

-- Single source of truth for orders the presentation adapter handles.
local supported = {
    GalaxyTraderMK1 = true, GalaxyTraderMK2 = true, GalaxyTraderMK3 = true,
    GalaxyTraderMK4Supply = true, GalaxyMiner = true,
}
P.supported = supported

-- Orders whose ship reads its settings per field from an immediate commander ship running the
-- same order; its own values are then dormant.
P.inheritsFromCommander = { GalaxyTraderMK3 = true, GalaxyTraderMK4Supply = true }

-- Player-visible text lives in t/0001-l*.xml (page 77000).
-- "%1", "%2"... are substituted positionally. Pure module: a missing ReadText
-- (no game, tests without a stub) yields an empty string.
function P.text(id, ...)
    local template = type(ReadText) == "function" and ReadText(77000, id) or ""
    local values = { ... }
    return (tostring(template):gsub("%%(%d+)", function(index)
        local value = values[tonumber(index)]
        if value ~= nil then return tostring(value) end
        return "%" .. index
    end))
end
local T = P.text

-- XML comment attributes are documentation-only. Map order/parameter names to
-- their existing localized help IDs; parity is checked against the order XML in tests.
local helpTextIds = {
    GalaxyTraderMK1 = {
        homeStation = 30110,
        maxsell = 30111,
        ignoretraderules = 1059,
        allowillegal = 1025,
        enforceRouteIllegalLegality = 1071,
        warebasket = 30113,
        selltarget = 30114,
        sellselectionmode = 30124,
        buytarget = 30116,
        backtrackTolerance = 30115,
        allowmultitrade = 30125,
        logbookentries = 1041,
        notifications = 1032,
        fleetcoordination = 1029,
        debuglevel = 1035,
        supply = 30121,
        minstorage = 30122,
        minsellstorage = 30127,
        pricerange = 30129,
        returnhome = 30126,
        autoJumpDistanceByLevel = 1099,
    },
    GalaxyTraderMK2 = {
        homeStation = 20117,
        homeSector = 20132,
        destList = 20111,
        sourceList = 20110,
        sourceStation = 20110,
        minStorage = 20112,
        staticStorage = 20113,
        maxStorage = 20114,
        autowares = 1023,
        warebasket = 20115,
        ignoretraderules = 1059,
        ignoreoffersettings = 30128,
        allowillegal = 1025,
        enforceRouteIllegalLegality = 1071,
        bidirectional = 20116,
        maxDistance = 20118,
        supplierPriceRange = 20133,
        fleetcoordination = 1029,
        logbookentries = 1041,
        notifications = 1032,
        debuglevel = 1035,
        allowlowvolume = 20130,
        lowvolumefloorpercent = 20131,
        idleParking = 1097,
        autoJumpDistanceByLevel = 1099,
    },
    GalaxyTraderMK3 = {
        home = 1020,
        maxbuy = 1021,
        maxsell = 1022,
        allowillegal = 1025,
        enforceRouteIllegalLegality = 1071,
        ignorecarrieraux = 1055,
        ignorebuildstorage = 1057,
        ignoretraderules = 1059,
        ignoreplayerpricing = 1093,
        ignoremk1supply = 1061,
        logbookentries = 1041,
        idleParking = 1097,
        autoJumpDistanceByLevel = 1099,
        factionpriority = 1062,
        autowares = 1023,
        warebasket = 1024,
        sectorwhitelist = 1053,
        blockedstations = 1095,
        priorityscoremultiplier = 1067,
        prioritywares = 1066,
        distancepenalty = 1110,
        notifications = 1032,
        fleetcoordination = 1029,
        cargotarget = 1033,
        marketupdatefreq = 1034,
        debuglevel = 1035,
        tradeeval = 1040,
    },
    GalaxyTraderMK4Supply = {
        home = 1020,
        assignHome = 1111,
        jumpDistanceCoverage = 1088,
        jumpDistanceBuy = 1087,
        serveHomeOnly = 1089,
        buyFromPlayer = 1112,
        buyFromFaction = 1113,
        priorityBuildstorage = 11005,
        priorityStations = 11005,
        priorityAux = 11005,
        allowResources = 32116,
        allowIntermediates = 32117,
        allowTradewares = 1090,
        autowares = 1023,
        warebasket = 1024,
        priorityscoremultiplier = 11006,
        prioritywares = 1066,
        maxTrades = 1114,
        backtrackTolerance = 30115,
        useMinCargoThreshold = 1116,
        minCargoUsed = 1117,
        allowSmallDestinationFills = 1101,
        minstorage = 30122,
        allowillegal = 1025,
        enforceRouteIllegalLegality = 1071,
        ignoretraderules = 1059,
        ignoremk1supply = 1061,
        logbookentries = 1041,
        idleParking = 1097,
        autoJumpDistanceByLevel = 1099,
        sectorwhitelist = 1053,
        stationwhitelist = 11016,
        stationblacklist = 11018,
        distancepenalty = 1110,
        fleetcoordination = 1029,
        marketupdatefreq = 1034,
        debuglevel = 1035,
        tradeeval = 1040,
    },
    GalaxyMiner = {
        homeStation = 31110,
        homePosition = 31111,
        resourceBasket = 31112,
        stationList = 31113,
        blockedstations = 1095,
        overflowThreshold = 31114,
        allowOverflowSellToOthers = 31115,
        assignToStation = 31116,
        playerStationsOnly = 31128,
        checkDemandFirst = 31131,
        allowillegal = 1025,
        enforceRouteIllegalLegality = 1071,
        stayAtHome = 31117,
        idleParking = 1097,
        autoJumpDistanceByLevel = 1099,
        maxCollectorDronesToBuy = 31130,
        maxGatherDistance = 31119,
        maxSellDistance = 31120,
        fleetBalancing = 31121,
        demandRecheckInterval = 31122,
        physicalStorageAbortPercent = 31132,
        criticalDemandDelta = 31123,
        minSwitchCooldown = 31124,
        minCargoCommitPercent = 31125,
        hardEmergencyDelta = 31126,
        notifications = 1032,
        logbookentries = 1041,
        debuglevel = 1035,
    },
}
function P.helpText(orderdef, name)
    local ids = helpTextIds[orderdef]
    return ids and ids[name] and T(ids[name]) or nil
end

function P.boolean(value)
    if value == true or value == 1 then return true end
    if value == false or value == 0 then return false end
    return nil
end

function P.number(value)
    if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
        return value
    end
end

function P.values(order)
    local values = {}
    for _, param in ipairs(type(order) == "table" and type(order.params) == "table" and order.params or {}) do
        if type(param) == "table" and type(param.name) == "string" then values[param.name] = param.value end
    end
    return values
end

local function absent(component)
    return component == nil or component == false or component == 0 or component == "0" or component == ""
end
P.absent = absent

function P.stationInfo(component, context)
    if absent(component) then return { valid = false, component = component } end
    if type(context) ~= "table" or type(context.station) ~= "function" then return nil end
    local ok, station = pcall(context.station, component)
    if not ok or type(station) ~= "table" or P.boolean(station.valid) == nil then return nil end
    return {
        valid = P.boolean(station.valid), playerOwned = P.boolean(station.playerOwned),
        name = station.name, sector = station.sector, component = component,
    }
end

local function stationList(list, context)
    local result = { stations = {}, unknown = type(list) ~= "table" }
    if type(list) == "table" then
        -- pairs also inspects holes/extra entries: incomplete arrays must not
        -- accidentally look like a fully known, homogeneous station set.
        for _, component in pairs(list) do
            local info = P.stationInfo(component, context)
            if not info then result.unknown = true
            elseif info.valid then result.stations[#result.stations + 1] = info end
        end
    end
    return result
end

local function allOwned(result, playerOwned, requireStation)
    if result.unknown or (requireStation and #result.stations == 0) then return false end
    for _, station in ipairs(result.stations) do
        if station.playerOwned ~= playerOwned then return false end
    end
    return true
end

function P.sourceInfo(values, context)
    local result = stationList(values.sourceList, context)
    if type(values.sourceList) ~= "table" then return result end
    if #result.stations > 0 then
        result.fixed = true
        return result
    end
    -- The legacy single source is used only when no listed source is valid.
    -- An unresolved list entry might still supersede it, so preserve unknown.
    local legacy = P.stationInfo(values.sourceStation, context)
    if legacy and legacy.valid then
        result.fixed = true
        result.stations[1] = legacy
    elseif not legacy then
        result.unknown = true
    elseif not result.unknown then
        result.fixed = false
    end
    return result
end

-- Only reject known contradictions when adding a station. Existing entries
-- remain editable, and clearing an entry never requires component inspection.
function P.selectionAllowed(order, paramName, component, context)
    if type(order) ~= "table" or order.orderdef ~= "GalaxyMiner" or absent(component) then return true end
    if paramName ~= "homeStation" and paramName ~= "stationList" and paramName ~= "blockedstations" then return true end
    context = context or {}
    local values = P.values(order)
    local function key(value)
        if absent(value) then return nil, true end
        if type(context.componentKey) == "function" then
            local ok, canonical = pcall(context.componentKey, value)
            if ok and (canonical == 0 or canonical == "0" or canonical == "") then return nil, true end
            if ok and not absent(canonical) then return canonical end
            return nil
        end
        if type(value) == "string" or type(value) == "number" then return tostring(value) end
    end
    local candidate, clearing = key(component)
    if clearing then return true end
    local function contains(list)
        if candidate == nil or type(list) ~= "table" then return false end
        for _, value in pairs(list) do if key(value) == candidate then return true end end
        return false
    end
    if paramName == "blockedstations" then
        if candidate ~= nil and key(values.homeStation) == candidate then return false end
        return not contains(values.stationList)
    end
    if contains(values.blockedstations) then return false end
    if P.boolean(values.playerStationsOnly) == true then
        local info = P.stationInfo(component, context)
        if info and info.valid and info.playerOwned == false then return false end
    end
    return true
end

function P.evaluate(order, context)
    local result = { hidden = {}, labels = {}, tips = {}, notes = {}, entryTips = {} }
    if type(order) ~= "table" or not supported[order.orderdef] then return result end
    context = context or {}
    local values = P.values(order)
    local hidden, labels, tips, notes = result.hidden, result.labels, result.tips, result.notes
    for _, param in ipairs(order.params or {}) do
        tips[param.name] = P.helpText(order.orderdef, param.name)
    end
    local function hide(...) for _, name in ipairs({...}) do hidden[name] = true end end

    -- G01. A missing/invalid boolean is unknown, never implicitly OFF.
    if P.boolean(values.allowillegal) == false then hide("enforceRouteIllegalLegality") end
    tips.autoJumpDistanceByLevel = T(33001)

    local kind = order.orderdef
    if kind == "GalaxyTraderMK1" then
        -- A01 / A02. Supply supplements selling; no sell controls disappear.
        if P.boolean(values.supply) == false then hide("buytarget", "minstorage") end
        if P.boolean(values.allowmultitrade) == false then hide("backtrackTolerance") end
        labels.warebasket = T(33003)
        tips.warebasket = T(33004)
        tips.pricerange = T(33005)
    elseif kind == "GalaxyTraderMK2" then
        local sources = P.sourceInfo(values, context)
        local destinations = stationList(values.destList, context)
        -- B01. Destinations become suppliers in bidirectional mode.
        local bidirectional = P.boolean(values.bidirectional)
        if sources.fixed == true and allOwned(sources, true, true)
            and (bidirectional == false or (bidirectional == true and allOwned(destinations, true, false))) then
            hide("supplierPriceRange")
        end
        -- B02 / B04 / B05 / B06 / B08.
        if P.boolean(values.autowares) == true then hide("warebasket") end
        if sources.fixed == false then
            hide("staticStorage", "maxStorage", "bidirectional")
            notes[#notes + 1] = T(33008)
        end
        if P.boolean(values.allowlowvolume) == false then hide("lowvolumefloorpercent") end
        if sources.fixed == true and allOwned(sources, false, true) and allOwned(destinations, false, true) then
            hide("ignoreoffersettings", "ignoretraderules")
        end
        tips.ignoreoffersettings = T(33006)
        tips.supplierPriceRange = T(33007)
    elseif kind == "GalaxyTraderMK3" or kind == "GalaxyTraderMK4Supply" then
        -- C01 / C03. An empty priority list is certain only when a list exists.
        if P.boolean(values.autowares) == true then hide("warebasket") end
        if type(values.prioritywares) == "table" and next(values.prioritywares) == nil then hide("priorityscoremultiplier") end
        tips.warebasket = T(33009)
        if type(values.warebasket) == "table" and next(values.warebasket) == nil then labels.warebasket = T(33010) end
        if type(values.prioritywares) == "table" then
            local basket = {}
            if type(values.warebasket) == "table" then
                for _, ware in pairs(values.warebasket) do basket[ware] = true end
            end
            local manualScope = P.boolean(values.autowares) == false and next(basket) ~= nil
            local entries = {}
            for index, ware in pairs(values.prioritywares) do
                local excluded = manualScope and not basket[ware]
                local illegal = false
                if P.boolean(values.allowillegal) == false and type(context.wareIllegal) == "function" then
                    local ok, value = pcall(context.wareIllegal, ware)
                    illegal = ok and P.boolean(value) == true
                end
                if excluded or illegal then
                    entries[index] = T(excluded and illegal and 33011 or excluded and 33012 or 33013)
                end
            end
            result.entryTips.prioritywares = entries
        end
        labels.marketupdatefreq = T(33014)
        tips.marketupdatefreq = T(33015)
        if kind == "GalaxyTraderMK3" then
            tips.factionpriority = T(33016)
        else
            -- D01. An absent home may still be resolved by the engine; do not
            -- infer station/sector type without a known component result.
            if values.home ~= nil then
                local home = P.stationInfo(values.home, context)
                if home and home.valid == false then hide("assignHome") end
            end
            local minimum = P.boolean(values.useMinCargoThreshold)
            local trades = P.number(values.maxTrades)
            local buyDistance = P.number(values.jumpDistanceBuy)
            local stationPriority = P.number(values.priorityStations)
            local buildPriority = P.number(values.priorityBuildstorage)
            local auxPriority = P.number(values.priorityAux)
            -- D02 / D03 / D04 / D05 / D06.
            if minimum == false then hide("minCargoUsed") end
            if minimum == false or trades == 1 then hide("allowSmallDestinationFills") end
            if stationPriority == 0 then hide("minstorage") end
            if buildPriority and buildPriority > 0 and stationPriority == 0 and auxPriority == 0 then
                hide("serveHomeOnly", "allowResources", "allowIntermediates", "allowTradewares")
                notes[#notes + 1] = T(33017)
            end
            if trades == 1 and buyDistance and buyDistance >= 1 then hide("backtrackTolerance") end
            labels.jumpDistanceBuy = T(33018)
            tips.jumpDistanceCoverage = T(33019)
            tips.minstorage = T(33020)
            tips.priorityscoremultiplier = T(33021)
            tips.prioritywares = T(33022)
            tips.allowResources = T(33023)
            tips.allowIntermediates = T(33024)
            tips.allowTradewares = T(33025)
        end
    elseif kind == "GalaxyMiner" then
        -- N01 / N03 / N04 / N05 / N06 / N07.
        if P.boolean(values.stayAtHome) == true then
            hide("maxGatherDistance")
            notes[#notes + 1] = T(33026)
        end
        local demand = P.boolean(values.checkDemandFirst)
        if demand == false then hide("physicalStorageAbortPercent", "overflowThreshold", "fleetBalancing") end
        if P.boolean(context.isCapitalMiner) == false or P.number(context.unitCapacity) == 0 then hide("maxCollectorDronesToBuy") end
        hide("criticalDemandDelta", "minSwitchCooldown", "minCargoCommitPercent", "hardEmergencyDelta")
        labels.stayAtHome = T(33027)
        tips.stayAtHome = T(33028)
        labels.demandRecheckInterval = T(33014)
        tips.demandRecheckInterval = T(33029)
        if demand == true then labels.resourceBasket = T(33030)
        elseif demand == false then labels.resourceBasket = T(33031) end
        tips.resourceBasket = T(33032)
        local playerOnly = P.boolean(values.playerStationsOnly)
        if playerOnly == true then labels.allowOverflowSellToOthers = T(33033)
        elseif playerOnly == false then labels.allowOverflowSellToOthers = T(33034) end
        tips.allowOverflowSellToOthers = T(33035)
        tips.physicalStorageAbortPercent = T(33036)
        tips.stationList = T(33037)
        tips.blockedstations = T(33038)
        tips.assignToStation = T(33039)
        tips.homePosition = T(33040)
    end
    return result
end

return P
