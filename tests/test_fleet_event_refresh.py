"""Event-driven refresh: a GT ship change asks the open fleet screen for a newer snapshot.

Spec: "Prefer event-driven updates and bounded refresh while the interface is open", story 38.
The real fleet modules run in the MapMenu double (test_fleet_ui.py); MD forwards existing GT
signals as 'gt.fleetShipsChanged'. The MD wiring is parsed from the sources; the live signals are an
in-game check.
"""
import re
import xml.etree.ElementTree as ET

from test_fleet_ui import make_ui, run, ui  # noqa: F401  (fixtures)


def test_ship_change_requests_one_newer_snapshot(ui):  # noqa: F811
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        local before = #requests
        raise("gt.fleetShipsChanged"); tick(2)
        assert(#requests == before + 1, "one request per change")
        respond(mdShips(3)); tick(2)
        assert(#shipRows() == 3, "the new snapshot is shown")
        tick(200)
        assert(#requests == before + 1, "no polling after the reply")''')


def test_changes_during_an_outstanding_request_coalesce_into_one_follow_up(ui):  # noqa: F811
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        local before = #requests
        raise("gt.fleetShipsChanged"); raise("gt.fleetShipsChanged"); raise("gt.fleetShipsChanged"); tick(5)
        assert(#requests == before + 1, "at most one outstanding request: " .. #requests - before)
        respond(mdShips(3)); tick(2)
        assert(#requests == before + 2, "one follow-up for the changes seen while waiting")
        respond(mdShips(4)); tick(50)
        assert(#requests == before + 2, "the follow-up does not chain: " .. #requests - before)''')


def test_change_without_an_open_screen_does_nothing(ui):  # noqa: F811
    run(ui, '''raise("gt.fleetShipsChanged"); tick(5)
        assert(#requests == 0 and blackboardReads == 0, "closed screen: no request, no read")
        openFleet(); respond(mdShips(1)); tick(2)
        menu.buttonToggleObjectList("gt_fleet")
        local before, reads = #requests, blackboardReads
        raise("gt.fleetShipsChanged"); tick(5)
        assert(#requests == before and blackboardReads == reads, "closed again: nothing runs")''')


def test_a_follow_up_is_dropped_with_its_session(ui):  # noqa: F811
    run(ui, '''openFleet(); respond(mdShips(2)); tick(2)
        raise("gt.fleetShipsChanged"); raise("gt.fleetShipsChanged"); tick(2)
        local pending = requests[#requests]
        menu.buttonToggleObjectList("gt_fleet")
        local before = #requests
        respond(mdShips(3), nil, pending); tick(5)
        assert(#requests == before, "a closed session asks for nothing")''')


# --- MD wiring: existing signals at the completion points reach the screen ------------------

FORWARDED = ("GT_Update_Ship", "GT_AI_Started", "GT_Ship_Order_Aborted")


def forwarder(mod_root):
    root = ET.parse(mod_root / "md" / "gt_fleet_data.xml").getroot()
    return next(c for c in root.iter("cue") if c.get("name") == "GT_Fleet_ShipsChanged")


def test_forwarder_listens_to_the_completion_signals_without_timers(mod_root):
    cue = forwarder(mod_root)
    signals = {e.get("param").strip("'") for e in cue.iter("event_object_signalled") if e.get("object") == "player.galaxy"}
    assert signals == set(FORWARDED)
    ui_events = {(e.get("screen"), e.get("control")) for e in cue.iter("event_ui_triggered")}
    assert ui_events == {("'GT_Promote'", "'Completed'")}
    assert not list(cue.iter("delay")) and not list(cue.iter("check_interval"))
    assert [e.get("name") for e in cue.iter("raise_lua_event")] == ["'gt.fleetShipsChanged'"]


def emitted(mod_root, signal, update_type=None):
    pattern = rf"param=\"'{signal}'\" param2=\"table\[[^\]]*" + (rf"\$updateType = '{update_type}'" if update_type else "")
    return [p.name for d in ("md", "aiscripts") for p in (mod_root / d).glob("*.xml")
            if re.search(pattern, p.read_text(encoding="utf-8"), re.S)]


def test_training_completion_and_pilot_exchange_raise_gt_update_ship(mod_root):
    assert "gt_xp_training.xml" in emitted(mod_root, "GT_Update_Ship", "training_completion")
    assert "gt_xp_training.xml" in emitted(mod_root, "GT_Update_Ship", "level_up")
    assert "gt_context_redistribute.xml" in emitted(mod_root, "GT_Update_Ship", "pilot_change")


def test_every_gt_order_signals_its_start(mod_root):
    starters = set(emitted(mod_root, "GT_AI_Started"))
    for order in ("order.trade.galaxytradermk1.xml", "order.trade.galaxytradermk2.xml", "order.trade.galaxytrader.xml",
                  "order.trade.galaxytradermk4.xml", "order.trade.galaxyminer.xml"):
        assert order in starters, order


def test_promote_completion_raises_the_event_once(mod_root):
    source = (mod_root / "ui" / "gt_context_promote.lua").read_text(encoding="utf-8")
    assert source.count('AddUITriggeredEvent("GT_Promote", "Completed")') == 1
    done = source.index("Promotion complete:")
    assert source.index('AddUITriggeredEvent("GT_Promote", "Completed")', done) < source.index("pendingPromotionReassign[key] = nil", done)
