--[[
GalaxyTrader - rules for copying default-order settings between ships (VX_OrderSettingsCopy).

Per order:
  never     parameters that are the ship's own job (home station, home sector, its own source) and are
            never copied; object and position parameters are never copied by the core anyway, they are
            listed here so every one of them is a decision (checked against the order XML in the tests)
  internal  hidden parameters that ARE copied (MK3's faction filter)
  capped    numbers lowered to the target's limit (the order's per-pilot max) instead of refusing

Station and sector lists are copied as they are; entries that no longer exist are left out.
MK1's warebasket lists the products of its home station, so it is never copied (owner decision
2026-12-09). debuglevel is never copied for any order.
]]

local Rules = {
    never = { debuglevel = true },
    orders = {
        GalaxyTraderMK1 = {
            never = { homeStation = true, warebasket = true },
            capped = { maxsell = true },
        },
        GalaxyTraderMK2 = {
            never = { homeStation = true, homeSector = true, sourceStation = true },
            capped = { maxDistance = true },
        },
        GalaxyTraderMK3 = {
            never = { home = true },
            internal = { factionblacklist = true },
            capped = { maxbuy = true, maxsell = true },
        },
        GalaxyTraderMK4Supply = {
            never = { home = true, assignHome = true },
            capped = { jumpDistanceBuy = true, jumpDistanceCoverage = true },
        },
        GalaxyMiner = {
            never = { homeStation = true, homePosition = true, homeSector = true },
            capped = { maxGatherDistance = true, maxSellDistance = true },
        },
    },
}

--- The pilot's range limit in jumps for a GT pilot level: the per-pilot max of every capped range in the
--- order XMLs (md/gt_order_create.xml PilotMaxJumps is the same table). An unknown level (no GT pilot data)
--- counts as level 1, as in the XMLs. With vanilla XP only the XMLs allow 25; callers that know it pass 25.
function Rules.pilotMaxJumps(level)
    level = tonumber(level)
    if not level or level <= 2 then return 1 end
    if level <= 5 then return 3 end
    if level <= 8 then return 5 end
    if level <= 11 then return 10 end
    if level <= 13 then return 15 end
    return 25
end

_G.GT_SettingsCopyRules = Rules
return Rules
