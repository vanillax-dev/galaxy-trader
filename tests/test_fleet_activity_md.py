"""Fleet snapshot ship detail in md/gt_fleet_data.xml (GT_Fleet_ReadShipDetail).

The real library XML runs in the repo's small MD interpreter (scripts/fixtures/faction_filter_md.py),
the technique test_shared_qualification_read.py uses. The interpreter raises on any action it does
not know, and these tests compare the whole `global` table before and after, so a library that wrote
a registry, signalled or edited an order fails here. Ships, pilots and registries are plain records
standing in for the engine; the rules under test are the activity inventory in ticket-05-notes.md:
evidence per role, precedence, and "no evidence means unknown".
"""
import re

import pytest
from lxml import etree

from fixtures import faction_filter_md as fm
from fixtures.faction_filter_md import Record, Runtime

COMMANDS = ("wait", "searchtrades", "trade", "freetrade", "freemining", "mining", "withdrawbattle", "dockat", "move")


class Obj(Record):
    """A component or entity: truthy, hashable, compared by identity."""


class FleetRuntime(Runtime):
    def __init__(self, libraries):
        super().__init__(None)
        self.libraries = libraries
        self.env["command"] = {name: "command." + name for name in COMMANDS}
        self.cargo_amounts = {}

    def get(self, path):
        # Enumeration keywords (command.wait) are not carried into libraries by run_actions.
        if path.startswith("command."):
            return path
        # `$ship.cargo.{$ware}.count` is an amount; the interpreter's generic `.count` means list length.
        match = re.fullmatch(r"@?\$(\w+)\.cargo\.\{\$(\w+)\}\.count", path)
        if match:
            return self.cargo_amounts[self.env[match[2]]]
        return super().get(path)

    def eval(self, expression):
        expr = expression.strip()
        if expr.startswith("table["):
            expr = re.sub(r",\s*\n\s*", ", ", expr)
        return super().eval(expr)

    def external_action(self, node):
        raise AssertionError("Unexpected side-effecting action in a read-only library: " + node.tag)


@pytest.fixture(autouse=True)
def command_keyword(monkeypatch):
    path = fm.PATH.replace("|md|this|", "|md|command|this|")
    monkeypatch.setattr(fm, "PATH", path)
    monkeypatch.setattr(fm, "TOKEN", re.compile(r"'[^']*'|" + path + r"|\b(?:true|false|null|gt|lt|ge|le)\b"))


@pytest.fixture
def libraries(mod_root):
    found = {}
    for name in ("gt_fleet_data.xml", "gt_libraries_general.xml"):
        tree = etree.parse(str(mod_root / "md" / name))
        prefix = "md.GT_Libraries_General." if name == "gt_libraries_general.xml" else ""
        for lib in tree.xpath("//library"):
            found[prefix + lib.get("name")] = lib
    return found


def command(name):
    return Obj(value="command." + name)


def sector(name="Argon Prime"):
    return Obj(exists=True, knownname=name, isclass={"station": False, "sector": True})


def station(name="Hub Station", where="Hatikvah"):
    return Obj(exists=True, knownname=name, sector=sector(where), isclass={"station": True, "sector": False})


def order(order_id, deal=None):
    return Obj(id=order_id, **({"trade": deal} if deal else {}))


def deal(partner, buying):
    """A native trade deal as vanilla order.trade.perform reads it: the partner is `owner`,
    `seller.exists` means the ship is buying."""
    if buying:
        return Obj(owner=partner, seller=partner, buyer=Obj(exists=False), ware="ware.ore")
    return Obj(owner=partner, seller=Obj(exists=False), buyer=partner, ware="ware.ore")


def make_ship(current=None, queue=(), trade_orders=(), pilot=True, default_order="GalaxyTraderMK3",
              cargo=(500, 380, ()), home=None):
    capacity, free, wares = cargo
    ship = Obj(exists=True, idcode="GT-001", knownname="Trader", order=current, orders=list(queue),
               tradeorders=list(trade_orders), defaultorder=Obj(id=default_order, home=home or sector("Home Sector")),
               cargo=Obj(capacity=Obj(all=capacity), free=Obj(all=free), list=[w for w, _ in wares]),
               pilot=Obj(exists=True, name="Ada Vale", command=None) if pilot else None)
    ship.cargo_amounts = {w: n for w, n in wares}
    return ship


def freeze(value):
    """Structural snapshot of the registries (components by identity) to prove nothing was written."""
    if isinstance(value, Obj):
        return ("component", id(value))
    if isinstance(value, dict):
        return {(id(k) if isinstance(k, Obj) else k): freeze(v) for k, v in value.items()}
    if isinstance(value, list):
        return [freeze(v) for v in value]
    return value


def freeze(value):
    """Structural snapshot of the registries (components by identity) to prove nothing was written."""
    if isinstance(value, Obj):
        return ("component", id(value))
    if isinstance(value, dict):
        return {(id(k) if isinstance(k, Obj) else k): freeze(v) for k, v in value.items()}
    if isinstance(value, list):
        return [freeze(v) for v in value]
    return value


def read(libraries, ship, registry=None, pilots=None, phase=None, pilot_command=None, other_ship_phase=None):
    """Runs the library exactly as the snapshot loop does and returns (detail, global before, global after)."""
    vm = FleetRuntime(libraries)
    if ship.get("pilot") is not None:
        ship["pilot"]["command"] = pilot_command
    vm.cargo_amounts = getattr(ship, "cargo_amounts", {})
    vm.env["global"] = {"GT_Ships": {ship: registry} if registry is not None else {},
                        "GT_Pilots": {ship["pilot"]: pilots} if pilots is not None and ship.get("pilot") else {},
                        "GT_SearchSemaphore": {"PhaseStateByShip": {
                            **({ship: phase} if phase else {}),
                            **({Obj(exists=True): other_ship_phase} if other_ship_phase else {})}}}
    before = freeze(vm.env["global"])
    vm.env["p_ship"], vm.env["p_pilot"] = ship, ship.get("pilot")
    node = etree.fromstring('<actions><run_actions ref="GT_Fleet_ReadShipDetail" result="$out">'
                            '<param name="ship" value="$p_ship"/><param name="pilot" value="$p_pilot"/>'
                            '</run_actions></actions>')
    vm.run(node)
    return vm.env["out"], before, freeze(vm.env["global"])


def activity(libraries, ship, **evidence):
    detail, before, after = read(libraries, ship, **evidence)
    assert before == after, "the library wrote to a global registry"
    return detail["Activity"], detail["ActivitySource"]


def test_the_write_guard_detects_a_registry_write(libraries):
    libraries = dict(libraries)
    libraries["GT_Fleet_ReadShipDetail"] = etree.fromstring(
        '<library name="GT_Fleet_ReadShipDetail"><params><param name="ship"/><param name="pilot"/></params><actions>'
        '<set_value name="global.$GT_Ships.{$ship}" exact="table[]"/>'
        '<set_value name="$r" exact="table[]"/><return value="$r"/></actions></library>')
    with pytest.raises(AssertionError, match="wrote to a global registry"):
        activity(libraries, make_ship(current=order("GalaxyTraderMK3")))


# --- activity: one test per authoritative signal ------------------------------------------------

def test_no_evidence_is_unknown_not_idle(libraries):
    assert activity(libraries, make_ship(current=order("GalaxyTraderMK3"))) == ("unknown", None)


def test_a_ship_without_any_order_is_unknown(libraries):
    assert activity(libraries, make_ship(current=None)) == ("unknown", None)


@pytest.mark.parametrize("registry, pilot_command, source", [
    ({"Escaping": True}, None, "gt_ships_escaping"),
    ({}, command("withdrawbattle"), "command_withdrawbattle"),
])
def test_retreat(libraries, registry, pilot_command, source):
    ship = make_ship(current=order("GalaxyTraderMK3"))
    assert activity(libraries, ship, registry=registry, pilot_command=pilot_command) == ("retreat", source)


@pytest.mark.parametrize("current, queue, state, source", [
    (None, [], "training_in_progress", "pilot_training_in_progress"),
    ("DockAndTrain", [], None, "order_dockandtrain"),
    ("GalaxyTraderMK3", ["DockAndTrain"], None, "order_dockandtrain"),
])
def test_training(libraries, current, queue, state, source):
    ship = make_ship(current=order(current) if current else None, queue=[order(q) for q in queue])
    pilots = {"TrainingState": state} if state else {}
    assert activity(libraries, ship, pilots=pilots) == ("training", source)


@pytest.mark.parametrize("state", ["manual_training_queued", "needs_training", "training_unavailable_funds",
                                   "training_unavailable_station", "active"])
def test_a_pilot_training_state_other_than_in_progress_is_not_an_activity(libraries, state):
    ship = make_ship(current=order("GalaxyTraderMK3"))
    assert activity(libraries, ship, pilots={"TrainingState": state}) == ("unknown", None)


@pytest.mark.parametrize("current, queue, registry, source", [
    ("Repair", [], {}, "order_repair"),
    ("GalaxyTraderMK3", ["Repair"], {}, "order_repair"),
    ("GalaxyTraderMK3", [], {"NeedsRepair": True}, "gt_ships_needsrepair"),
])
def test_repair(libraries, current, queue, registry, source):
    ship = make_ship(current=order(current), queue=[order(q) for q in queue])
    assert activity(libraries, ship, registry=registry) == ("repair", source)


@pytest.mark.parametrize("order_id", ["Equip", "Resupply"])
def test_resupply(libraries, order_id):
    assert activity(libraries, make_ship(current=order(order_id))) == ("resupply", "order_equip_resupply")
    assert activity(libraries, make_ship(current=order("GalaxyTraderMK3"), queue=[order(order_id)])) \
        == ("resupply", "order_equip_resupply")


def test_pilot_exchange_comes_from_the_engine_order_not_the_registry_flag(libraries):
    ship = make_ship(current=order("DockAndPilotExchange"))
    assert activity(libraries, ship) == ("exchange", "order_pilot_exchange")
    stale_flag = make_ship(current=order("GalaxyTraderMK3"))
    assert activity(libraries, stale_flag, registry={"PilotExchange": True}) == ("unknown", None)


def test_working_means_a_trade_order_exists(libraries):
    hub = station()
    ship = make_ship(current=order("TradePerform", deal(hub, True)), trade_orders=[order("TradePerform", deal(hub, True))])
    assert activity(libraries, ship) == ("working", "trade_orders")


def test_a_stale_trade_command_alone_is_not_working(libraries):
    # MK3/MK4 leave command.trade set after a trade finishes; only trade orders prove work.
    ship = make_ship(current=order("GalaxyTraderMK3"))
    assert activity(libraries, ship, pilot_command=command("trade")) == ("unknown", None)


@pytest.mark.parametrize("name", ["freemining", "mining"])
def test_mining_commands_are_working(libraries, name):
    ship = make_ship(current=order("GalaxyMiner"), default_order="GalaxyMiner")
    assert activity(libraries, ship, pilot_command=command(name)) == ("working", "command_mining")


def test_collecting_for_the_miner_is_working(libraries):
    ship = make_ship(current=order("MiningCollect"), default_order="GalaxyMiner")
    assert activity(libraries, ship) == ("working", "order_mining_collect")


@pytest.mark.parametrize("phase", ["cache_queued", "cache_active", "live_queued", "live_active",
                                   "clearance_queued", "clearance_active", "mk4live_queued", "mk4live_active"])
def test_searching_means_the_scheduler_holds_a_phase_for_the_ship(libraries, phase):
    ship = make_ship(current=order("GalaxyTraderMK3"))
    assert activity(libraries, ship, phase=phase) == ("searching", "search_phase_" + phase)


def test_the_search_command_alone_does_not_prove_a_search_is_in_flight(libraries):
    ship = make_ship(current=order("GalaxyTraderMK3"))
    assert activity(libraries, ship, pilot_command=command("searchtrades")) == ("unknown", None)


def test_another_ships_search_phase_is_not_this_ships(libraries):
    ship = make_ship(current=order("GalaxyTraderMK3"))
    assert activity(libraries, ship, phase=None, other_ship_phase="live_active") == ("unknown", None)


@pytest.mark.parametrize("current, pilot_command, source", [
    ("GalaxyTraderMK3", command("wait"), "command_wait"),
    ("GTIdlePark", None, "order_idlepark"),
])
def test_waiting(libraries, current, pilot_command, source):
    ship = make_ship(current=order(current))
    assert activity(libraries, ship, pilot_command=pilot_command) == ("waiting", source)


def test_a_pilotless_ship_still_reads_the_order_queue(libraries):
    ship = make_ship(current=order("Repair"), pilot=False)
    assert activity(libraries, ship) == ("repair", "order_repair")


@pytest.mark.parametrize("scenario, expected", [
    # retreat beats everything else
    (dict(current="DockAndTrain", registry={"Escaping": True}, trade=True, phase="live_active", cmd="wait"), "retreat"),
    # training beats repair, working, searching and waiting
    (dict(current="GalaxyTraderMK3", queue=["DockAndTrain"], registry={"NeedsRepair": True}, trade=True, phase="live_active"), "training"),
    (dict(current="GalaxyTraderMK3", pilot_state="training_in_progress", trade=True, phase="live_active", cmd="wait"), "training"),
    # repair beats resupply, working, searching and waiting
    (dict(current="Equip", registry={"NeedsRepair": True}, trade=True), "repair"),
    (dict(current="Repair", queue=["Resupply"]), "repair"),
    # resupply beats exchange, working, searching and waiting
    (dict(current="DockAndPilotExchange", queue=["Equip"]), "resupply"),
    (dict(current="Resupply", trade=True, phase="live_active", cmd="wait"), "resupply"),
    # exchange beats working, searching and waiting
    (dict(current="DockAndPilotExchange", trade=True, phase="live_active", cmd="wait"), "exchange"),
    # working beats searching and waiting
    (dict(current="GalaxyTraderMK3", trade=True, phase="live_active", cmd="wait"), "working"),
    (dict(current="GalaxyTraderMK3", phase="live_active", cmd="freemining"), "working"),
    # searching beats waiting
    (dict(current="GalaxyTraderMK3", phase="live_active", cmd="wait"), "searching"),
])
def test_precedence(libraries, scenario, expected):
    hub = station()
    trade = [order("TradePerform", deal(hub, True))] if scenario.get("trade") else []
    ship = make_ship(current=order(scenario["current"]), queue=[order(q) for q in scenario.get("queue", [])], trade_orders=trade)
    pilots = {"TrainingState": scenario["pilot_state"]} if scenario.get("pilot_state") else {}
    cmd = command(scenario["cmd"]) if scenario.get("cmd") else None
    result, _ = activity(libraries, ship, registry=scenario.get("registry", {}), pilots=pilots,
                         phase=scenario.get("phase"), pilot_command=cmd)
    assert result == expected


# --- per-role scenarios: the same evidence rules apply, only the signals each role publishes differ ---

@pytest.mark.parametrize("role", ["GalaxyTraderMK1", "GalaxyTraderMK2", "GalaxyTraderMK3", "GalaxyTraderMK4Supply",
                                  "GalaxyMiner", "Assist"])
def test_a_trade_order_makes_every_role_working(libraries, role):
    hub = station()
    ship = make_ship(current=order("TradePerform", deal(hub, False)), trade_orders=[order("TradePerform", deal(hub, False))],
                     default_order=role)
    assert activity(libraries, ship) == ("working", "trade_orders")


@pytest.mark.parametrize("role", ["GalaxyTraderMK1", "GalaxyTraderMK2", "GalaxyMiner", "Assist"])
def test_roles_that_publish_no_search_or_wait_state_between_actions_stay_unknown(libraries, role):
    ship = make_ship(current=order(role), default_order=role)
    assert activity(libraries, ship) == ("unknown", None)


# --- destination, cargo, home -------------------------------------------------------------------

def test_destination_is_the_partner_of_the_current_trade_order(libraries):
    hub = station("Hub Station", "Argon Prime")
    ship = make_ship(current=order("TradePerform", deal(hub, False)), trade_orders=[order("TradePerform", deal(hub, False))])
    detail, _, _ = read(libraries, ship)
    assert detail["DestinationStation"] is hub
    assert (detail["DestinationName"], detail["DestinationSector"], detail["DestinationLeg"]) == \
        ("Hub Station", "Argon Prime", "sell")


def test_a_buy_deal_is_a_buy_leg(libraries):
    depot = station("Ore Depot", "Omicron")
    ship = make_ship(current=order("TradePerform", deal(depot, True)), trade_orders=[order("TradePerform", deal(depot, True))])
    detail, _, _ = read(libraries, ship)
    assert (detail["DestinationName"], detail["DestinationLeg"]) == ("Ore Depot", "buy")


def test_a_queued_trade_order_is_the_destination_while_another_order_runs(libraries):
    depot = station("Ore Depot", "Omicron")
    ship = make_ship(current=order("Undock"), trade_orders=[order("TradePerform", deal(depot, True))])
    detail, _, _ = read(libraries, ship)
    assert detail["DestinationName"] == "Ore Depot"


def test_no_trade_order_means_no_destination(libraries):
    detail, _, _ = read(libraries, make_ship(current=order("DockAndTrain")))
    assert detail["DestinationStation"] is None and detail["DestinationName"] is None
    assert detail["DestinationSector"] is None and detail["DestinationLeg"] is None


def test_cargo_is_volume_used_of_capacity_with_wares(libraries):
    ore, gas = Obj(name="Ore"), Obj(name="Hydrogen")
    ship = make_ship(cargo=(500, 380, ((ore, 100), (gas, 20))))
    detail, _, _ = read(libraries, ship)
    assert (detail["CargoCapacity"], detail["CargoUsed"]) == (500, 120)
    assert [(w["Name"], w["Count"]) for w in detail["CargoWares"]] == [("Ore", 100), ("Hydrogen", 20)]


def test_an_empty_hold_has_a_capacity_and_no_wares(libraries):
    detail, _, _ = read(libraries, make_ship(cargo=(750, 750, ())))
    assert (detail["CargoCapacity"], detail["CargoUsed"], detail["CargoWares"]) == (750, 0, [])


def test_wares_with_a_zero_count_are_not_listed(libraries):
    ore = Obj(name="Ore")
    detail, _, _ = read(libraries, make_ship(cargo=(100, 100, ((ore, 0),))))
    assert detail["CargoWares"] == []


def test_cargo_that_the_engine_does_not_report_is_null_not_zero(libraries):
    ship = make_ship()
    ship["cargo"] = Obj(list=[])  # no capacity / free volume
    detail, _, _ = read(libraries, ship)
    assert detail["CargoCapacity"] is None and detail["CargoUsed"] is None


def test_home_sector_comes_from_the_shared_home_resolver(libraries):
    home = sector("Hatikvah")
    detail, _, _ = read(libraries, make_ship(home=home))
    assert detail["HomeSector"] is home and detail["HomeSectorName"] == "Hatikvah"


def test_no_resolvable_home_is_null(libraries):
    ship = make_ship()
    ship["defaultorder"] = Obj(id="GalaxyTraderMK3")
    detail, _, _ = read(libraries, ship)
    assert detail["HomeSector"] is None and detail["HomeSectorName"] is None
