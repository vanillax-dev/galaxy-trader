"""Fleet screen Attention needed view (ticket 06) and the Activity filter.

The real fleet Lua modules run inside the MapMenu double of test_fleet_ui.py; MD replies are doubles
(tests/fixtures/fleet_attention.lua builds rows the way GT_Fleet_ReadReasons publishes them). Which
recorded reasons need attention is the fleet model's rule; the expected texts are the English page
77000 strings, the expected durations worked out by hand from the literal times below.
"""
import pytest

from test_fleet_ui import make_ui, run  # noqa: F401  (make_ui is the shared fixture)

ATTENTION, SUMMARY, ALL_ACTIVITIES = 8790, 8791, 8792
NO_TRADE, FUNDS, TRADE_RULES, ROUTE, NO_HOME, UNREACHABLE, CARGO = 8793, 8794, 8795, 8796, 8797, 8798, 8799
TRAINING_FUNDS, TRAINING_STATION, UNKNOWN_REASON = 8800, 8801, 8802
FOR, AT_LEAST, NO_DURATION, STALE = 8803, 8804, 8805, 8806
UNQUALIFIED, SHOW_ALL, DIAGNOSE, ACADEMY, EXCHANGE = 8745, 8752, 8701, 9910, 8703


@pytest.fixture(params=["local", "upstream"])
def ui(request, make_ui, mod_root):  # noqa: F811
    lua = make_ui(supported=("onUpdate_on_end",) if request.param == "upstream" else ())
    for name in ("fleet_qualification.lua", "fleet_actions.lua", "fleet_attention.lua"):
        lua.execute((mod_root / "tests/fixtures" / name).read_text(encoding="utf-8"))
    return lua


def open_with(lua, rows, effective=True):
    run(lua, f"openFleet(); respondMods({rows}, {str(effective).lower()}); tick(2)")


def attention_of(lua, index):
    """Attention lines of the index-th listed ship, or None."""
    run(lua, f"selectShip({index}); _lines = attentionLines()")
    lines = lua.globals()._lines
    return None if lines is None else [lines[i] for i in range(1, len(lines) + 1)]


def text(lua, code):
    lua.execute(f"_t = {code}")
    return lua.globals()._t


def label(lua, text_id):
    return text(lua, f"T({text_id})")


def line(lua, reason, duration_id, clock=None):
    """Expected 'reason|duration' detail line; clock fills %1 of the duration text when given."""
    value = text(lua, f'fmt({duration_id}, "{clock}")') if clock else label(lua, duration_id)
    return label(lua, reason) + "|" + value


# --- snapshot facts ---------------------------------------------------------------------------

def test_rows_carry_the_recorded_reason_facts_read_only(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 400, false }, unreachable = true,'
                  ' training = "training_unavailable_station" }) }')
    run(ui, '''local row = GT_FleetData.view(1).snapshot.ships[1]
        assert(row.noTrade.reason == "no_trade" and row.noTrade.since == 400 and row.noTrade.sinceExact == false)
        assert(row.opUnreachable == true and row.opCargoDisposal == false)
        assert(row.trainingState == "training_unavailable_station")
        assert(not pcall(function() row.noTrade.reason = "busy" end), "read-only")''')


def test_a_row_without_reason_keys_has_no_reasons(ui):
    run(ui, '''openFleet(); respondMods({ mdShip(1) }, true); tick(2)
        local row = GT_FleetData.view(1).snapshot.ships[1]
        assert(row.noTrade == nil and row.opUnreachable == false and row.trainingState == nil)''')


@pytest.mark.parametrize("damage", [
    "row.NoTradeReason = 7",
    "row.NoTradeReason = nil",
    "row.NoTradeSince = -1",
    "row.NoTradeSince = 1001",  # after the snapshot was observed (gameTime 1000)
    "row.NoTradeSinceExact = 'yes'",
    "row.TrainingState = 3",
])
def test_invalid_reason_facts_reject_the_whole_snapshot(ui, damage):
    run(ui, f'''openFleet()
        local row = attShip(2, {{ noTrade = {{ "no_trade", 500 }} }})
        {damage}
        respondMods({{ attShip(1), row }}, true); tick(2)
        assert(frameText():find(T(8606), 1, true), frameText())
        assert(#shipRows() == 0)''')


# --- ordinary waiting versus actionable reasons ----------------------------------------------

ORDINARY = '''{ attShip(1, { activity = "waiting" }),
              attShip(2, { activity = "waiting", noTrade = { "busy", 900 } }),
              attShip(3, { activity = "searching", noTrade = { "home_refresh", 990 } }),
              attShip(4, { activity = "training" }),
              attShip(5, { activity = "repair" }),
              attShip(6, { activity = "resupply" }),
              attShip(7, { activity = "unknown" }),
              attShip(8, { activity = "training", training = "training_in_progress" }),
              attShip(9, { activity = "waiting", training = "needs_training" }) }'''


def test_ordinary_waiting_training_and_maintenance_are_not_attention(ui):
    open_with(ui, ORDINARY)
    for index in range(1, 10):
        assert attention_of(ui, index) is None, index
    run(ui, f'''assert(frameText():find(fmt({SUMMARY}, 0), 1, true), frameText())
        clickButton(T({ATTENTION})); tick(2)
        assert(#shipRows() == 0 and frameText():find(T(8694), 1, true))''')


@pytest.mark.parametrize("code, label", [
    ("no_trade", NO_TRADE), ("insufficient_funds", FUNDS), ("trade_rules_violation", TRADE_RULES),
    ("route_illegal_pre_transit", ROUTE), ("no_home_sector", NO_HOME), ("no_training_stations", TRAINING_STATION),
])
@pytest.mark.parametrize("activity", ["waiting", "searching"])
def test_a_recorded_no_trade_reason_of_a_waiting_or_searching_ship_needs_attention(ui, code, label, activity):
    open_with(ui, f'{{ attShip(1, {{ activity = "{activity}", noTrade = {{ "{code}", 700 }} }}) }}')
    lines = attention_of(ui, 1)
    assert lines[0] == line(ui, label, FOR, "0:05:00"), lines


def test_a_no_trade_record_of_a_ship_that_is_working_again_is_not_shown(ui):
    open_with(ui, '{ attShip(1, { activity = "working", noTrade = { "no_trade", 700 } }) }')
    assert attention_of(ui, 1) is None


@pytest.mark.parametrize("activity", ["training", "repair", "resupply", "exchange", "retreat"])
def test_a_no_trade_record_is_not_shown_while_the_ship_does_something_else(ui, activity):
    open_with(ui, f'{{ attShip(1, {{ activity = "{activity}", noTrade = {{ "no_trade", 700 }} }}) }}')
    assert attention_of(ui, 1) is None


@pytest.mark.parametrize("flags, label", [("unreachable = true", UNREACHABLE), ("disposal = true", CARGO)])
def test_op_state_flags_need_attention_with_an_unknown_duration(ui, flags, label):
    open_with(ui, f'{{ attShip(1, {{ activity = "unknown", {flags} }}) }}')
    assert attention_of(ui, 1)[0] == line(ui, label, NO_DURATION)


def test_unsellable_cargo_is_not_attention_while_the_ship_is_selling_it(ui):
    open_with(ui, '{ attShip(1, { activity = "working", disposal = true }) }')
    assert attention_of(ui, 1) is None


@pytest.mark.parametrize("state, label", [("training_unavailable_funds", TRAINING_FUNDS),
                                          ("training_unavailable_station", TRAINING_STATION)])
def test_a_blocked_training_needs_attention_even_while_trading(ui, state, label):
    open_with(ui, f'{{ attShip(1, {{ activity = "working", training = "{state}" }}) }}')
    assert attention_of(ui, 1)[0] == line(ui, label, NO_DURATION)


def test_the_same_reason_from_two_records_is_listed_once_with_its_known_duration(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", training = "training_unavailable_station",'
                  ' noTrade = { "no_training_stations", 400 } }) }')
    lines = [entry for entry in attention_of(ui, 1) if not entry.startswith("[")]
    assert lines == [line(ui, TRAINING_STATION, FOR, "0:10:00")], lines


def test_several_reasons_are_listed_in_a_fixed_order(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 950 }, unreachable = true,'
                  ' training = "training_unavailable_funds", qual = "unqualified" }) }')
    labels = [entry.split("|")[0] for entry in attention_of(ui, 1) if not entry.startswith("[")]
    assert labels == [label(ui, i) for i in (UNQUALIFIED, TRAINING_FUNDS, NO_TRADE, UNREACHABLE)], labels


# --- unknown and stale reasons ----------------------------------------------------------------

@pytest.mark.parametrize("code", ["", "no_cargo", "legacy_pathfinding_resume_removed", "something_new"])
def test_an_unexplained_no_trade_reason_is_labelled_unknown(ui, code):
    open_with(ui, f'{{ attShip(1, {{ activity = "waiting", noTrade = {{ "{code}", 940 }} }}) }}')
    assert attention_of(ui, 1)[0] == line(ui, UNKNOWN_REASON, FOR, "0:01:00")


def test_a_no_trade_record_without_a_known_activity_is_labelled_stale(ui):
    open_with(ui, '{ attShip(1, { activity = "unknown", noTrade = { "no_trade", 880 } }), '
                  'attShip(2, { noTrade = { "no_trade", 880 } }) }')
    for index in (1, 2):
        lines = attention_of(ui, index)
        assert lines[0] == line(ui, NO_TRADE, FOR, "0:02:00"), lines
        assert lines[1] == label(ui, STALE) + "|", lines


def test_current_reasons_are_not_labelled_stale(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 880 }, unreachable = true }) }')
    assert not any(label(ui, STALE) in entry for entry in attention_of(ui, 1))


def test_a_possibly_trimmed_history_shows_a_lower_bound(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 280, false } }) }')
    assert attention_of(ui, 1)[0] == line(ui, NO_TRADE, AT_LEAST, "0:12:00")


# --- changing durations -----------------------------------------------------------------------

def test_durations_follow_the_observation_time_of_each_snapshot(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 700 } }) }')
    assert attention_of(ui, 1)[0] == line(ui, NO_TRADE, FOR, "0:05:00")
    run(ui, '''gameTime = 1600; clickButton(T(8200))
        respondMods({ attShip(1, { activity = "searching", noTrade = { "no_trade", 700 } }) }, true); tick(2)''')
    assert attention_of(ui, 1)[0] == line(ui, NO_TRADE, FOR, "0:15:00")
    run(ui, '''gameTime = 1700; clickButton(T(8200))
        respondMods({ attShip(1, { activity = "waiting", noTrade = { "insufficient_funds", 1640 } }) }, true); tick(2)''')
    assert attention_of(ui, 1)[0] == line(ui, FUNDS, FOR, "0:01:00")


def test_durations_do_not_grow_between_snapshots(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 700 } }) }')
    run(ui, '''selectShip(1); local builds = frameBuilds
        gameTime = 5000; mark(shipRows()[1].id, true); tick(2)
        assert(frameBuilds > builds, "the frame was rebuilt")''')
    assert attention_of(ui, 1)[0] == line(ui, NO_TRADE, FOR, "0:05:00")


def test_a_cleared_reason_leaves_the_attention_view_with_the_next_snapshot(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 700 } }), attShip(2, { unreachable = true }) }')
    run(ui, f'''clickButton(T({ATTENTION})); tick(2)
        assert(#shipRows() == 2)
        clickButton(T(8200)); respondMods({{ attShip(1, {{ activity = "working" }}), attShip(2, {{ unreachable = true }}) }}, true)
        tick(2)
        assert(listedNames():find("Ship 002", 1, true) and not listedNames():find("Ship 001", 1, true), listedNames())''')


# --- qualification visibility -----------------------------------------------------------------

QUAL_MIX = '''{ attShip(1, { activity = "working", qual = "unqualified" }),
               attShip(2, { activity = "waiting", noTrade = { "no_trade", 700 } }),
               attShip(3, { activity = "working", qual = "unknown_pilot" }),
               attShip(4, { activity = "working", qual = "qualified" }) }'''


def test_unqualified_pilots_are_attention_entries_while_qualification_is_shown(ui):
    open_with(ui, QUAL_MIX)
    assert attention_of(ui, 1)[0] == line(ui, UNQUALIFIED, NO_DURATION)
    assert attention_of(ui, 3) is None and attention_of(ui, 4) is None, "unknown pilot and qualified are not unqualified"
    run(ui, f'''clickButton(T({ATTENTION})); tick(2)
        assert(listedNames() == "Ship 001 (GT-001),Ship 002 (GT-002)", listedNames())''')


def test_unqualified_entries_vanish_when_qualification_is_hidden_and_others_remain(ui):
    open_with(ui, QUAL_MIX)
    run(ui, f'''clickButton(T({ATTENTION})); tick(2)
        assert(frameText():find(fmt({SUMMARY}, 2), 1, true))
        settingsChanged(false); tick(2)
        assert(listedNames() == "Ship 002 (GT-002)", listedNames())
        assert(frameText():find(fmt({SUMMARY}, 1), 1, true), frameText())
        settingsChanged(true); tick(2)
        assert(listedNames() == "Ship 001 (GT-001),Ship 002 (GT-002)", listedNames())''')
    run(ui, "settingsChanged(false); tick(2)")
    assert not any(label(ui, UNQUALIFIED) in entry for entry in attention_of(ui, 1))


def test_a_snapshot_without_effective_modifications_has_no_unqualified_entries(ui):
    open_with(ui, QUAL_MIX, effective=False)
    run(ui, f'''clickButton(T({ATTENTION})); tick(2)
        assert(listedNames() == "Ship 002 (GT-002)", listedNames())''')


# --- the view: filter, list column, controls ---------------------------------------------------

def test_attention_filter_lists_only_entries_with_their_main_reason_and_duration(ui):
    open_with(ui, '''{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 700 } }),
                       attShip(2, { activity = "working" }),
                       attShip(3, { activity = "unknown", unreachable = true }) }''')
    run(ui, f'''local before = listColumns()
        clickButton(T({ATTENTION})); tick(2)
        assert(listColumns() == before + 1, "an attention column before the check box")
        assert(listedNames() == "Ship 001 (GT-001),Ship 003 (GT-003)", listedNames())
        local col = attentionColumn()
        assert(col[1] == T({NO_TRADE}) .. " - " .. fmt({FOR}, "0:05:00"), col[1])
        assert(col[2] == T({UNREACHABLE}) .. " - " .. T({NO_DURATION}), col[2])
        local ship = shipRows()[1].id
        mark(ship, true); tick(2)
        assert(isMarked(ship), "the check box is still the last column")
        assert(hasButton(T({SHOW_ALL})))
        clickButton(T({SHOW_ALL})); tick(2)
        assert(#shipRows() == 3 and listColumns() == before)''')


def test_attention_filter_combines_with_search(ui):
    open_with(ui, '''{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 700 } }),
                       attShip(2, { activity = "waiting", noTrade = { "no_trade", 700 } }) }''')
    run(ui, f'''clickButton(T({ATTENTION})); tick(2)
        search("Ship 002"); tick(2)
        assert(listedNames() == "Ship 002 (GT-002)", listedNames())''')


def test_entry_controls_offer_the_relevant_actions_and_say_why_unavailable(ui):
    open_with(ui, '''{ attShip(1, { activity = "working", qual = "unqualified",
                                    codes = { Diagnose = "ok", Academy = "noCourses", Rename = "ok", Promote = "ok",
                                              Exchange = "notFleetCommander" } }),
                       attShip(2, { activity = "waiting", noTrade = { "no_trade", 700 } }) }''')
    lines = attention_of(ui, 1)
    buttons = [entry for entry in lines if entry.startswith("[")]
    assert buttons == ["[" + label(ui, ACADEMY) + ":off]|" + label(ui, 8713),
                       "[" + label(ui, EXCHANGE) + ":off]|" + label(ui, 8718)], buttons
    buttons = [entry for entry in attention_of(ui, 2) if entry.startswith("[")]
    assert buttons == ["[" + label(ui, DIAGNOSE) + "]|"], buttons


def test_an_entry_control_launches_through_the_shared_action_path(ui):
    open_with(ui, '{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 700 } }) }')
    run(ui, f'''selectShip(1)
        clickAttentionButton(T({DIAGNOSE})); tick(2)
        local sent = launches()
        assert(#sent == 1 and sent[1].value.action == "diagnose", #sent)
        assert(actionRow(T({DIAGNOSE})).active == false, "pending like the action band")''')


# --- activity filter --------------------------------------------------------------------------

ACTIVITY_MIX = '''{ attShip(1, { activity = "working" }), attShip(2, { activity = "waiting" }),
                   attShip(3, { activity = "working" }), attShip(4) }'''


def test_activity_filter_offers_the_snapshot_activities_with_counts(ui):
    open_with(ui, ACTIVITY_MIX)
    run(ui, f'''local options, start = dropdownOptions("all_activities")
        assert(start == "all_activities")
        local labels = {{}}
        for i, o in ipairs(options) do labels[i] = o.id .. "=" .. o.text end
        local joined = table.concat(labels, ";")
        assert(joined == "all_activities=" .. T({ALL_ACTIVITIES}) .. ";unknown=" .. fmt(8688, T(8629), 1)
            .. ";waiting=" .. fmt(8688, T(8622), 1) .. ";working=" .. fmt(8688, T(8621), 2), joined)''')


def test_activity_filter_lists_only_that_activity_and_keeps_an_emptied_option(ui):
    open_with(ui, ACTIVITY_MIX)
    run(ui, '''choose("working"); tick(2)
        assert(listedNames() == "Ship 001 (GT-001),Ship 003 (GT-003)", listedNames())
        clickButton(T(8200)); respondMods({ attShip(1, { activity = "waiting" }) }, true); tick(2)
        assert(#shipRows() == 0)
        local options, start = dropdownOptions("all_activities")
        assert(start == "working")
        assert(options[#options].id == "working" and options[#options].text == fmt(8688, T(8621), 0))
        choose("all_activities"); tick(2)
        assert(#shipRows() == 1)''')


def test_activity_and_attention_filters_combine(ui):
    open_with(ui, '''{ attShip(1, { activity = "waiting", noTrade = { "no_trade", 700 } }),
                       attShip(2, { activity = "waiting" }),
                       attShip(3, { activity = "unknown", unreachable = true }) }''')
    run(ui, f'''choose("waiting"); clickButton(T({ATTENTION})); tick(2)
        assert(listedNames() == "Ship 001 (GT-001)", listedNames())''')


# --- observation only -------------------------------------------------------------------------

def test_the_attention_view_performs_no_writes_and_sends_no_requests(ui):
    open_with(ui, QUAL_MIX)
    run(ui, f'''local events, sent = #uiEvents, #requests
        selectShip(1); clickButton(T({ATTENTION})); tick(2); choose("waiting"); tick(2)
        settingsChanged(false); tick(2); clickButton(T({SHOW_ALL})); tick(2); choose("all_activities"); tick(20)
        assert(blackboardWrites == 0 and signals == 0)
        assert(#uiEvents == events and #requests == sent)''')
