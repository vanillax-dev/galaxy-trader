"""Fleet screen qualification visibility (ticket 04): list badge, detail section, Unqualified count and filter.

The real fleet Lua modules run inside the MapMenu double of test_fleet_ui.py; the MD snapshot and the
settings-changed notification are doubles (tests/fixtures/fleet_qualification.lua). Lua holds no
thresholds: every level shown comes from the snapshot row, so these tests feed the same literals
the MD library reports (S 2, M 4, L 7, XL 10) and assert what the player sees. The MD side is
tests/test_fleet_qualification_md.py; the effective-flag round trip through the engine is an
in-game check.
"""
import pytest

from test_fleet_ui import make_ui, run  # noqa: F401  (make_ui is the shared fixture)

# English texts, see page 77000 ids 8740-8753; "Status" is the existing 8103 and "Unknown" the existing 8629.
QUALIFICATION, UNQUALIFIED, QUALIFIED, RESEARCH, UNKNOWN = 8740, 8745, 8744, 8747, 8629
FIRST_LEVEL = {"s": 2, "m": 4, "l": 7, "xl": 10}


@pytest.fixture(params=["local", "upstream"])
def ui(request, make_ui, mod_root):  # noqa: F811
    lua = make_ui(supported=("onUpdate_on_end",) if request.param == "upstream" else ())
    lua.execute((mod_root / "tests/fixtures/fleet_qualification.lua").read_text(encoding="utf-8"))
    return lua


def open_with(lua, rows, effective=True):
    run(lua, f"openFleet(); respondMods({rows}, {str(effective).lower()}); tick(2)")


MIXED = '''{ qualShip(1, "unqualified", { PilotLevel = 3 }),
            qualShip(2, "qualified", { PilotLevel = 4 }),
            qualShip(3, "qualified", { PilotLevel = 7, ResearchTier = 2 }),
            qualShip(4, "unknown_pilot"),
            qualShip(5, "unknown_class", { PilotLevel = 9 }),
            qualShip(6, "unqualified", { PilotLevel = 1 }) }'''


# --- snapshot facts ---------------------------------------------------------------------------

def test_snapshot_rows_carry_read_only_qualification_facts_and_the_effective_flag(ui):
    open_with(ui, '{ qualShip(1, "unqualified", { Class = "l", PilotLevel = 6, RequiredLevel = 7, ResearchTier = 0 }) }')
    run(ui, '''
        local snapshot = GT_FleetData.view(1).snapshot
        local q = snapshot.ships[1].qualification
        assert(q.state == "unqualified" and q.class == "l" and q.pilotLevel == 6 and q.requiredLevel == 7 and q.researchTier == 0)
        assert(not pcall(function() q.state = "qualified" end), "read-only")
        assert(snapshot.modifications.effective == true and snapshot.modifications.reason == "enabled")''')


def test_a_row_without_qualification_keys_is_unknown(ui):
    run(ui, 'openFleet(); respondMods({ mdShip(1) }, true); tick(2)')
    run(ui, 'assert(GT_FleetData.view(1).snapshot.ships[1].qualification.state == nil)')


@pytest.mark.parametrize("flag", ["nil", "false", "true"])
def test_effective_flag_is_read_from_the_header(ui, flag):
    run(ui, f'''openFleet(); respond({{ qualShip(1, "qualified") }}, {{ ModificationsEffective = {flag} }}); tick(2)
        assert(GT_FleetData.view(1).modifications.effective == ({flag} == true))''')


@pytest.mark.parametrize("damage", [
    'row.QualState = "bogus"',
    'row.QualState = "unqualified"; row.QualRequiredLevel = nil',
    'row.QualPilotLevel = nil',
    'row.QualResearchTier = -1',
    'row.QualClass = 5',
])
def test_inconsistent_qualification_rejects_the_whole_snapshot(ui, damage):
    run(ui, f'''openFleet()
        local row = qualShip(3, "qualified")
        {damage}
        respondMods({{ qualShip(1, "qualified"), qualShip(2, "qualified"), row }}, true); tick(2)
        assert(frameText():find(T(8606), 1, true), frameText())
        assert(#shipRows() == 0)''')


# --- list -------------------------------------------------------------------------------------

def test_list_badges_mark_unqualified_research_and_unknown_ships(ui):
    open_with(ui, MIXED)
    run(ui, f'''
        assert(listColumns() == 5)
        local b = badges()
        assert(b[1] == T({UNQUALIFIED}), b[1])
        assert(b[2] == "", "qualified pilots carry no badge")
        assert(b[3] == T({RESEARCH}), "research block is not shown as unqualified: " .. b[3])
        assert(b[4] == "?" and b[5] == "?", "unknown pilot / class")
        assert(b[6] == T({UNQUALIFIED}))''')


def test_list_without_qualification_has_no_badge_column_and_keeps_pilot_information(ui):
    open_with(ui, MIXED, effective=False)
    run(ui, f'''
        assert(listColumns() == 4 and #badges() == 0)
        local rows = shipRows()
        assert(#rows == 6 and rows[1].cells[3] == "Pilot 1", rows[1].cells[3])
        assert(not frameText():find(T({UNQUALIFIED}), 1, true) and not frameText():find(T({QUALIFICATION}), 1, true))''')


def test_checkbox_selection_still_works_with_the_badge_column(ui):
    open_with(ui, MIXED)
    run(ui, '''local ship = shipRows()[2].id
        mark(ship, true); tick(2)
        assert(isMarked(ship))''')


# --- detail pane ------------------------------------------------------------------------------

CASES = [  # class, level below / at / above the first bonus tier
    (cls, first - 1, first, first + 1) for cls, first in FIRST_LEVEL.items()
]


@pytest.mark.parametrize("cls,below,at,above", CASES)
def test_detail_shows_class_pilot_level_and_required_level(ui, cls, below, at, above):
    first = FIRST_LEVEL[cls]
    rows = ", ".join(
        f'qualShip({i}, "{state}", {{ Class = "{cls}", PilotLevel = {level}, RequiredLevel = {first} }})'
        for i, (state, level) in enumerate([("unqualified", below), ("qualified", at), ("qualified", above)], 1))
    open_with(ui, "{ " + rows + " }")
    for index, (state, level) in enumerate([(UNQUALIFIED, below), (QUALIFIED, at), (QUALIFIED, above)], 1):
        run(ui, f'''selectShip({index})
            local lines = qualificationLines(T({QUALIFICATION}))
            assert(lines, frameText())
            local joined = table.concat(lines, "\\n")
            assert(joined:find(T(8741) .. "|{cls.upper()}", 1, true), joined)
            assert(joined:find(T(8742) .. "|{level}", 1, true), joined)
            assert(joined:find(T(8743) .. "|{first}", 1, true), joined)
            assert(joined:find(T(8103) .. "|" .. T({state}), 1, true), joined)''')


def test_qualification_section_sits_between_the_information_and_the_actions(ui):
    open_with(ui, '{ qualShip(1, "qualified") }')
    run(ui, f'''selectShip(1)
        local text = frameText()
        local info = text:find(T(8108), 1, true)
        local section = text:find(T({QUALIFICATION}), info, true)
        assert(info and section and info < section, text)''')


def test_research_block_is_shown_as_research_with_its_tier_not_as_unqualified(ui):
    open_with(ui, '{ qualShip(1, "qualified", { Class = "s", PilotLevel = 4, RequiredLevel = 2, ResearchTier = 2 }) }')
    run(ui, f'''selectShip(1)
        local joined = table.concat(qualificationLines(T({QUALIFICATION})), "\\n")
        assert(joined:find(T(8103) .. "|" .. T({RESEARCH}), 1, true), joined)
        assert(joined:find((T(8748):gsub("%%1", "2")), 1, true), joined)
        assert(not joined:find(T({UNQUALIFIED}), 1, true))''')


def test_unknown_pilot_and_class_are_shown_as_unknown(ui):
    open_with(ui, '{ qualShip(1, "unknown_pilot"), qualShip(2, "unknown_class", { PilotLevel = 9 }), mdShip(3) }')
    run(ui, f'''
        selectShip(1)
        local pilot = table.concat(qualificationLines(T({QUALIFICATION})), "\\n")
        assert(pilot:find(T(8749), 1, true), pilot)
        assert(not pilot:find(T(8743), 1, true) and not pilot:find(T({UNQUALIFIED}), 1, true) and not pilot:find(T({QUALIFIED}), 1, true), pilot)
        selectShip(2)
        local class = table.concat(qualificationLines(T({QUALIFICATION})), "\\n")
        assert(class:find(T(8750), 1, true) and class:find(T(8742) .. "|9", 1, true), class)
        assert(not class:find(T({UNQUALIFIED}), 1, true) and not class:find(T({QUALIFIED}), 1, true), class)
        selectShip(3)
        local none = table.concat(qualificationLines(T({QUALIFICATION})), "\\n")
        assert(none:find(T(8103) .. "|" .. T({UNKNOWN}), 1, true), none)''')


def test_detail_without_qualification_shows_pilot_information_only(ui):
    open_with(ui, '{ qualShip(1, "unqualified") }', effective=False)
    run(ui, f'''selectShip(1)
        assert(qualificationLines(T({QUALIFICATION})) == nil)
        local text = frameText()
        assert(text:find("Pilot 1", 1, true) and text:find(T(8108), 1, true))
        assert(not text:find(T(8743), 1, true) and not text:find(T({UNQUALIFIED}), 1, true))''')


def test_no_penalty_or_installed_effect_is_shown(ui):
    open_with(ui, '{ qualShip(1, "unqualified") }')
    run(ui, '''selectShip(1)
        local text = frameText():lower()
        assert(not text:find("penalt", 1, true) and not text:find("installed", 1, true), text)''')


# --- summary and filter -----------------------------------------------------------------------

def test_summary_counts_unqualified_research_and_unknown_separately(ui):
    open_with(ui, MIXED)
    run(ui, '''local expected = T(8753):gsub("%%1", "2"):gsub("%%2", "1"):gsub("%%3", "2")
        assert(frameText():find(expected, 1, true), frameText())''')


def test_summary_and_filter_control_are_absent_without_qualification(ui):
    open_with(ui, MIXED, effective=False)
    run(ui, '''assert(not hasButton(T(8751)) and not hasButton(T(8752)))
        assert(not frameText():find(T(8745) .. ":", 1, true), frameText())''')


def test_unqualified_filter_lists_only_unqualified_ships(ui):
    open_with(ui, MIXED)
    run(ui, '''clickButton(T(8751)); tick(2)
        local ids = {}
        for _, e in ipairs(listEntries()) do ids[#ids + 1] = e.name end
        assert(#ids == 2, #ids)
        assert(ids[1]:find("Ship 001", 1, true) and ids[2]:find("Ship 006", 1, true))
        assert(hasButton(T(8752)) and not hasButton(T(8751)), "the toggle offers to show all again")
        clickButton(T(8752)); tick(2)
        assert(#shipRows() == 6)''')


def test_filter_never_lists_research_blocked_or_unknown_ships(ui):
    open_with(ui, '{ qualShip(1, "qualified", { ResearchTier = 1 }), qualShip(2, "unknown_pilot"), qualShip(3, "unknown_class") }')
    run(ui, '''clickButton(T(8751)); tick(2)
        assert(#shipRows() == 0 and frameText():find(T(8694), 1, true), frameText())''')


def test_filter_combines_with_search_and_keeps_the_detail_ship(ui):
    open_with(ui, MIXED)
    run(ui, '''selectShip(2)
        clickButton(T(8751)); tick(2)
        search("Ship 006"); tick(2)
        assert(#shipRows() == 1 and shipRows()[1].cells[1]:find("Ship 006", 1, true))
        assert(frameText():find(T(8103) .. "", 1, true), "the detail ship stays")''')


# --- open-screen transitions ------------------------------------------------------------------

def test_turning_modifications_off_while_open_hides_everything_and_clears_the_filter(ui):
    open_with(ui, MIXED)
    run(ui, f'''selectShip(1); clickButton(T(8751)); tick(2)
        assert(#shipRows() == 2)
        local requests_before = #requests
        settingsChanged(false); tick(2)
        assert(listColumns() == 4 and #badges() == 0)
        assert(#shipRows() == 6, "the Unqualified filter is cleared, not left hiding ships")
        assert(qualificationLines(T({QUALIFICATION})) == nil)
        assert(not hasButton(T(8751)) and not hasButton(T(8752)))
        assert(frameText():find("Pilot 1", 1, true), "unrelated pilot information stays")
        assert(#requests == requests_before, "no new snapshot is needed")
        settingsChanged(true); tick(2)
        assert(listColumns() == 5 and badges()[1] == T({UNQUALIFIED}))
        assert(#shipRows() == 6, "the cleared filter does not come back")
        assert(hasButton(T(8751)) and qualificationLines(T({QUALIFICATION})))''')


def test_vanilla_xp_mode_is_an_effective_off_too(ui):
    open_with(ui, MIXED)
    run(ui, f'''settingsChanged(false, "vanilla_xp_mode"); tick(2)
        assert(GT_FleetData.view(1).modifications.reason == "vanilla_xp_mode")
        assert(listColumns() == 4 and qualificationLines(T({QUALIFICATION})) == nil)''')


def test_turning_modifications_on_while_open_shows_the_elements_without_a_refresh(ui):
    open_with(ui, MIXED, effective=False)
    run(ui, f'''local sent = #requests
        settingsChanged(true); tick(2)
        assert(listColumns() == 5 and badges()[1] == T({UNQUALIFIED}))
        assert(hasButton(T(8751)))
        assert(#requests == sent)''')


def test_a_snapshot_that_reports_off_hides_and_clears_the_filter(ui):
    open_with(ui, MIXED)
    run(ui, f'''clickButton(T(8751)); tick(2)
        assert(#shipRows() == 2)
        clickButton(T(8200))
        respondMods({{ qualShip(1, "unqualified"), qualShip(2, "qualified") }}, false, "vanilla_xp_mode"); tick(2)
        assert(listColumns() == 4 and #shipRows() == 2 and not hasButton(T(8751)))''')


def test_the_settings_event_wins_over_an_older_snapshot_reply(ui):
    open_with(ui, MIXED)
    run(ui, '''clickButton(T(8200))
        local pending = requests[#requests]
        settingsChanged(false); tick(2)
        respondMods(mdShips(2), true, "enabled"); tick(2) -- collected before the change, read after it
        assert(listColumns() == 4, "the newer event decides")''')


def test_indicators_follow_the_next_snapshot_after_training_exchange_or_reassignment(ui):
    open_with(ui, '{ qualShip(1, "unqualified", { PilotLevel = 3 }), qualShip(2, "qualified", { PilotLevel = 5 }) }')
    run(ui, f'''assert(badges()[1] == T({UNQUALIFIED}) and badges()[2] == "")
        clickButton(T(8200))
        -- training finished for ship 1, the pilots of both ships were exchanged
        respondMods({{ qualShip(1, "qualified", {{ PilotLevel = 4 }}), qualShip(2, "unqualified", {{ PilotLevel = 3 }}) }}, true)
        tick(2)
        assert(badges()[1] == "" and badges()[2] == T({UNQUALIFIED}))''')


def test_a_settings_event_without_a_valid_payload_changes_nothing(ui):
    open_with(ui, MIXED)
    run(ui, '''board["$GT_FleetModifications"] = { Effective = "yes" }
        raise("gt.fleetModificationsChanged"); tick(2)
        assert(listColumns() == 5)
        assert(errors[#errors]:find("modifications", 1, true), errors[#errors])
        board["$GT_FleetModifications"] = nil
        raise("gt.fleetModificationsChanged"); tick(2)
        assert(listColumns() == 5)''')


def test_settings_events_are_ignored_while_the_screen_is_closed(ui):
    open_with(ui, MIXED)
    run(ui, '''menu.cleanup()
        local reads, builds, refreshes = blackboardReads, frameBuilds, refreshCalls
        settingsChanged(false); tick(20)
        assert(blackboardReads == reads and frameBuilds == builds and refreshCalls == refreshes)''')


def test_a_settings_event_rebuilds_once_and_does_not_poll(ui):
    open_with(ui, MIXED)
    run(ui, '''local builds = frameBuilds
        settingsChanged(false); tick(50)
        assert(frameBuilds == builds + 1, frameBuilds - builds)
        assert(#requests == 1)''')


def test_qualification_screen_performs_no_writes(ui):
    open_with(ui, MIXED)
    run(ui, '''local events = #uiEvents
        selectShip(1); clickButton(T(8751)); tick(2); clickButton(T(8752)); settingsChanged(false); settingsChanged(true); tick(2)
        assert(blackboardWrites == 0 and signals == 0)
        assert(#uiEvents == events, "no request or action event leaves the screen")''')
