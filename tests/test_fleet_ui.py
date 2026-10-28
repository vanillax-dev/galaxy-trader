"""Fleet screen tracer: the real fleet Lua modules inside a MapMenu double.

The UIX callback registry comes from the real local menu_map.xpl; the GT files are loaded in
ui.xml order. MD replies, the engine API and the native MapMenu lifecycle are doubles
(tests/fixtures/fleet_ui.lua). MD collection itself is an in-game check.
"""
import re
import xml.etree.ElementTree as ET

import pytest
from lupa import LuaRuntime

UIX_MAP = "mods/kuertee_ui_extensions/ui/addons/ego_detailmonitor/menu_map.xpl"
FLEET_FILES = ("gt_ui_library.lua", "gt_lua_player_bridge.lua", "gt_pilot_data_bridge.lua")
MALFORMED, UNSUPPORTED = 8606, 8607


def english(mod_root):
    root = ET.parse(mod_root / "t" / "0001-l044.xml").getroot()
    page = next(p for p in root.iter("page") if p.get("id") == "77000")
    return {int(t.get("id")): t.text or "" for t in page.iter("t")}


def ui_files(mod_root):
    """Files the packaged game loads (comments in ui.xml are not loaded)."""
    names = [f.get("name") for f in ET.parse(mod_root / "ui.xml").getroot().iter("file")]
    return [n for n in names if n.split("/")[-1] in FLEET_FILES or n.split("/")[-1].startswith("gt_fleet_")]


def extract(source, pattern):
    match = re.search(pattern, source, re.S)
    assert match, pattern
    return match[0]


@pytest.fixture
def make_ui(mod_root, workspace_root):
    texts = english(mod_root)

    def build(unsupported=(), supported=()):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute((mod_root / "tests/fixtures/fleet_ui.lua").read_text(encoding="utf-8"))
        uix = (workspace_root / UIX_MAP).read_text(encoding="utf-8")
        for pattern in (r"menu\.uix_callbackCount = 0\nfunction menu\.registerCallback\(.*?\nend\n",
                        r"menu\.uix_supportedCallbacks = \{.*?\n\}\n",
                        r"function menu\.uix_isCallbackSupported\(.*?\nend\n"):
            lua.execute(extract(uix, pattern))
        for name in unsupported:
            lua.execute(f'menu.uix_supportedCallbacks["{name}"] = nil')
        for name in supported:
            lua.execute(f'menu.uix_supportedCallbacks["{name}"] = true')
        for page_id, text in texts.items():
            lua.globals().texts[f"77000/{page_id}"] = text
        for name in ui_files(mod_root):
            lua.execute((mod_root / name).read_text(encoding="utf-8"))
        lua.globals().T = lambda i: texts[int(i)]
        return lua

    return build


# Released UIX 9.0.0.19 adds onUpdate_on_end; the local 9.0.0.17 copy does not have it.
@pytest.fixture(params=["local", "upstream"])
def ui(request, make_ui):
    return make_ui(supported=("onUpdate_on_end",) if request.param == "upstream" else ())


def run(lua, code):
    lua.execute(code)


def test_ui_xml_loads_fleet_modules_after_their_dependencies(mod_root):
    names = [n.split("/")[-1] for n in ui_files(mod_root)]
    assert names[:3] == ["gt_ui_library.lua", "gt_lua_player_bridge.lua", "gt_pilot_data_bridge.lua"]
    assert names[3:] == ["gt_fleet_data.lua", "gt_fleet_model.lua", "gt_fleet_actions.lua", "gt_fleet_bulk_edit.lua",
                         "gt_fleet_view.lua",
                         "gt_fleet_menu_adapter.lua", "gt_fleet_menu.lua"]
    loaded = [f.get("name") for f in ET.parse(mod_root / "ui.xml").getroot().iter("file")]
    assert "ui/gt_info_menu.lua" not in loaded and "ui/gt_pilot_control_bridge.lua" not in loaded


def test_sidebar_entry_and_callbacks_are_registered_once(ui):
    run(ui, '''
        for _ = 1, 3 do menu.createSideBar() end
        assert(sidebarModes() == "propertyowned,objectlist,-,info,-,gt_fleet,-,plots", sidebarModes())
        for cycle = 1, 5 do openFleet(); respond(mdShips(1)); tick(2); menu.buttonToggleObjectList("gt_fleet") end
        openFleet(); menu.cleanup(); menu.createSideBar()
        assert(sidebarModes() == "propertyowned,objectlist,-,info,-,gt_fleet,-,plots")
        for name, fns in pairs(menu.uix_callbacks) do
            local n = 0
            for id in pairs(fns) do assert(id:sub(1, 9) == "gt_fleet_", id); n = n + 1 end
            assert(n == 1, name .. " registered " .. n .. " times")
        end
        for _, hook in ipairs({"createSideBar_on_start", "createInfoFrame_on_menu_infoTableMode",
                "buttonToggleObjectList_on_start", "on_menu_cleanup", "ic_onRowChanged"}) do
            assert(menu.uix_callbacks[hook], hook)
        end''')


@pytest.mark.parametrize("hook", ["createSideBar_on_start", "createInfoFrame_on_menu_infoTableMode"])
def test_missing_required_hook_is_explained_and_adds_no_entry(make_ui, hook):
    lua = make_ui(unsupported=(hook,))
    run(lua, f'''
        menu.createSideBar()
        assert(sidebarModes() == "propertyowned,objectlist,-,info,-,plots")
        assert(next(menu.uix_callbacks) == nil, "nothing is registered without the required hooks")
        local found
        for _, e in ipairs(uiEvents) do
            if e.screen == "gt_fleet_ui" then assert(not found, "explained once"); found = e end
        end
        assert(found and found.control == "Unavailable" and tostring(found.value):find("{hook}", 1, true))''')


def test_missing_selection_hook_is_explained_in_the_view(make_ui):
    lua = make_ui(unsupported=("ic_onRowChanged",))
    run(lua, '''openFleet(); respond(mdShips(2)); tick(2)
        assert(#shipRows() == 2)
        assert(frameText():find(T(8611):gsub("%%1", "ic_onRowChanged"), 1, true), frameText())''')


def test_open_requests_once_and_shows_loading_without_polling(ui):
    run(ui, '''openFleet()
        assert(#requests == 1 and requests[1].session == 1)
        assert(frameText():find(T(8604), 1, true))
        assert(#shipRows() == 0)
        local builds = frameBuilds
        tick(200)
        assert(#requests == 1 and frameBuilds == builds, "no polling or rebuild while waiting")''')


@pytest.mark.parametrize("count", [0, 1, 50])
def test_snapshot_rows_are_listed(ui, count):
    run(ui, f'''openFleet(); respond(mdShips({count})); tick(2)
        local rows = shipRows()
        assert(#rows == {count}, #rows)
        local text = frameText()
        assert(not text:find(T(8604), 1, true), "loading state cleared")
        if {count} == 0 then
            assert(text:find(T(8605), 1, true), "empty fleet has its own state")
        else
            assert(not text:find(T(8605), 1, true))
            for i, row in ipairs(rows) do
                local name = string.format("Ship %03d", i)
                assert(row.cells[1]:find(name, 1, true) and row.cells[1]:find(string.format("GT-%03d", i), 1, true), row.cells[1])
                assert(row.cells[2] == "GalaxyTrader MK3 Trader", row.cells[2])
                assert(row.cells[3] == "Pilot " .. i, row.cells[3])
            end
        end''')


def test_any_name_characters_round_trip_unchanged(ui):
    run(ui, r'''openFleet()
        respond({ mdShip(1, { name = "A|B||C@@D;;E\\n", pilotName = "x||y|z CONFIG:1" }),
                  mdShip(2, { name = "Ünïcödé 船 %s %1", pilotName = "Zoë (T:3) ~$" }) })
        tick(2)
        local text = frameText()
        for _, s in ipairs({ "A|B||C@@D;;E\\n", "x||y|z CONFIG:1", "Ünïcödé 船 %s %1", "Zoë (T:3) ~$" }) do
            assert(text:find(s, 1, true), s)
        end''')


def test_64bit_ship_and_pilot_identities_are_preserved(ui):
    run(ui, '''openFleet()
        respond({ mdShip(1, { id = "18446744073709551557", pilotId = "18446744073709551556" }) })
        tick(2)
        assert(shipRows()[1].id == "18446744073709551557", shipRows()[1].id)
        local ship = GT_FleetData.view(1).snapshot.ships[1]
        assert(ship.id == "18446744073709551557" and ship.pilotId == "18446744073709551556")
        assert(not pcall(function() ship.name = "changed" end), "snapshot rows are read-only")''')


@pytest.mark.parametrize("case,expected", [
    ("board['$GT_FleetSnapshot'] = nil; raise('gt.fleetSnapshotReady', requests[1].request)", MALFORMED),
    ("respond(mdShips(2), { ShipCount = 3 })", MALFORMED),
    ("respond(mdShips(1), { Complete = false })", MALFORMED),
    ("local r = mdShips(1); r[1].Ship = nil; respond(r)", MALFORMED),
    ("respond({ mdShip(1), mdShip(1) })", MALFORMED),
    ("respond(mdShips(1), { Schema = 2 })", UNSUPPORTED),
])
def test_bad_snapshots_never_look_like_an_empty_fleet(ui, case, expected):
    run(ui, f'''openFleet()
        board['$GT_FleetSnapshotShips'] = {{}}
        {case}
        tick(2)
        local text = frameText()
        assert(text:find(T({expected}), 1, true), text)
        assert(not text:find(T(8605), 1, true) and not text:find(T(8604), 1, true))
        assert(#shipRows() == 0)''')


def test_stale_data_is_labelled_without_rebuilding(ui):
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        assert(not frameText():find(T(8608), 1, true))
        local builds = frameBuilds
        gameTime = gameTime + 61
        assert(frameText():find(T(8608), 1, true), "age is evaluated when the text is drawn")
        assert(frameBuilds == builds and #requests == 1)''')


def test_rejected_refresh_keeps_earlier_rows_labelled(ui):
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        clickButton(T(8200)); clickButton(T(8200))
        assert(#requests == 2, "one outstanding request per session")
        respond(mdShips(2), { Schema = 99 })
        tick(2)
        assert(#shipRows() == 2)
        assert(frameText():find(T(8609), 1, true), frameText())''')


def test_late_response_from_a_closed_session_is_ignored(ui):
    run(ui, '''openFleet()
        local old = requests[1]
        menu.buttonToggleObjectList("gt_fleet")
        openFleet()
        assert(#requests == 2 and requests[2].session == 2)
        local reads, builds, refreshes = blackboardReads, frameBuilds, refreshCalls
        respond(mdShips(3), nil, old)
        tick(5)
        assert(blackboardReads == reads and frameBuilds == builds and refreshCalls == refreshes)
        assert(frameText():find(T(8604), 1, true))
        respond(mdShips(1))
        tick(2)
        assert(#shipRows() == 1)''')


def test_response_during_a_build_rebuilds_once_at_the_safe_point(ui):
    run(ui, '''openFleet()
        menu.createInfoFrameRunning, holdView = true, true
        local refreshes, builds = refreshCalls, frameBuilds
        respond(mdShips(1))
        assert(refreshCalls == refreshes and frameBuilds == builds, "never rebuilds from the data event")
        holdView = false
        viewCreated()
        tick(1)
        assert(frameBuilds == builds + 1 and #shipRows() == 1, frameBuilds - builds)
        viewCreated()
        tick(50)
        assert(frameBuilds == builds + 1, "no further rebuilds without new data")''')


def test_update_hook_waits_for_a_long_build_without_losing_the_refresh(make_ui):
    lua = make_ui(supported=("onUpdate_on_end",))
    run(lua, '''openFleet()
        menu.createInfoFrameRunning, holdView = true, true
        local refreshes, builds = refreshCalls, frameBuilds
        respond(mdShips(2))
        tick(10)
        assert(refreshCalls == refreshes and frameBuilds == builds)
        holdView = false
        tick(10)
        assert(frameBuilds == builds + 1 and #shipRows() == 2)''')


def test_render_error_does_not_escape_into_the_native_frame(ui):
    run(ui, '''openFleet(); respond(mdShips(1))
        local real = GT_FleetView.render
        GT_FleetView.render = function() error("boom") end
        tick(2)
        GT_FleetView.render = real
        assert(errors[#errors]:find("boom", 1, true))''')


def test_nothing_runs_while_the_screen_is_closed(ui):
    run(ui, '''openFleet(); respond(mdShips(1)); tick(2)
        local session = requests[1]
        menu.cleanup()
        local reads, builds, refreshes, sent = blackboardReads, frameBuilds, refreshCalls, #requests
        respond(mdShips(4), nil, session)
        raise("gt.fleetSnapshotReady", 999)
        tick(100)
        assert(#requests == sent and blackboardReads == reads and frameBuilds == builds and refreshCalls == refreshes)
        assert(menu.refreshIF == nil)''')


def test_selection_follows_ship_identity_across_snapshots(ui):
    run(ui, '''openFleet()
        respond({ mdShip(1, { name = "Alpha" }), mdShip(2, { name = "Bravo", pilotName = "Brava Pilot", sector = "Hatikvah" }),
                  mdShip(3, { name = "Charlie" }) })
        tick(2)
        assert(frameText():find(T(8610), 1, true), "no selection yet")
        local bravo = shipRows()[2].id
        rowChanged({ "gt_fleet_ship", bravo }); tick(2)
        local text = frameText()
        assert(text:find("Hatikvah", 1, true) and text:find("Brava Pilot", 1, true) and not text:find(T(8610), 1, true))
        local builds = frameBuilds
        rowChanged({ "gt_fleet_ship", bravo }, "auto"); tick(5)
        assert(frameBuilds == builds, "reselecting the same ship does not rebuild")
        clickButton(T(8200))
        respond({ mdShip(2, { name = "Aardvark", sector = "Hatikvah" }), mdShip(1, { name = "Alpha" }) })
        tick(2)
        local rows = shipRows()
        assert(rows[1].id == bravo and rows[1].table.selectedRow == rows[1].index)
        assert(frameText():find("Aardvark", 1, true))
        clickButton(T(8200))
        respond({ mdShip(1, { name = "Alpha" }) }); tick(2)
        assert(frameText():find(T(8616), 1, true), "removed selection is reported")''')


def test_subordinates_and_explorer_ships_use_engine_order_names(ui):
    run(ui, '''openFleet()
        respond({ mdShip(1, { role = "GalaxyTraderMK4Supply", sub = true, commander = "77", commanderName = "Boss" }),
                  mdShip(2, { role = "GalaxyExplorer" }),
                  mdShip(3, { pilot = false, pilotName = false }),
                  mdShip(4, { known = false }) })
        tick(2)
        local rows = shipRows()
        assert(rows[1].cells[2] == T(8603):gsub("%%1", "GalaxyTrader MK4 Supply"), rows[1].cells[2])
        assert(rows[2].cells[2] == "Explorer survey (engine name)")
        rowChanged({ "gt_fleet_ship", rows[1].id }); tick(2)
        assert(frameText():find("Boss", 1, true))
        rowChanged({ "gt_fleet_ship", rows[4].id }); tick(2)
        assert(frameText():find(T(8614), 1, true))''')


def test_fleet_screen_performs_no_writes(ui):
    run(ui, '''openFleet(); respond(mdShips(5)); tick(2)
        rowChanged({ "gt_fleet_ship", shipRows()[3].id }); tick(2)
        clickButton(T(8200)); respond(mdShips(5)); tick(2)
        menu.cleanup()
        assert(blackboardWrites == 0 and signals == 0)''')


def test_legacy_pilot_data_bridge_keeps_working(ui):
    run(ui, '''openFleet(); respond(mdShips(1)); tick(2)
        raise("GT_PilotData.Update", "CONFIG:1|1|1|0||GT-001|Pilot A|Hull|[ACTIVE]|Rank|1|2|10|1000|5|6|Sector|7|0")
        local pilots = Mods.GalaxyTrader.PilotData.getPilots()
        assert(#pilots == 1 and pilots[1].pilotName == "Pilot A" and pilots[1].level == 2)
        assert(#shipRows() == 1)''')
