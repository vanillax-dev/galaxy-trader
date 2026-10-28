"""Fleet screen behaviour while no snapshot has been accepted (loading, or every reply rejected).

In-game log: every snapshot was rejected as malformed, each GT order restart asked for another one, and
an empty detail table pinned to the frame bottom raised "No vertical space left to display the table".
The real fleet modules run in the MapMenu double (test_fleet_ui.py).
"""
from test_fleet_ui import make_ui, run, ui  # noqa: F401  (fixtures)

NEW = 'luaId("18446744073709559999")'


def test_blackboard_ship_ids_are_converted_as_lua_ids(ui):  # noqa: F811
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        assert(#shipRows() == 2, "rows with LuaID ships are accepted")
        assert(#errors == 0, table.concat(errors, " | "))''')


def test_order_restarts_without_an_accepted_snapshot_request_nothing(ui):  # noqa: F811
    run(ui, f'''openFleet(); respond(mdShips(2), {{ Complete = false }}); tick(2)
        local before = #requests
        for _ = 1, 20 do raise("gt.fleetShipStarted", {NEW}); tick(1) end
        assert(#requests == before, "no membership to compare: " .. (#requests - before))''')


def test_rejection_names_the_invalid_field(ui):  # noqa: F811
    run(ui, '''openFleet()
        local rows = mdShips(2); rows[2].RoleOrderId = nil
        respond(rows); tick(2)
        local found = false
        for _, e in ipairs(errors) do
            found = found or e:find("rejected: malformed - row 2 (", 1, true) and e:find("): RoleOrderId", 1, true)
        end
        assert(found, table.concat(errors, " | "))''')


def test_no_empty_table_while_loading_or_rejected(ui):  # noqa: F811
    run(ui, '''openFleet(); tick(2)
        for i, t in ipairs(menu.infoFrame.tables) do
            assert(#t.rows > 0, "loading: table " .. i .. " has no rows")
        end
        respond(mdShips(2), { Complete = false }); tick(2)
        for i, t in ipairs(menu.infoFrame.tables) do
            assert(#t.rows > 0, "rejected: table " .. i .. " has no rows")
        end''')
