"""Fleet screen bulk edit: notification preferences and trade preferences on mixed-role selections.

Same seam and engine double as test_fleet_bulk_edit.py (ticket 08): the real fleet Lua modules and
order-settings policy/validation inside the MapMenu double, driven through the rendered controls;
the native order API is the double in tests/fixtures/fleet_bulk.lua. Declared scales per role follow
the order XML (notifications 0-2 on MK1/MK2/MK3/Miner, logbook entries on all five, distance penalty
0-100 step 5 on MK3/MK4, backtrack tolerance 0-5 on MK1/MK4). That the engine applies each setting
is an in-game check.
"""
import pytest

from test_fleet_bulk_edit import ui  # noqa: F401  (ticket 08 fixture: fleet UI + engine double)
from test_fleet_ui import make_ui, run  # noqa: F401

NOTIFY, LOGBOOK = "Notification Level", "Logbook Entries"
PENALTY, BACKTRACK = "Distance Penalty %", "Backtrack Tolerance"
EDIT_NOTIFY, EDIT_TRADE, EDIT_RANGE = 8820, 8821, 8760


@pytest.fixture
def lua(ui):  # noqa: F811
    run(ui, 'texts["1001/2617"], texts["1001/2618"] = "Yes", "No"')
    return ui


# One ship per role plus an Assist member.
FLEET = '''
    gtShip(1, "GalaxyTraderMK3", { notify = 1, logbook = true, penalty = 50 })
    gtShip(2, "GalaxyTraderMK1", { notify = 2, logbook = false, backtrack = 1 })
    gtShip(3, "GalaxyTraderMK2", { notify = 1, logbook = true })
    gtShip(4, "GalaxyTraderMK4Supply", { logbook = true, penalty = 30, backtrack = 2 })
    gtShip(5, "GalaxyMiner", { notify = 0, logbook = false })
    gtShip(6, "Assist")
    openFleet()
    respond({ mdShip(1), mdShip(2, { role = "GalaxyTraderMK1" }), mdShip(3, { role = "GalaxyTraderMK2" }),
              mdShip(4, { role = "GalaxyTraderMK4Supply" }), mdShip(5, { role = "GalaxyMiner" }),
              mdShip(6, { sub = true, commander = shipId(1) }) })
    tick(2)
    function label(i) return string.format("Ship %03d (GT-%03d)", i, i) end
'''


def open_edit(lua, text_id, marked=(1, 2, 3, 4, 5, 6)):
    marks = "; ".join(f"mark(shipId({i}), true)" for i in marked)
    run(lua, f'''{FLEET}
        {marks}; tick(2)
        clickButton(T({text_id})); tick(2)''')


def test_notification_level_is_offered_on_every_role_that_declares_it(lua):
    open_edit(lua, EDIT_NOTIFY)
    run(lua, f'''
        local text = editText()
        assert(text:find(T({EDIT_NOTIFY}), 1, true), text)
        assert(text:find("{NOTIFY} - Current: mixed, 0 to 2", 1, true), text)
        assert(valueOptions("{NOTIFY}") == "keep,0,1,2", valueOptions("{NOTIFY}"))
        chooseValue("{NOTIFY}", 2); tick(2)
        local function line(i) return editLine(label(i)) end
        assert(line(1) == T(8771) .. ": {NOTIFY}: 1 to 2 - " .. T(8769), line(1))
        assert(line(2) == T(8772), "MK1 already at 2: " .. line(2))
        assert(line(3) == T(8771) .. ": {NOTIFY}: 1 to 2 - " .. T(8769), line(3))
        assert(line(4) == T(8776) .. ": " .. T(8778), "MK4 has no notification level: " .. line(4))
        assert(line(5) == T(8771) .. ": {NOTIFY}: 0 to 2 - " .. T(8769), line(5))
        assert(line(6) == T(8776) .. ": " .. T(8777), "assist member: " .. line(6))
        assert(#writes == 0, "previewing writes nothing")
        clickEdit(T(8766)); tick(2)
        assert(param(1, "notifications") == 2 and param(3, "notifications") == 2 and param(5, "notifications") == 2)
        assert(param(1, "logbookentries") == 1 and param(5, "logbookentries") == 0, "untouched field unchanged")
        assert(writesTo(2) == 0 and writesTo(4) == 0 and writesTo(6) == 0)
        local summary = T(8784):gsub("%%1", "3"):gsub("%%2", "3"):gsub("%%3", "0"):gsub("%%4", "0")
        assert(editText():find(summary, 1, true), editText())''')


def test_logbook_entries_switch_on_every_role_and_are_written_as_the_native_editor_does(lua):
    open_edit(lua, EDIT_NOTIFY)
    run(lua, f'''
        local text = editText()
        local mixed = T(8822):gsub("%%1", "3"):gsub("%%2", "2")
        assert(text:find("{LOGBOOK} - Current: " .. mixed, 1, true), text)
        assert(valueOptions("{LOGBOOK}") == "keep,true,false", valueOptions("{LOGBOOK}"))
        chooseValue("{LOGBOOK}", false); tick(2)
        local function line(i) return editLine(label(i)) end
        assert(line(1) == T(8771) .. ": {LOGBOOK}: Yes to No - " .. T(8769), line(1))
        assert(line(2) == T(8772), line(2))
        assert(line(4) == T(8771) .. ": {LOGBOOK}: Yes to No - " .. T(8769), "MK4 declares logbook entries: " .. line(4))
        assert(line(6) == T(8776) .. ": " .. T(8777), line(6))
        clickEdit(T(8766)); tick(2)
        for _, i in ipairs({{1, 3, 4}}) do
            assert(param(i, "logbookentries") == 0, "ship " .. i)
            assert(editLine(label(i)) == T(8774), editLine(label(i)))
        end
        assert(param(1, "notifications") == 1 and param(3, "notifications") == 1, "untouched field unchanged")
        assert(writesTo(2) == 0 and writesTo(5) == 0 and writesTo(6) == 0)
        assert(editText():find("{LOGBOOK} - Current: ", 1, true))''')


def test_a_role_lacking_one_changed_field_is_incompatible_for_the_whole_edit(lua):
    open_edit(lua, EDIT_NOTIFY, marked=(1, 4))
    run(lua, f'''chooseValue("{LOGBOOK}", false); chooseValue("{NOTIFY}", 2); tick(2)
        assert(editLine(label(4)) == T(8776) .. ": " .. T(8778), "no partial apply: " .. editLine(label(4)))
        clickEdit(T(8766)); tick(2)
        assert(writesTo(4) == 0 and param(4, "logbookentries") == 1)
        assert(param(1, "logbookentries") == 0 and param(1, "notifications") == 2)''')


def test_distance_penalty_uses_its_declared_steps_on_mk3_and_mk4_only(lua):
    open_edit(lua, EDIT_TRADE)
    run(lua, f"""
        local text = editText()
        assert(text:find(T({EDIT_TRADE}), 1, true), text)
        assert(text:find("{PENALTY} - Current: mixed, 30 to 50", 1, true), text)
        assert(valueOptions("{PENALTY}") == "keep,0,5,10,15,20,25,30,35,40,45,50,55,60,65,70,75,80,85,90,95,100",
               valueOptions("{PENALTY}"))
        chooseValue("{PENALTY}", 70); tick(2)
        local function line(i) return editLine(label(i)) end
        assert(line(1) == T(8771) .. ": {PENALTY}: 50 to 70 - " .. T(8769), line(1))
        assert(line(4) == T(8771) .. ": {PENALTY}: 30 to 70 - " .. T(8769), line(4))
        for _, i in ipairs({{2, 3, 5}}) do
            assert(line(i) == T(8776) .. ": " .. T(8778), "ship " .. i .. ": " .. line(i))
        end
        clickEdit(T(8766)); tick(2)
        assert(param(1, "distancepenalty") == 70 and param(4, "distancepenalty") == 70)
        assert(param(4, "backtrackTolerance") == 2, "untouched field unchanged")
        assert(writesTo(2) == 0 and writesTo(3) == 0 and writesTo(5) == 0 and writesTo(6) == 0)""")


def test_backtrack_tolerance_is_not_edited_where_the_ships_other_settings_make_it_unused(lua):
    run(lua, f"""
        gtShip(1, "GalaxyTraderMK1", {{ backtrack = 1 }})
        gtShip(2, "GalaxyTraderMK1", {{ backtrack = 1, multitrade = false }})
        gtShip(3, "GalaxyTraderMK4Supply", {{ backtrack = 1, maxTrades = 1, buy = 2 }})
        gtShip(4, "GalaxyTraderMK4Supply", {{ backtrack = 2, maxTrades = 2 }})
        openFleet()
        respond({{ mdShip(1, {{ role = "GalaxyTraderMK1" }}), mdShip(2, {{ role = "GalaxyTraderMK1" }}),
                   mdShip(3, {{ role = "GalaxyTraderMK4Supply" }}), mdShip(4, {{ role = "GalaxyTraderMK4Supply" }}) }})
        tick(2)
        for i = 1, 4 do mark(shipId(i), true) end; tick(2)
        clickButton(T({EDIT_TRADE})); tick(2)
        local function label(i) return string.format("Ship %03d (GT-%03d)", i, i) end
        assert(editText():find("{BACKTRACK} - Current: mixed, 1 to 2", 1, true), editText())
        chooseValue("{BACKTRACK}", 3); tick(2)
        assert(editLine(label(1)) == T(8771) .. ": {BACKTRACK}: 1 to 3 - " .. T(8769), editLine(label(1)))
        assert(editLine(label(2)) == T(8776) .. ": " .. T(8823), "multi-trade off: " .. editLine(label(2)))
        assert(editLine(label(3)) == T(8776) .. ": " .. T(8823), "one trade per trip: " .. editLine(label(3)))
        engine[shipId(4)].default.params[5].value = 1
        clickEdit(T(8766)); tick(2)
        assert(param(1, "backtrackTolerance") == 3)
        assert(writesTo(2) == 0 and writesTo(3) == 0 and param(2, "backtrackTolerance") == 1)
        assert(writesTo(4) == 0 and editLine(label(4)) == T(8773) .. ": " .. T(8823),
               "became unused after the preview: " .. tostring(editLine(label(4))))""")


def test_one_edit_at_a_time_across_settings_and_cancel_writes_nothing(lua):
    open_edit(lua, EDIT_NOTIFY)
    run(lua, f"""
        for _, id in ipairs({{ {EDIT_NOTIFY}, {EDIT_TRADE}, {EDIT_RANGE} }}) do
            assert(buttonActive(T(id)) == false, "edit open: " .. T(id))
        end
        chooseValue("{NOTIFY}", 0); chooseValue("{LOGBOOK}", true); tick(2)
        clickEdit(T(8767)); tick(2)
        assert(#writes == 0 and param(1, "notifications") == 1 and param(2, "logbookentries") == 0)
        assert(buttonActive(T({EDIT_TRADE})), "can open another setting")""")


def test_inherited_commander_settings_and_the_auto_range_note(lua):
    run(lua, f"""
        gtShip(1, "GalaxyTraderMK3", {{ notify = 1 }})
        gtShip(2, "GalaxyTraderMK3", {{ notify = 1, commander = shipId(1) }})
        gtShip(3, "GalaxyTraderMK1", {{ notify = 1, auto = true }})
        openFleet(); respond({{ mdShip(1), mdShip(2), mdShip(3, {{ role = "GalaxyTraderMK1" }}) }}); tick(2)
        for i = 1, 3 do mark(shipId(i), true) end; tick(2)
        clickButton(T({EDIT_NOTIFY})); tick(2); chooseValue("{NOTIFY}", 2); tick(2)
        local function label(i) return string.format("Ship %03d (GT-%03d)", i, i) end
        assert(editLine(label(2)) == T(8776) .. ": " .. T(8777), "commander's value is used: " .. editLine(label(2)))
        assert(editLine(label(3)) == T(8771) .. ": {NOTIFY}: 1 to 2 - " .. T(8769),
               "auto range only concerns the range edit: " .. editLine(label(3)))""")
