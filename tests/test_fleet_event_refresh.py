"""Event-driven refresh: a GT ship change asks the open fleet screen for a newer snapshot.

Spec: "Prefer event-driven updates and bounded refresh while the interface is open", story 38.
The real fleet modules run in the MapMenu double (test_fleet_ui.py). Every GT order reruns its init
block after each trade and then signals GT_AI_Started and a GT_Update_Ship 'pilot_change' with a null
$oldPilot, so the MD cues filter GT_Update_Ship and the screen refreshes on order start/stop only for a
membership change. The real MD cue actions run in the repo's MD interpreter; the live signals are an
in-game check.
"""
import re

import pytest
from lxml import etree

from fixtures.faction_filter_md import Record, Runtime
from test_fleet_ui import make_ui, run, ui  # noqa: F401  (fixtures)

KNOWN, NEW = 'luaId("18446744073709550001")', 'luaId("18446744073709559999")'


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



# --- order start / stop: only a membership change refreshes ---------------------------------

def requests_after(lua, events):
    run(lua, f"""openFleet(); respond(mdShips(2)); tick(2)
        before = #requests
        {events}
        tick(5)
        added = #requests - before""")
    return lua.globals().added


def test_order_restart_of_a_listed_ship_requests_nothing(ui):  # noqa: F811
    loop = f'for _ = 1, 20 do raise("gt.fleetShipStarted", {KNOWN}); tick(1) end'
    assert requests_after(ui, loop) == 0


def test_unlisted_ship_starting_a_gt_order_joins(ui):  # noqa: F811
    assert requests_after(ui, f'raise("gt.fleetShipStarted", {NEW})') == 1


def test_listed_ship_stopping_its_gt_order_leaves(ui):  # noqa: F811
    assert requests_after(ui, f'raise("gt.fleetShipStopped", {KNOWN})') == 1


def test_unlisted_ship_stopping_requests_nothing(ui):  # noqa: F811
    assert requests_after(ui, f'raise("gt.fleetShipStopped", {NEW})') == 0


def test_membership_events_without_an_open_screen_do_nothing(ui):  # noqa: F811
    run(ui, f"""raise("gt.fleetShipStarted", {NEW}); raise("gt.fleetShipStopped", {KNOWN}); tick(5)
        assert(#requests == 0 and blackboardReads == 0)""")


# --- MD: the real cue actions decide what is forwarded ---------------------------------------

class CueRuntime(Runtime):
    def __init__(self, event):
        super().__init__(None)
        self.env["event"] = event
        self.raised = []

    def external_action(self, node):
        assert node.tag == "raise_lua_event", node.tag
        param = node.get("param")
        self.raised.append((node.get("name").strip("'"), self.eval(param) if param else None))


def cue(mod_root, name):
    return etree.parse(str(mod_root / "md" / "gt_fleet_data.xml")).xpath(f'//cue[@name="{name}"]')[0]


def run_cue(mod_root, name, param2):
    vm = CueRuntime({"param2": param2})
    vm.run(cue(mod_root, name).find("actions"))
    return vm.raised


# Distinct fields: Record compares == by identity but inherits dict's != (by content).
PILOT, OTHER, SHIP = Record(exists=True, name="A"), Record(exists=True, name="B"), Record(exists=True, name="S")


@pytest.mark.parametrize("update, forwarded", [
    ({"updateType": "pilot_change", "Ship": SHIP, "pilot": PILOT, "oldPilot": None}, False),
    ({"updateType": "pilot_change", "Ship": SHIP, "pilot": PILOT, "oldPilot": PILOT}, False),
    ({"updateType": "pilot_change", "Ship": SHIP, "pilot": PILOT, "oldPilot": OTHER}, True),
    ({"updateType": "level_up", "Ship": SHIP, "pilot": PILOT}, True),
    ({"updateType": "training_completion", "Ship": SHIP, "pilot": PILOT}, True),
    ({"updateType": "something_else", "Ship": SHIP}, False),
])
def test_ship_update_is_forwarded_only_for_real_changes(mod_root, update, forwarded):
    raised = run_cue(mod_root, "GT_Fleet_ShipUpdated", update)
    assert raised == ([("gt.fleetShipsChanged", None)] if forwarded else [])


def test_repeated_init_registration_forwards_nothing(mod_root):
    init = {"updateType": "pilot_change", "Ship": SHIP, "pilot": PILOT, "oldPilot": None}
    assert sum(len(run_cue(mod_root, "GT_Fleet_ShipUpdated", init)) for _ in range(50)) == 0


@pytest.mark.parametrize("name, event", [("GT_Fleet_ShipOrderStarted", "gt.fleetShipStarted"),
                                         ("GT_Fleet_ShipOrderStopped", "gt.fleetShipStopped")])
def test_order_start_and_stop_pass_the_ship(mod_root, name, event):
    assert run_cue(mod_root, name, {"Ship": SHIP}) == [(event, SHIP)]
    assert run_cue(mod_root, name, {}) == []


SIGNALS = {"GT_Fleet_ShipUpdated": ("signal", "'GT_Update_Ship'"),
           "GT_Fleet_ShipOrderStarted": ("signal", "'GT_AI_Started'"),
           "GT_Fleet_ShipOrderStopped": ("signal", "'GT_Ship_Order_Aborted'"),
           "GT_Fleet_PromoteCompleted": ("ui", ("'GT_Promote'", "'Completed'")),
           "GT_Fleet_PilotExchangeFinished": ("ui", ("'GT_Redistribute'", "'PilotExchangeQueueFinished'"))}


@pytest.mark.parametrize("name", sorted(SIGNALS))
def test_trigger_cues_listen_once_without_timers(mod_root, name):
    c = cue(mod_root, name)
    kind, expected = SIGNALS[name]
    if kind == "signal":
        events = [(e.get("object"), e.get("param")) for e in c.iter("event_object_signalled")]
        assert events == [("player.galaxy", expected)]
    else:
        assert [(e.get("screen"), e.get("control")) for e in c.iter("event_ui_triggered")] == [expected]
    assert not c.xpath(".//delay|.//check_interval|.//*[@timeout]")
    if kind == "ui":
        assert [e.get("name") for e in c.iter("raise_lua_event")] == ["'gt.fleetShipsChanged'"]


def test_no_unfiltered_forwarder_is_left(mod_root):
    assert not etree.parse(str(mod_root / "md" / "gt_fleet_data.xml")).xpath('//cue[@name="GT_Fleet_ShipsChanged"]')


# --- the signals these cues rely on --------------------------------------------------------

ORDERS = ("order.trade.galaxytradermk1.xml", "order.trade.galaxytradermk2.xml", "order.trade.galaxytrader.xml",
          "order.trade.galaxytradermk4.xml", "order.trade.galaxyminer.xml")


def emitted(mod_root, signal, body=""):
    pattern = rf"param=\"'{signal}'\" param2=\"table\[[^\]]*{body}"
    return {p.name for d in ("md", "aiscripts") for p in (mod_root / d).glob("*.xml")
            if re.search(pattern, p.read_text(encoding="utf-8"), re.S)}


def test_every_gt_order_sends_the_init_signals_the_filter_ignores(mod_root):
    starters = emitted(mod_root, "GT_AI_Started")
    init = emitted(mod_root, "GT_Update_Ship", r"\$updateType = 'pilot_change'[^\]]*\$oldPilot = null")
    for order in ORDERS:
        assert order in starters and order in init, order


def test_forwarded_update_types_are_emitted(mod_root):
    assert "gt_xp_training.xml" in emitted(mod_root, "GT_Update_Ship", r"\$updateType = 'training_completion'")
    assert "gt_xp_training.xml" in emitted(mod_root, "GT_Update_Ship", r"\$updateType = 'level_up'")
    real = emitted(mod_root, "GT_Update_Ship", r"\$oldPilot = this\.\$trackedPilot")
    assert {"order.trade.galaxytrader.xml", "order.trade.galaxytradermk4.xml"} <= real


def test_both_pilot_exchange_queue_paths_report_finished(mod_root):
    source = (mod_root / "ui" / "gt_context_redistribute.lua").read_text(encoding="utf-8")
    assert source.count('AddUITriggeredEvent("GT_Redistribute", "PilotExchangeQueueFinished", {})') == 2


def test_promote_completion_raises_the_event_once(mod_root):
    source = (mod_root / "ui" / "gt_context_promote.lua").read_text(encoding="utf-8")
    assert source.count('AddUITriggeredEvent("GT_Promote", "Completed")') == 1
    done = source.index("Promotion complete:")
    assert source.index('AddUITriggeredEvent("GT_Promote", "Completed")', done) < source.index("pendingPromotionReassign[key] = nil", done)
