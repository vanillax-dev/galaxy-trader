"""Fleet screen action entry points: the five existing GT ship actions launched from the detail pane.

The real fleet Lua modules run inside the MapMenu double of test_fleet_ui.py. MD (availability,
launcher, the workflows themselves) is a double: what is asserted is what the player sees and the
request that leaves the screen. The MD wiring tests parse the MD sources to prove that each action
reaches the same callback cue the ship context menu registers and that every result channel has a
receiver. Running the MD and the workflows is an in-game check.
"""
import re
import xml.etree.ElementTree as ET

import pytest

from test_fleet_ui import make_ui, run  # noqa: F401  (make_ui is the shared fixture)

# English labels of the actions as the player sees them.
DIAGNOSE, ACADEMY, RENAME, PROMOTE, EXCHANGE = ("Run diagnosis", "Trading Academy", "GT Rename",
                                                 "Promote", "Exchange Pilots in fleet")
ACTION_IDS = {DIAGNOSE: "diagnose", ACADEMY: "academy", RENAME: "rename", PROMOTE: "promote", EXCHANGE: "exchange"}
ACTION_KEYS = {"diagnose": "Diagnose", "academy": "Academy", "rename": "Rename", "promote": "Promote", "exchange": "Exchange"}

NOT_GT = "This ship is not under GalaxyTrader control."
REASONS = {
    ("Diagnose", "noGTOrder"): NOT_GT,
    ("Academy", "vanillaXp"): "Not available while vanilla XP only mode is on.",
    ("Academy", "academyOff"): "The Trading Academy is switched off in the GalaxyTrader settings.",
    ("Academy", "noCourses"): "No Trading Academy courses are set up.",
    ("Academy", "noPilot"): "This ship has no pilot.",
    ("Academy", "pilotMaxLevel"): "The pilot is already at the highest course level.",
    ("Rename", "notGT"): NOT_GT,
    ("Rename", "vanillaXp"): "Not available while vanilla XP only mode is on.",
    ("Promote", "noGTOrder"): NOT_GT,
    ("Promote", "vanillaXp"): "Not available while vanilla XP only mode is on.",
    ("Promote", "notSubordinate"): "This ship has no commander.",
    ("Promote", "notGTSubordinate"): "The commander of this ship is not a GalaxyTrader commander.",
    ("Exchange", "noGTOrder"): NOT_GT,
    ("Exchange", "notFleetCommander"): "This ship has no subordinates. To exchange two ships, select both on the map and use the ship menu.",
}
LABEL_OF = {v: k for k, v in ACTION_IDS.items()}


@pytest.fixture(params=["local", "upstream"])
def ui(request, make_ui, mod_root):  # noqa: F811
    lua = make_ui(supported=("onUpdate_on_end",) if request.param == "upstream" else ())
    lua.execute((mod_root / "tests/fixtures/fleet_actions.lua").read_text(encoding="utf-8"))
    return lua


def open_fleet_with(lua, rows_lua="{ actShip(1) }", select=1):
    run(lua, f"openFleet(); respond({rows_lua}); tick(2); selectShip({select})")


def test_actions_are_their_own_section_below_the_ship_details(ui):
    open_fleet_with(ui)
    run(ui, f'''
        local text = frameText()
        local info = text:find(T(8108), 1, true)   -- last information row (Location)
        local section = text:find("Ship actions", 1, true)
        assert(info and section and info < section, text)
        local last = section
        for _, label in ipairs({{"{DIAGNOSE}", "{ACADEMY}", "{RENAME}", "{PROMOTE}", "{EXCHANGE}"}}) do
            local at = text:find(label, section, true)
            assert(at and at >= last, label .. " after the section header")
            last = at
        end''')


def test_no_actions_are_shown_without_a_selected_ship(ui):
    run(ui, "openFleet(); respond({ actShip(1) }); tick(2)")
    run(ui, f'''assert(actionRow("{DIAGNOSE}") == nil and not frameText():find("Ship actions", 1, true))''')


def test_available_actions_are_enabled(ui):
    open_fleet_with(ui)
    for label in ACTION_IDS:
        run(ui, f'''local r = actionRow("{label}")
            assert(r and r.active and r.note == "", "{label}")''')


@pytest.mark.parametrize("key,code", sorted(REASONS))
def test_unavailable_action_is_disabled_with_its_reason(ui, key, code):
    open_fleet_with(ui, f'{{ actShip(1, setmetatable({{ {key} = "{code}" }}, {{ __index = ALL_OK }})) }}')
    label = next(l for l, i in ACTION_IDS.items() if ACTION_KEYS[i] == key)
    others = [l for l in ACTION_IDS if l != label]
    run(ui, f'''local r = actionRow("{label}")
        assert(r and not r.active and r.note == [[{REASONS[(key, code)]}]], r and r.note)
        assert(r.click == nil, "a disabled button has no handler")
        for _, other in ipairs({{ {", ".join(f'"{o}"' for o in others)} }}) do
            assert(actionRow(other).active, other)
        end''')


@pytest.mark.parametrize("codes", ["nil", '{ Diagnose = "mystery" }'])
def test_unknown_availability_is_disabled_never_enabled(ui, codes):
    rows = f'{{ mdShip(1, {{}}) }}' if codes == "nil" else f'{{ actShip(1, {codes}) }}'
    open_fleet_with(ui, rows)
    for label in ACTION_IDS:
        run(ui, f'''local r = actionRow("{label}")
            assert(r and not r.active and r.note == "Availability is not known. Press Refresh.", r and r.note)''')


@pytest.mark.parametrize("label", list(ACTION_IDS))
def test_click_sends_one_request_for_that_action_and_ship(ui, label):
    open_fleet_with(ui, "{ actShip(1), actShip(2) }", select=2)
    run(ui, f'''
        local ship = shipRows()[2].id
        clickButton("{label}")
        local sent = launches()
        assert(#sent == 1, #sent)
        assert(sent[1].screen == "gt_fleet_action" and sent[1].control == "Launch")
        assert(sent[1].value.action == "{ACTION_IDS[label]}")
        assert(tostring(sent[1].value.ship) == "ID: " .. ship, tostring(sent[1].value.ship))
        assert(type(sent[1].value.request) == "number")
        assert(blackboardWrites == 0 and signals == 0, "the screen writes no gameplay state itself")''')


def test_repeated_clicks_submit_once(ui):
    open_fleet_with(ui)
    run(ui, f'''
        local handler = actionRow("{PROMOTE}").click
        handler(); handler()
        clickButton("{DIAGNOSE}")
        assert(#launches() == 2, "one per action, not per click: " .. #launches())
        tick(2)
        local r = actionRow("{PROMOTE}")
        assert(not r.active and r.note == "Request sent.", r.note)
        assert(#launches() == 2)
        tick(200)
        assert(#launches() == 2, "a lost reply is not retried")''')


def test_opening_actions_open_again_after_the_game_answered(ui):
    open_fleet_with(ui)
    run(ui, f'''
        clickButton("{DIAGNOSE}")
        respondAction(launches()[1].value.request, "launched", "ok")
        tick(2)
        assert(actionRow("{DIAGNOSE}").active, "the report can be opened again")
        clickButton("{DIAGNOSE}")
        assert(#launches() == 2 and launches()[2].value.request ~= launches()[1].value.request)''')


def test_promote_is_held_until_a_newer_snapshot_shows_the_result(ui):
    open_fleet_with(ui)
    run(ui, f'''
        clickButton("{PROMOTE}")
        local request = launches()[1].value.request
        respondAction(request, "launched", "ok")
        tick(2)
        local r = actionRow("{PROMOTE}")
        assert(not r.active and r.note == "Requested. Press Refresh to see the result.", r.note)
        clickButton("{DIAGNOSE}")
        assert(#launches() == 2, "other actions stay usable")
        -- data collected before the launch must not release the hold
        clickButton(T(8200))
        respond({{ actShip(1) }}, {{ ObservedAt = gameTime - 5 }}); tick(2)
        assert(not actionRow("{PROMOTE}").active)
        clickButton(T(8200))
        gameTime = gameTime + 5
        respond({{ actShip(1, setmetatable({{ Promote = "notSubordinate" }}, {{ __index = ALL_OK }})) }}); tick(2)
        r = actionRow("{PROMOTE}")
        assert(not r.active and r.note == "This ship has no commander.", r.note)
        assert(#launches() == 2)''')


def test_refused_launch_is_explained_and_not_retried(ui):
    open_fleet_with(ui)
    run(ui, f'''
        clickButton("{PROMOTE}")
        respondAction(launches()[1].value.request, "refused", "notGTSubordinate")
        tick(2)
        local r = actionRow("{PROMOTE}")
        assert(not r.active, "refused stays disabled until the data is newer")
        assert(r.note == "The game refused this action: The commander of this ship is not a GalaxyTrader commander.", r.note)
        tick(200)
        assert(#launches() == 1)
        clickButton(T(8200))
        gameTime = gameTime + 5
        respond({{ actShip(1) }}); tick(2)
        assert(actionRow("{PROMOTE}").active and #launches() == 1)''')


def test_viewing_ships_never_launches_or_writes(ui):
    open_fleet_with(ui, "{ actShip(1), actShip(2), actShip(3) }")
    run(ui, '''
        for i = 1, 3 do selectShip(i) end
        clickButton(T(8200)); respond({ actShip(1), actShip(2), actShip(3) }); tick(5)
        menu.cleanup()
        assert(#launches() == 0 and blackboardWrites == 0 and signals == 0)''')


def test_reply_for_a_closed_session_or_unknown_request_is_ignored(ui):
    open_fleet_with(ui)
    run(ui, f'''
        clickButton("{PROMOTE}")
        local old = launches()[1].value.request
        menu.buttonToggleObjectList("gt_fleet")
        openFleet(); respond({{ actShip(1) }}); tick(2); selectShip(1)
        local builds, refreshes = frameBuilds, refreshCalls
        respondAction(old, "launched", "ok")
        respondAction(old + 100, "launched", "ok")
        tick(5)
        assert(frameBuilds == builds and refreshCalls == refreshes, "no frame work for a stale reply")
        local r = actionRow("{PROMOTE}")
        assert(r.active and r.note == "", "the new session starts without a pending request")''')


def test_a_reply_that_does_not_match_its_request_is_rejected(ui):
    open_fleet_with(ui)
    run(ui, f'''
        clickButton("{DIAGNOSE}")
        local request = launches()[1].value.request
        board["$GT_FleetActionResult"] = {{ Request = request + 1, Outcome = "launched", Reason = "ok" }}
        raise("gt.fleetActionResult", request)
        tick(2)
        assert(errors[#errors]:find("action", 1, true), errors[#errors])
        local r = actionRow("{DIAGNOSE}")
        assert(not r.active and r.note == "Request sent.", "still waiting for its own answer")
        board["$GT_FleetActionResult"] = {{ Request = request, Outcome = "maybe", Reason = "ok" }}
        raise("gt.fleetActionResult", request)
        tick(2)
        assert(not actionRow("{DIAGNOSE}").active and #launches() == 1)''')


def test_row_snapshot_carries_action_codes_read_only(ui):
    open_fleet_with(ui)
    run(ui, '''
        local ship = GT_FleetData.view(1).snapshot.ships[1]
        assert(ship.actions.diagnose == "ok" and ship.actions.exchange == "ok")
        assert(not pcall(function() ship.actions.diagnose = "no" end), "rows stay read-only")''')


# --- MD wiring: traced path from the launcher to the context-menu callbacks and result channels -----

CONTEXT_REGISTRATION = {  # action -> (menu action id, script with the callback cue's Add_Action)
    "diagnose": ("gt_mk3_diagnose", "gt_context_diagnose.xml"),
    "academy": ("gt_mk3_academy", "gt_context_academy.xml"),
    "rename": ("gt_mk3_rename", "gt_context_rename.xml"),
    "promote": ("gt_mk3_promote_subordinate", "gt_context_diagnose.xml"),
    "exchange": ("gt_mk3_exchange_pilots_fleet", "gt_context_diagnose.xml"),
}


def md_root(mod_root, name):
    return ET.parse(mod_root / "md" / name).getroot()


def qualified(callback, script_name):
    return callback if "." in callback else f"md.{script_name}.{callback}"


def registered_callback(mod_root, action):
    """Callback cue the ship context menu registers with Add_Action for this action id."""
    menu_id, file = CONTEXT_REGISTRATION[action]
    root = md_root(mod_root, file)
    for call in root.iter("signal_cue_instantly"):
        param = re.sub(r"\s+", " ", call.get("param", ""))
        if call.get("cue") == "md.Interact_Menu_API.Add_Action" and f"$id = '{menu_id}'" in param:
            return qualified(re.search(r"\$callback\s*=\s*([\w.]+)", param)[1], root.get("name"))
    raise AssertionError(f"{menu_id} is not registered in {file}")


def launcher_callbacks(mod_root):
    """action -> callback cue the fleet launcher signals."""
    found = {}
    cue = next(c for c in md_root(mod_root, "gt_fleet_actions.xml").iter("cue") if c.get("name") == "GT_Fleet_ActionRequest")
    for branch in cue.iter():
        if branch.tag in ("do_if", "do_elseif"):
            match = re.fullmatch(r"\$action == '(\w+)'", branch.get("value", ""))
            if match:
                for call in branch.findall("signal_cue_instantly"):
                    found[match[1]] = call.get("cue")
    return found


def test_every_action_launches_the_callback_the_context_menu_registers(mod_root):
    launched = launcher_callbacks(mod_root)
    assert set(launched) == set(CONTEXT_REGISTRATION)
    for action in CONTEXT_REGISTRATION:
        assert launched[action] == registered_callback(mod_root, action), action


def test_every_callback_cue_exists_and_is_signal_driven(mod_root):
    for action, qualified_cue in launcher_callbacks(mod_root).items():
        _, script, name = qualified_cue.split(".")
        file = {"GT_Context_Diagnose": "gt_context_diagnose.xml", "GT_Context_Academy": "gt_context_academy.xml",
                "GT_Context_Rename": "gt_context_rename.xml", "GT_Context_Promote": "gt_context_promote.xml"}[script]
        cue = next((c for c in md_root(mod_root, file).iter("cue") if c.get("name") == name), None)
        assert cue is not None and cue.find("conditions/event_cue_signalled") is not None, action


def test_every_workflow_result_channel_has_a_receiver(mod_root):
    loaded = [f.get("name") for f in ET.parse(mod_root / "ui.xml").getroot().iter("file")]
    lua = "\n".join((mod_root / name).read_text(encoding="utf-8") for name in loaded
                    if (mod_root / name).exists() and "gt_info_menu" not in name)
    for action, qualified_cue in launcher_callbacks(mod_root).items():
        _, script, name = qualified_cue.split(".")
        file = f"gt_context_{script.split('_')[-1].lower()}.xml"
        cue = next(c for c in md_root(mod_root, file).iter("cue") if c.get("name") == name)
        channels = [e.get("name").strip("'") for e in cue.iter("raise_lua_event")]
        assert channels, f"{action}: the callback must hand over to Lua"
        for channel in channels:
            assert f'RegisterEvent("{channel}"' in lua, f"{action}: no Lua receiver for {channel}"


def test_screen_and_launcher_agree_on_the_wire_names(ui, mod_root):
    launcher = (mod_root / "md/gt_fleet_actions.xml").read_text(encoding="utf-8")
    assert "event_ui_triggered screen=\"'gt_fleet_action'\" control=\"'Launch'\"" in launcher
    assert "player.entity.$GT_FleetActionResult" in launcher and "'gt.fleetActionResult'" in launcher
    assert all(f"$Request" in launcher and f"${k}" in launcher for k in ("Outcome", "Reason"))
    run(ui, 'assert(events["gt.fleetActionResult"] and #events["gt.fleetActionResult"] == 1)')


def test_context_menu_and_fleet_snapshot_share_the_availability_libraries(mod_root):
    libraries = {"diagnose": "GT_Avail_Diagnose", "academy": "GT_Avail_Academy", "rename": "GT_Avail_Rename",
                 "promote": "GT_Avail_Promote", "exchange": "GT_Avail_ExchangeFleet"}
    snapshot = (mod_root / "md/gt_fleet_data.xml").read_text(encoding="utf-8")
    launcher_lib = md_root(mod_root, "gt_action_availability.xml")
    for_action = next(l for l in launcher_lib.iter("library") if l.get("name") == "GT_Avail_ForAction")
    for action, library in libraries.items():
        ref = f"md.GT_Action_Availability.{library}"
        menu_file = CONTEXT_REGISTRATION[action][1]
        assert ref in (mod_root / "md" / menu_file).read_text(encoding="utf-8"), f"{action}: context menu"
        assert ref in snapshot, f"{action}: snapshot"
        assert any(r.get("ref") == library for r in for_action.iter("run_actions")), f"{action}: launcher check"


# --- Rename keeps its multi-rename for the context menu but never reaches the map selection from here ---

def load_rename(lua, mod_root):
    lua.execute('''
        local C = require("ffi").C
        C.GetComponentName = function() return "Old name" end
        C.IsComponentClass = function() return true end
        C.GetCenteredMousePos = function() return { x = 0, y = 0 } end
        Helper.viewWidth, Helper.frameBorder, Helper.scaleX = 1920, 5, function(v) return v end
        menu.createContextFrame = function() end
        menu.refreshContextFrame = function() end
        menu.closeContextMenu = function() end
        renamed = {}
        SignalObject = function(_, name, target)
            if name == "gt_context_rename_confirmed" then renamed[#renamed + 1] = tostring(target) end
        end
        function confirmRename(singleTarget)
            board["$GT_ContextRename_OriginalName"] = "Old name"
            board["$GT_ContextRename_SingleTarget"] = singleTarget
            menu.selectedcomponents = { ["201"] = true, ["202"] = true, ["203"] = true }
            raise("gt.openRenameContext", luaId("202"))
            menu.contextMenuData.newtext = "New name"
            menu.buttonGTRenameConfirm(true)
        end
    ''')
    lua.execute((mod_root / "ui/gt_context_rename.lua").read_text(encoding="utf-8"))


def test_context_menu_rename_still_renames_the_whole_map_selection(make_ui, mod_root):
    lua = make_ui()
    load_rename(lua, mod_root)
    run(lua, '''confirmRename(0)
        table.sort(renamed)
        assert(#renamed == 3 and renamed[1] == "ID: 201" and renamed[3] == "ID: 203", table.concat(renamed, ","))''')


def test_rename_launched_for_one_ship_renames_only_that_ship(make_ui, mod_root):
    lua = make_ui()
    load_rename(lua, mod_root)
    run(lua, '''confirmRename(1)
        assert(#renamed == 1 and renamed[1] == "ID: 202", table.concat(renamed, ","))''')
