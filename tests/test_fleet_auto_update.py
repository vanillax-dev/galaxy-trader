"""The open fleet screen keeps itself current without reshuffling the list.

Bounded refresh: one snapshot request once the accepted data is STALE_AFTER (60 game seconds) old, never
sooner than STALE_AFTER after the previous request, nothing while closed or before a first accepted snapshot.
Stable order: background updates keep each listed ship's place (names carry level and XP, so a re-sort would
move rows under the cursor); new ships follow; an explicit sort/search/filter/grouping change or Refresh
re-sorts. The real fleet modules run in the MapMenu double (test_fleet_ui.py).
"""
from test_fleet_ui import make_ui, run, ui  # noqa: F401  (fixtures)

ORDER = '''function order()
    local ids = {}
    for i, r in ipairs(shipRows()) do ids[i] = r.id end
    return table.concat(ids, ",")
end
function ships(names)
    local rows = {}
    for i, name in ipairs(names) do rows[i] = mdShip(i, { name = name }) end
    return rows
end
'''


def test_stale_data_is_refreshed_once_per_period(ui):  # noqa: F811
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        local before = #requests
        gameTime = gameTime + 59; tick(20)
        assert(#requests == before, "fresh data: nothing")
        gameTime = gameTime + 2; tick(20)
        assert(#requests == before + 1, "stale: exactly one request, got " .. (#requests - before))
        respond(mdShips(2)); tick(2)
        gameTime = gameTime + 30; tick(20)
        assert(#requests == before + 1, "fresh again: nothing")
        gameTime = gameTime + 31; tick(20)
        assert(#requests == before + 2, "next period: one more")''')


def test_a_rejected_refresh_is_not_retried_at_once(ui):  # noqa: F811
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        gameTime = gameTime + 61; tick(2)
        local before = #requests
        respond(mdShips(2), { Complete = false }); tick(50)
        assert(#requests == before, "no retry inside the period: " .. (#requests - before))
        gameTime = gameTime + 61; tick(2)
        assert(#requests == before + 1, "one retry after the period")''')


def test_no_refresh_while_closed_or_before_a_first_snapshot(ui):  # noqa: F811
    run(ui, '''openFleet(); tick(2)
        local before = #requests
        gameTime = gameTime + 600; tick(20)
        assert(#requests == before, "no accepted snapshot yet: the open request is the only one")
        respond(mdShips(2)); tick(2)
        menu.buttonToggleObjectList("gt_fleet"); tick(2)
        before = #requests
        gameTime = gameTime + 600; tick(20)
        assert(#requests == before, "closed: nothing")
        assert(#updateScripts == 0, "the per-frame handler is detached with the session")''')


def test_background_updates_keep_the_row_order(ui):  # noqa: F811
    run(ui, ORDER + '''openFleet(); respond(ships({ "Alpha Lv.1", "Bravo Lv.1", "Charlie Lv.1" })); tick(2)
        local first = order()
        raise("gt.fleetShipsChanged"); tick(2)
        respond(ships({ "Zulu Lv.9", "Bravo Lv.1", "Charlie Lv.1", "Delta Lv.1" })); tick(2)
        local ids = {}
        for i, r in ipairs(shipRows()) do ids[i] = r.id end
        assert(table.concat(ids, ",", 1, 3) == first, "listed ships keep their place: " .. order() .. " was " .. first)
        assert(#ids == 4, "the new ship is listed")''')


def test_refresh_and_sort_changes_re_sort(ui):  # noqa: F811
    run(ui, ORDER + '''openFleet(); respond(ships({ "Alpha", "Bravo", "Charlie" })); tick(2)
        local first = order()
        raise("gt.fleetShipsChanged"); tick(2)
        respond(ships({ "Zulu", "Bravo", "Charlie" })); tick(2)
        assert(order() == first, "background update keeps the order")
        clickButton(T(8200)); tick(2)
        assert(order() == first, "Refresh re-sorts only once the new snapshot arrives")
        respond(ships({ "Zulu", "Bravo", "Charlie" })); tick(2)
        local resorted = order()
        assert(resorted ~= first and select(2, resorted:gsub(",", "")) == 2, "Refresh re-sorted: " .. resorted)
        raise("gt.fleetShipsChanged"); tick(2)
        respond(ships({ "Alpha", "Bravo", "Charlie" })); tick(2)
        assert(order() == resorted, "kept again until the next explicit change")''')
