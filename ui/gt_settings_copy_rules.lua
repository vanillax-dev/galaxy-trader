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

_G.GT_SettingsCopyRules = Rules
return Rules
