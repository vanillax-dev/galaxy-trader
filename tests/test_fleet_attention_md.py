"""Fleet attention facts, MD side: GT_Fleet_ReadReasons in md/gt_fleet_data.xml and its wiring.

The real library XML runs in the repo's small MD interpreter (scripts/fixtures/faction_filter_md.py).
The interpreter raises on any action it does not know and the tests compare the whole `global` table
before and after, so a library that wrote a registry fails here. The registries are plain records in
the shape their owners write them: $GT_NoTradeHistory by the MK3/MK4 no_trade_retry blocks (bounded to
the last 12 entries, cleared when a trade is found), the op-state flags by GT_ShipOpState and the
pilot training state by gt_xp_training.xml. Which reasons are actionable is decided by the fleet
model in Lua (tests/test_fleet_attention.py); this library only reports what was recorded.
"""
import pytest
from lxml import etree

from fixtures.faction_filter_md import Record, Runtime


class Obj(Record):
    """A component or entity: truthy, hashable, compared by identity."""


class ReasonsRuntime(Runtime):
    def __init__(self, libraries):
        super().__init__(None)
        self.libraries = libraries

    def external_action(self, node):
        raise AssertionError("Unexpected side-effecting action in a read-only library: " + node.tag)


@pytest.fixture
def libraries(mod_root):
    tree = etree.parse(str(mod_root / "md" / "gt_fleet_data.xml"))
    return {lib.get("name"): lib for lib in tree.xpath("//library")}


def freeze(value):
    if isinstance(value, Obj):
        return ("component", id(value))
    if isinstance(value, dict):
        return {(id(k) if isinstance(k, Obj) else k): freeze(v) for k, v in value.items()}
    if isinstance(value, list):
        return [freeze(v) for v in value]
    return value


def entry(time, reason):
    """One $GT_NoTradeHistory entry as no_trade_retry appends it (other keys omitted)."""
    return {"Time": time, "Reason": reason, "Wait": 10, "Sector": "Argon Prime"}


def read(libraries, history=None, ship_row=None, training_state=None, pilot=True):
    ship = Obj(exists=True, idcode="GT-001")
    pilot_obj = Obj(exists=True) if pilot else None
    vm = ReasonsRuntime(libraries)
    vm.env["global"] = {
        "GT_Ships": {ship: ship_row} if ship_row is not None else {},
        "GT_Pilots": {pilot_obj: {"TrainingState": training_state}} if pilot and training_state else {},
        "GT_NoTradeHistory": {ship: history} if history is not None else {},
    }
    before = freeze(vm.env["global"])
    vm.env["p_ship"], vm.env["p_pilot"] = ship, pilot_obj
    node = etree.fromstring('<actions><run_actions ref="GT_Fleet_ReadReasons" result="$out">'
                            '<param name="ship" value="$p_ship"/><param name="pilot" value="$p_pilot"/>'
                            '</run_actions></actions>')
    vm.run(node)
    assert freeze(vm.env["global"]) == before, "the library wrote to a global registry"
    return vm.env["out"]


def no_trade(result):
    return result["NoTradeReason"], result["NoTradeSince"], result["NoTradeSinceExact"]


def test_nothing_recorded_reports_nothing(libraries):
    result = read(libraries)
    assert no_trade(result) == (None, None, None)
    assert result["OpUnreachable"] is False and result["OpCargoDisposal"] is False
    assert result["TrainingState"] is None


def test_the_latest_no_trade_entry_is_the_reason_and_its_time_the_start(libraries):
    assert no_trade(read(libraries, history=[entry(500, "no_trade")])) == ("no_trade", 500, True)


def test_a_run_of_the_same_reason_starts_at_its_first_entry(libraries):
    history = [entry(100, "busy"), entry(200, "no_trade"), entry(260, "no_trade"), entry(330, "no_trade")]
    assert no_trade(read(libraries, history=history)) == ("no_trade", 200, True)


def test_a_new_reason_starts_its_own_duration(libraries):
    history = [entry(100, "no_trade"), entry(200, "no_trade"), entry(300, "insufficient_funds")]
    assert no_trade(read(libraries, history=history)) == ("insufficient_funds", 300, True)


def test_an_empty_reason_is_reported_as_recorded(libraries):
    assert no_trade(read(libraries, history=[entry(42, "")])) == ("", 42, True)


def test_a_history_that_may_have_been_trimmed_gives_only_a_lower_bound(libraries):
    full = [entry(100 + 60 * i, "no_trade") for i in range(12)]
    assert no_trade(read(libraries, history=full)) == ("no_trade", 100, False)
    eleven = full[1:]
    assert no_trade(read(libraries, history=eleven)) == ("no_trade", 160, True)


def test_a_reason_change_inside_a_full_history_is_an_exact_start(libraries):
    history = [entry(100 + 60 * i, "busy") for i in range(9)] + [entry(700, "no_trade"), entry(760, "no_trade"),
                                                                   entry(820, "no_trade")]
    assert no_trade(read(libraries, history=history)) == ("no_trade", 700, True)


def test_an_empty_history_list_reports_nothing(libraries):
    assert no_trade(read(libraries, history=[])) == (None, None, None)


@pytest.mark.parametrize("row, unreachable, disposal", [
    ({"Unreachable": True}, True, False),
    ({"CargoDisposal": True}, False, True),
    ({"Unreachable": True, "CargoDisposal": True, "Escaping": True}, True, True),
    ({"Escaping": True, "NeedsRepair": True, "PilotExchange": True}, False, False),
])
def test_op_state_flags(libraries, row, unreachable, disposal):
    result = read(libraries, ship_row=row)
    assert (result["OpUnreachable"], result["OpCargoDisposal"]) == (unreachable, disposal)


def test_the_pilot_training_state_is_passed_through(libraries):
    assert read(libraries, training_state="training_unavailable_funds")["TrainingState"] == "training_unavailable_funds"
    assert read(libraries, training_state="active")["TrainingState"] == "active"


def test_a_ship_without_a_pilot_has_no_training_state(libraries):
    assert read(libraries, pilot=False)["TrainingState"] is None


# --- wiring (parsed from the MD sources) ------------------------------------------------------

def test_the_snapshot_rows_carry_the_reason_facts(mod_root):
    tree = etree.parse(str(mod_root / "md" / "gt_fleet_data.xml"))
    collect = tree.xpath('//library[@name="GT_Fleet_CollectSnapshot"]')[0]
    assert collect.xpath('.//run_actions[@ref="GT_Fleet_ReadReasons"]')
    names = {node.get("name") for node in collect.xpath(".//set_value")}
    for key in ("NoTradeReason", "NoTradeSince", "NoTradeSinceExact", "OpUnreachable", "OpCargoDisposal",
                "TrainingState"):
        assert "$row.$" + key in names, key


def test_the_history_cap_the_library_relies_on_is_the_one_the_order_scripts_apply(mod_root):
    for script in ("order.trade.galaxytrader.xml", "order.trade.galaxytradermk4.xml"):
        source = (mod_root / "aiscripts" / script).read_text(encoding="utf-8")
        assert "global.$GT_NoTradeHistory.{this.ship}.count gt 12" in source, script
