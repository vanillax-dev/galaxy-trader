"""Fleet screen ticket 05: ship detail (activity, destination, cargo, pilot, home) and native jumps.

Same seam as test_fleet_ui.py: the real fleet Lua files in a MapMenu double, MD replies as data.
Expected texts come from the English locale file and from literals below, not from the Lua code.
"""
import pytest

from test_fleet_ui import MALFORMED, make_ui, run, ui  # noqa: F401  (fixtures shared with the tracer tests)

# "home" and "training" reuse existing ids (Home sector 31011, Training 8302) instead of duplicating them.
TXT = {
    "activity": 8617, "destination": 8618, "cargo": 8619, "home": 31011,
    "working": 8621, "waiting": 8622, "searching": 8623, "training": 8302, "repair": 8625,
    "resupply": 8626, "retreat": 8627, "exchange": 8628, "unknown": 8629,
    "buy": 8630, "sell": 8631, "map": 8632, "orders": 8633,
}
ACTIVITIES = ["working", "waiting", "searching", "training", "repair", "resupply", "retreat", "exchange"]


def select(lua, ship_index=1):
    lua.execute(f'''rowChanged({{ "gt_fleet_ship", shipRows()[{ship_index}].id }}); tick(2)''')


@pytest.mark.parametrize("code", ACTIVITIES)
def test_each_activity_value_is_shown_with_its_own_label(ui, code):
    run(ui, f'''openFleet(); respond({{ mdShip(1, {{ activity = "{code}" }}) }}); tick(2)
        rowChanged({{ "gt_fleet_ship", shipRows()[1].id }}); tick(2)''')
    t = ui.globals().T
    lines = ui.eval("frameText()").split("\n")
    assert lines[lines.index(t(TXT["activity"])) + 1] == t(TXT[code])
    # No other activity wording appears anywhere in the detail pane.
    for other in ACTIVITIES:
        if other != code:
            assert t(TXT[other]) not in lines, (code, other)


def test_everything_the_snapshot_does_not_say_is_unknown_not_idle(ui):
    run(ui, '''openFleet(); respond({ mdShip(1) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)''')
    unknown = ui.globals().T(TXT["unknown"])
    lines = ui.eval('frameText()').split("\n")
    # label line is followed by its value line in frameText (label, value order per row)
    for label in ("activity", "destination", "cargo", "home"):
        at = lines.index(ui.globals().T(TXT[label]))
        assert lines[at + 1] == unknown, (label, lines[at: at + 2])
    for code in ACTIVITIES:
        assert ui.globals().T(TXT[code]) not in lines, code


def test_a_pilot_without_a_known_name_and_a_ship_without_a_pilot_are_told_apart(ui):
    run(ui, '''openFleet(); respond({ mdShip(1, { pilotName = false }), mdShip(2, { pilot = false, pilotName = false }) }); tick(2)''')
    t = ui.globals().T
    for index, expected in ((1, t(TXT["unknown"])), (2, t(8613))):  # 8613: no pilot
        select(ui, index)
        lines = ui.eval("frameText()").split("\n")
        pilot_label = len(lines) - 1 - lines[::-1].index(t(8101))  # the detail row, not the list header
        assert lines[pilot_label + 1].startswith(expected), (index, lines)


def test_destination_cargo_pilot_and_home_come_from_the_snapshot(ui):
    run(ui, '''openFleet()
        respond({ mdShip(1, { activity = "working", pilotName = "Ada Vale", leg = "sell",
                    destination = "555", destinationName = "Hub Station", destinationSector = "Argon Prime",
                    cargoCapacity = 500, cargoUsed = 120,
                    cargoWares = { { Name = "Ore", Count = 100 }, { Name = "Hydrogen", Count = 20 } },
                    homeSector = "999", homeSectorName = "Hatikvah's Choice",
                    homeStation = "888", homeStationName = "Home Dock" }) })
        tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)''')
    lines = ui.eval('frameText()').split("\n")
    t = ui.globals().T

    def value_of(label):
        return lines[lines.index(t(TXT[label] if isinstance(label, str) else label)) + 1]

    assert value_of("destination") == t(TXT["sell"]).replace("%1", "Hub Station, Argon Prime")
    assert value_of("cargo") == "120 / 500 - Ore x100, Hydrogen x20"
    assert value_of("home") == "Hatikvah's Choice"
    assert value_of(30010) == "Home Dock"  # existing "Home Station" label, value from the ticket 03 row field
    assert "Ada Vale" in lines


def test_home_station_is_only_listed_when_the_snapshot_has_one(ui):
    run(ui, '''openFleet(); respond({ mdShip(1, { homeSector = "9", homeSectorName = "Hatikvah" }) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)''')
    lines = ui.eval("frameText()").split("\n")
    assert ui.globals().T(30010) not in lines
    assert lines[lines.index(ui.globals().T(TXT["home"])) + 1] == "Hatikvah"


def test_buy_leg_and_destination_without_a_known_leg_or_sector(ui):
    run(ui, '''openFleet()
        respond({ mdShip(1, { destination = "1", destinationName = "Dock A", destinationSector = "Omicron", leg = "buy" }),
                  mdShip(2, { destination = "2", destinationName = "Dock B" }) })
        tick(2)''')
    t = ui.globals().T
    for index, expected in ((1, t(TXT["buy"]).replace("%1", "Dock A, Omicron")), (2, "Dock B")):
        select(ui, index)
        lines = ui.eval('frameText()').split("\n")
        assert lines[lines.index(t(TXT["destination"])) + 1] == expected


def test_empty_cargo_hold_is_shown_as_zero_of_capacity(ui):
    run(ui, '''openFleet(); respond({ mdShip(1, { cargoCapacity = 750, cargoUsed = 0 }) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)''')
    lines = ui.eval('frameText()').split("\n")
    assert lines[lines.index(ui.globals().T(TXT["cargo"])) + 1] == "0 / 750"


def test_an_overfull_hold_is_shown_as_reported_and_does_not_reject_the_snapshot(ui):
    # The engine can report more cargo than capacity (e.g. after a storage change); one such ship
    # must not turn the whole fleet screen into an error.
    run(ui, '''openFleet(); respond({ mdShip(1, { cargoCapacity = 10, cargoUsed = 11 }), mdShip(2) }); tick(2)
        assert(#shipRows() == 2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)''')
    lines = ui.eval('frameText()').split("\n")
    assert lines[lines.index(ui.globals().T(TXT["cargo"])) + 1] == "11 / 10"


@pytest.mark.parametrize("fields", [
    'activity = "dancing"',
    'leg = "sideways"',
    'cargoCapacity = "big", cargoUsed = 1',
    'cargoCapacity = 10, cargoUsed = -5',
    'cargoCapacity = 10, cargoUsed = 1, cargoWares = { { Name = "Ore" } }',
    'cargoUsed = 4',
    'destinationName = 12',
])
def test_a_present_but_invalid_detail_field_rejects_the_snapshot(ui, fields):
    run(ui, f'''openFleet(); respond({{ mdShip(1, {{ {fields} }}) }}); tick(2)
        local text = frameText()
        assert(text:find(T({MALFORMED}), 1, true), text)
        assert(#shipRows() == 0)''')


def test_activity_follows_the_latest_snapshot_for_the_selected_ship(ui):
    run(ui, '''openFleet(); respond({ mdShip(1, { activity = "waiting" }) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        assert(frameText():find(T(8622), 1, true))
        clickButton(T(8200))
        respond({ mdShip(1, { activity = "training" }) }); tick(2)
        local text = frameText()
        assert(text:find(T(8302), 1, true) and not text:find(T(8622), 1, true), text)''')


# --- native jumps ---------------------------------------------------------------------------

def test_show_on_map_focuses_the_selected_ship_on_the_native_holomap(ui):
    run(ui, '''openFleet(); respond({ mdShip(1, { id = "18446744073709551557" }) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        local requests_before, builds = #requests, frameBuilds
        clickButton(T(8632))
        assert(#focusCalls == 1, #focusCalls)
        assert(focusCalls[1].holomap == 77 and focusCalls[1].id == "18446744073709551557ULL" and focusCalls[1].reset == true)
        assert(menu.infoTableMode == "gt_fleet", "the fleet screen stays open")
        assert(#openedDetails == 0 and #requests == requests_before)
        tick(5)
        assert(frameBuilds == builds, "showing a ship on the map does not rebuild the fleet screen")''')


def test_open_orders_uses_native_details_in_the_order_queue_tab_after_the_native_guard(ui):
    run(ui, '''openFleet(); respond({ mdShip(1, { id = "18446744073709551557" }) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        clickButton(T(8633))
        assert(#guardCalls == 1 and guardCalls[1].instance == "left" and not guardCalls[1].confirmed)
        assert(#openedDetails == 1 and openedDetails[1].id == "18446744073709551557ULL")
        assert(openedDetails[1].mode == "orderqueue", "details open on the order queue tab")
        assert(menu.infoTableMode == "info" and tostring(menu.infoSubmenuObject) == "18446744073709551557ULL")
        assert(menu.infoMode.left == "orderqueue")''')


def test_open_orders_waits_for_the_native_planned_order_confirmation(ui):
    run(ui, '''openFleet(); respond({ mdShip(1) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        guardBlocks = true
        clickButton(T(8633))
        assert(#openedDetails == 0 and menu.infoTableMode == "gt_fleet", "native discard question is pending")
        assert(guardCallback ~= nil)
        guardBlocks = false
        guardCallback()
        assert(#openedDetails == 1 and menu.infoTableMode == "info", "confirming continues the jump")''')


def test_returning_to_the_fleet_screen_restores_the_selection_without_a_new_request(ui):
    run(ui, '''openFleet()
        respond({ mdShip(1, { name = "Alpha" }), mdShip(2, { name = "Bravo", pilotName = "Brava Pilot" }) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[2].id }); tick(2)
        clickButton(T(8633))
        viewCreated(); tick(2)
        assert(#requests == 1)
        openFleet(); tick(2)
        assert(menu.infoTableMode == "gt_fleet")
        local rows = shipRows()
        assert(rows[2].table.selectedRow == rows[2].index, "selection restored in the list")
        assert(frameText():find("Brava Pilot", 1, true) and not frameText():find(T(8610), 1, true))
        assert(#requests == 1, "returning does not start a new collection")''')


def test_order_jump_for_a_ship_that_is_gone_refreshes_instead_of_navigating(ui):
    run(ui, '''openFleet(); respond({ mdShip(1, { id = "18446744073709551557" }) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        deadShips["18446744073709551557"] = true
        clickButton(T(8633)); clickButton(T(8632))
        assert(#openedDetails == 0 and #focusCalls == 0 and menu.infoTableMode == "gt_fleet")
        assert(#requests == 2, "one bounded refresh, repeated clicks do not stack requests: " .. #requests)
        respond({}); tick(2)
        assert(frameText():find(T(8605), 1, true))''')


def test_order_jump_for_a_non_orderable_ship_does_nothing(ui):
    run(ui, '''openFleet(); respond({ mdShip(1, { id = "18446744073709551557" }) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        notShips["18446744073709551557"] = true
        clickButton(T(8633))
        assert(#openedDetails == 0 and menu.infoTableMode == "gt_fleet")''')


def test_a_failing_native_jump_is_logged_and_does_not_break_the_screen(ui):
    run(ui, '''openFleet(); respond({ mdShip(1) }); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        local real = menu.openDetails
        menu.openDetails = function() error("native boom") end
        clickButton(T(8633))
        menu.openDetails = real
        assert(errors[#errors]:find("native boom", 1, true), errors[#errors])
        assert(menu.infoTableMode == "gt_fleet" and #shipRows() == 1)''')


def test_no_jump_buttons_without_a_selected_ship_or_for_a_removed_one(ui):
    run(ui, '''openFleet(); respond({ mdShip(1) }); tick(2)
        local function hasButton(label)
            for _, t in ipairs(menu.infoFrame.tables) do
                for _, row in ipairs(t.rows) do
                    for col = 1, t.cols do
                        local cell = rawget(row, col)
                        if cell and cell.button and cell.text == label then return true end
                    end
                end
            end
            return false
        end
        assert(not hasButton(T(8632)) and not hasButton(T(8633)), "nothing selected")
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        assert(hasButton(T(8632)) and hasButton(T(8633)))
        clickButton(T(8200))
        respond({}); tick(2)
        assert(frameText():find(T(8616), 1, true), "removed selection is reported")
        assert(not hasButton(T(8632)) and not hasButton(T(8633)), "no jump for a removed ship")''')


def test_detail_and_jumps_perform_no_writes_and_no_extra_collection(ui):
    run(ui, '''openFleet()
        respond({ mdShip(1, { activity = "working", leg = "sell", destination = "5", destinationName = "X",
                    cargoCapacity = 10, cargoUsed = 3, cargoWares = { { Name = "Ore", Count = 3 } }, homeSector = "9", homeSectorName = "H" }) })
        tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[1].id }); tick(2)
        clickButton(T(8632)); clickButton(T(8633))
        assert(blackboardWrites == 0 and signals == 0)
        assert(#requests == 1, "only the opening request was sent")''')
