-- Pure validation for default-order settings. Never edits orders or saved values.
-- Unknown component/faction/category metadata is not evidence of a conflict.
-- context.station(id): {valid, playerOwned, name, sector}, or nil when unknown.
-- context.componentKey(id): optional canonical identity (otherwise tostring).
-- context.minimumCargoPercent: optional effective global MK2 normal fill floor.
-- context.factions: optional COMPLETE list {id, name, eligibleCustomer, isPlayer?}.
-- context.playerFactionId: optional player ID, defaults to X4's "player".
-- context.wareCategory(ware, station): optional destination-specific
-- {known, resource (pure resource), intermediate (intermediate/product), tradeware, name}.
Mods = Mods or {}
Mods.GalaxyTrader = Mods.GalaxyTrader or {}
local V = {}
Mods.GalaxyTrader.OrderSettingsValidation = V

-- Shared value helpers come from the policy module (loaded first, see ui.xml).
-- Validation also accepts numeric strings, so number() coerces before the shared check.
local P = Mods.GalaxyTrader.OrderSettingsPolicy
local boolean, missing = P.boolean, P.absent
-- Text ids 33101-33127 on page 77000; see P.text for the placeholder contract.
local T = P.text
local function number(value) return P.number(tonumber(value)) end

local function call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, result = pcall(fn, ...)
    if ok then return result end
end

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

function V.evaluate(order, context)
    local findings = {}
    if type(order) ~= "table" or type(order.params) ~= "table" then return findings end
    context = context or {}
    local values, present = {}, {}
    for _, param in ipairs(order.params) do
        if type(param) == "table" and type(param.name) == "string" then
            values[param.name], present[param.name] = param.value, true
        end
    end
    local p = values
    local orderId = order.orderdef or order.id
    local function add(id, severity, message, params, entries)
        findings[#findings + 1] = { id = id, severity = severity, message = message, params = params, entries = entries }
    end
    local function mark(entries, param, index, message)
        for _, entry in ipairs(entries) do
            if entry.param == param and entry.index == index then
                if entry.message ~= message then entry.message = entry.message .. " " .. message end
                return
            end
        end
        entries[#entries + 1] = {param = param, index = index, message = message}
    end
    local function key(id)
        if missing(id) then return nil end
        local canonical = call(context.componentKey, id)
        return tostring(canonical ~= nil and canonical or id)
    end
    local function station(id)
        if missing(id) then return nil end
        local info = call(context.station, id)
        return type(info) == "table" and info or nil
    end
    local function label(id)
        local info = station(id)
        return info and info.name or key(id) or T(33103)
    end
    local function set(list)
        local result = {}
        for _, id in ipairs(type(list) == "table" and list or {}) do
            local k = key(id)
            if k then result[k] = true end
        end
        return result
    end
    local function names(list)
        local result, seen = {}, {}
        for _, id in ipairs(list) do
            local k = key(id)
            if k and not seen[k] then result[#result + 1], seen[k] = tostring(label(id)), true end
        end
        local total = #result
        while #result > 3 do table.remove(result) end
        return table.concat(result, ", ") .. (total > 3 and T(33104, total - 3) or "")
    end
    local function targets()
        local result = {}
        if not missing(p.homeStation) then result[#result + 1] = {id = p.homeStation, param = "homeStation"} end
        for index, id in ipairs(type(p.stationList) == "table" and p.stationList or {}) do
            if not missing(id) then result[#result + 1] = {id = id, param = "stationList", index = index} end
        end
        return result
    end
    local function validStations(list)
        local result, unknown = {}, type(list) ~= "table"
        for _, id in ipairs(type(list) == "table" and list or {}) do
            if not missing(id) then
                local info = station(id)
                if info and boolean(info.valid) == true then result[#result + 1] = id
                elseif not info or boolean(info.valid) == nil then unknown = true end
            end
        end
        return result, unknown
    end

    if orderId == "GalaxyTraderMK1" then
        if present.homeStation then
            local info = station(p.homeStation)
            if missing(p.homeStation) or (info and boolean(info.valid) == false) then
                add("A03", "error", T(33101), {"homeStation"})
            elseif info and boolean(info.valid) == true and boolean(info.playerOwned) == false then
                add("A03", "error", T(33102, label(p.homeStation)), {"homeStation"})
            end
        end
    elseif orderId == "GalaxyTraderMK2" then
        if boolean(p.autowares) == false and type(p.warebasket) == "table" and #p.warebasket == 0 then
            add("B03", "error", T(33105), {"autowares", "warebasket"})
        end
        local sources, sourceUnknown = validStations(p.sourceList)
        if #sources == 0 and not missing(p.sourceStation) then
            local fallback, fallbackUnknown = validStations({p.sourceStation})
            sources = fallback
            sourceUnknown = sourceUnknown or fallbackUnknown
        end
        local destinations, destUnknown = validStations(p.destList)
        if type(p.destList) == "table" and #destinations == 0 and not destUnknown then
            add("B11", "error", T(33106), {"destList", "sourceList"})
        elseif #sources > 0 and #destinations > 0 and not sourceUnknown and not destUnknown then
            local distinct = false
            for _, source in ipairs(sources) do
                for _, dest in ipairs(destinations) do
                    if key(source) ~= key(dest) then distinct = true end
                end
            end
            if not distinct then
                add("B11", "error", T(33107), {"destList", "sourceList", "sourceStation"})
            end
        end
        local min, reserve, max = number(p.minStorage), number(p.staticStorage), number(p.maxStorage)
        if boolean(p.bidirectional) == true and (#sources > 0 or sourceUnknown) and min and reserve and max then
            local actualMin = clamp(min, 0, 98)
            local actualReserve = math.max(clamp(reserve, 0, 99), actualMin + 1)
            local actualMax = math.max(clamp(max, 0, 100), actualReserve + 1)
            if min ~= actualMin or reserve ~= actualReserve or max ~= actualMax then
                add("B09", "warning", T(33108, string.format("%g", actualMin), string.format("%g", actualReserve), string.format("%g", actualMax)), {"bidirectional", "minStorage", "staticStorage", "maxStorage"})
            end
        end
        local normal, low = number(context.minimumCargoPercent), number(p.lowvolumefloorpercent)
        if boolean(p.allowlowvolume) == true and normal and low and clamp(low, 1, 50) > normal then
            add("B10", "warning", T(33109, string.format("%g", clamp(low, 1, 50)), string.format("%g", normal)), {"allowlowvolume", "lowvolumefloorpercent"})
        end
    elseif orderId == "GalaxyMiner" then
        local blocked, overlaps, npcs = set(p.blockedstations), {}, {}
        local explicit, overlapEntries, npcEntries, overlappingIds = targets(), {}, {}, {}
        for _, target in ipairs(explicit) do
            local id = target.id
            if blocked[key(id)] then
                overlaps[#overlaps + 1] = id
                overlappingIds[key(id)] = true
                mark(overlapEntries, target.param, target.index, T(33110))
            end
            local info = station(id)
            if boolean(p.playerStationsOnly) == true and info and boolean(info.valid) == true and boolean(info.playerOwned) == false then
                npcs[#npcs + 1] = id
                mark(npcEntries, target.param, target.index, T(33111))
            end
        end
        if #overlaps > 0 then
            for index, id in ipairs(type(p.blockedstations) == "table" and p.blockedstations or {}) do
                if overlappingIds[key(id)] then mark(overlapEntries, "blockedstations", index, T(33112)) end
            end
            local message = T(33113, names(overlaps))
            if #overlaps == #explicit then
                message = T(33114, names(overlaps))
            end
            add("N11", "warning", message, {"homeStation", "stationList", "blockedstations"}, overlapEntries)
        end
        if #npcs > 0 then
            add("N12", "warning", T(33115, names(npcs)), {"homeStation", "stationList", "playerStationsOnly"}, npcEntries)
        end
    elseif orderId == "GalaxyTraderMK3" then
        if type(context.factions) == "table" and type(p.factionblacklist) == "table" then
            local blocked, known, eligible = {}, true, 0
            for _, id in ipairs(p.factionblacklist) do if type(id) == "string" then blocked[id] = true end end
            for _, faction in ipairs(context.factions) do
                if type(faction) ~= "table" or type(faction.id) ~= "string" or boolean(faction.eligibleCustomer) == nil then
                    known = false
                elseif boolean(faction.eligibleCustomer) == true then
                    local player = boolean(faction.isPlayer) == true or faction.id == (context.playerFactionId or "player")
                    if not blocked[faction.id] and not (player and boolean(p.ignoreplayerpricing) == true) then eligible = eligible + 1 end
                end
            end
            if known and eligible == 0 then
                add("C08", "warning", T(33116), {"factionblacklist", "ignoreplayerpricing"})
            end
        end
    elseif orderId == "GalaxyTraderMK4Supply" or orderId == "GalaxyTraderMK4Supply2" then
        if number(p.buyFromPlayer) == 0 and number(p.buyFromFaction) == 0 then
            add("D12", "warning", T(33117), {"buyFromPlayer", "buyFromFaction"})
        end
        if number(p.priorityBuildstorage) == 0 and number(p.priorityStations) == 0 and number(p.priorityAux) == 0 then
            add("D13", "warning", T(33118), {"priorityBuildstorage", "priorityStations", "priorityAux"})
        end
        local homeInfo, homeOnly = station(p.home), boolean(p.serveHomeOnly) == true
        if homeOnly and homeInfo and boolean(homeInfo.valid) == true and boolean(homeInfo.playerOwned) == false then
            add("D16", "warning", T(33119), {"home", "serveHomeOnly"})
        end
        local white, black, overlaps, customerWhite = set(p.stationwhitelist), set(p.stationblacklist), {}, false
        local entries = {}
        for index, id in ipairs(type(p.stationwhitelist) == "table" and p.stationwhitelist or {}) do
            if black[key(id)] then
                overlaps[#overlaps + 1] = id
                mark(entries, "stationwhitelist", index, T(33120))
            end
            local info = station(id)
            if info and boolean(info.valid) == true and boolean(info.playerOwned) == true then customerWhite = true end
        end
        local messages = {}
        if #overlaps > 0 then messages[#messages + 1] = T(33122, names(overlaps)) end
        for index, id in ipairs(type(p.stationblacklist) == "table" and p.stationblacklist or {}) do
            if white[key(id)] then mark(entries, "stationblacklist", index, T(33121)) end
        end
        if homeOnly and homeInfo and boolean(homeInfo.valid) == true and boolean(homeInfo.playerOwned) == true then
            if black[key(p.home)] then
                messages[#messages + 1] = T(33123)
                mark(entries, "home", nil, T(33123))
                for index, id in ipairs(type(p.stationblacklist) == "table" and p.stationblacklist or {}) do
                    if key(id) == key(p.home) then mark(entries, "stationblacklist", index, T(33124)) end
                end
            elseif customerWhite and not white[key(p.home)] then
                messages[#messages + 1] = T(33125)
                mark(entries, "home", nil, T(33125))
            end
        end
        if #messages > 0 then add("D15", "warning", table.concat(messages, " "), {"stationwhitelist", "stationblacklist", "home", "serveHomeOnly"}, entries) end

        if boolean(p.autowares) == false and type(p.warebasket) == "table" and #p.warebasket > 0 then
            local resources, intermediates, tradewares = boolean(p.allowResources), boolean(p.allowIntermediates), boolean(p.allowTradewares)
            if resources ~= nil and intermediates ~= nil and tradewares ~= nil then
                local excluded = {}
                if homeOnly and homeInfo and boolean(homeInfo.valid) == true then
                    for _, ware in ipairs(p.warebasket) do
                        local category = call(context.wareCategory, ware, p.home)
                        if type(category) == "table" and boolean(category.known) == true then
                            local resource = boolean(category.resource) == true
                            local intermediate = boolean(category.intermediate) == true
                            local tradeware = boolean(category.tradeware) == true
                            local classified = resource or intermediate or tradeware
                            local allowed = (resources and resource) or (intermediates and intermediate) or (tradewares and tradeware)
                            -- An unclassified ware remains permissive in the AI filter.
                            if classified and not allowed then excluded[#excluded + 1] = tostring(category.name or ware) end
                        end
                    end
                end
                if #excluded > 0 then
                    add("D09", "warning", T(33126, table.concat(excluded, ", ")), {"allowResources", "allowIntermediates", "allowTradewares", "warebasket", "priorityBuildstorage"})
                elseif not resources and not intermediates and not tradewares then
                    add("D09", "warning", T(33127), {"allowResources", "allowIntermediates", "allowTradewares", "warebasket", "priorityBuildstorage"})
                end
            end
        end
    end
    return findings
end

return V
