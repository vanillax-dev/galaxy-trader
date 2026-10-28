"""Shared, side-effect-free qualification read in md/gt_ship_modifications.xml.

The real library XML is executed by the repo's small MD interpreter
(scripts/fixtures/faction_filter_md.py), the same technique scripts/test_mod_refit.py uses
for gt_mod_refit.xml. The interpreter raises on any action it does not know, so a library that
registered a pilot, wrote equipment or touched a registry would fail these tests outright.
Expected values are the spec literals (S 2, M 4, L 7, XL 10), not recomputed from the code.
"""
import copy
import re

import pytest
from lxml import etree

from fixtures import faction_filter_md as fm
from fixtures.faction_filter_md import Record, Runtime

CLASSES = ("s", "m", "l", "xl")
FIRST_TIER_LEVEL = {"s": 2, "m": 4, "l": 7, "xl": 10}


class Stop(Exception):
    pass


class XInt(int):
    """X4 concatenates numbers into strings; Python does not."""

    def __add__(self, other):
        return str(int(self)) + other if isinstance(other, str) else int(self) + other

    def __radd__(self, other):
        return other + str(int(self)) if isinstance(other, str) else other + int(self)


class Ship(Record):
    def __add__(self, other):
        return "SHIP" + other


class ModsRuntime(Runtime):
    def __init__(self, libraries):
        super().__init__(None)
        self.libraries = libraries
        self.events = []
        self.wares = {}

    def get(self, path):
        # run_actions only carries global/lookup/datatype/md into a library, so ware data is held here.
        if path.lstrip("@").startswith("ware."):
            value = self.wares
            for part in self.parts(path)[1:]:
                value = value[part.lstrip("$")]
            return value
        return super().get(path)

    def set(self, path, value=None, remove=False):
        if type(value) is int:
            value = XInt(value)
        super().set(path, value, remove)

    def eval(self, expression):
        expr = expression.strip()
        if expr.startswith("table["):
            expr = re.sub(r",\s*\n\s*", ", ", expr)
        return super().eval(expr)

    def external_action(self, node):
        # The only external action reconcile may reach in these tests is the Lua install/disable event.
        if node.tag == "raise_lua_event":
            self.events.append(node.get("param"))
            raise Stop()
        raise AssertionError("Unexpected side-effecting action: " + node.tag)


@pytest.fixture(autouse=True)
def ware_paths(monkeypatch):
    path = fm.PATH.replace("|md|this|", "|md|ware|this|")
    monkeypatch.setattr(fm, "PATH", path)
    monkeypatch.setattr(fm, "TOKEN", re.compile(r"'[^']*'|" + path + r"|\b(?:true|false|null|gt|lt|ge|le)\b"))


def shared_reads(mod_root):
    """Libraries outside gt_ship_modifications.xml that its reads call, keyed by their md.* reference."""
    tree = etree.parse(str(mod_root / "md" / "gt_libraries_general.xml"))
    return {"md.GT_Libraries_General." + lib.get("name"): lib for lib in tree.xpath("//library")}


@pytest.fixture
def libraries(mod_root):
    tree = etree.parse(str(mod_root / "md" / "gt_ship_modifications.xml"))
    return {**shared_reads(mod_root), **{lib.get("name"): lib for lib in tree.xpath("//library")}}


def make_ship(cls="s"):
    return Ship(exists=True, iswreck=False, isoperational=True, idcode="GT-001", pilot=None,
                isclass={f"ship_{c}": c == cls for c in ("xs", *CLASSES)})


def research(mk1=True, mk2=True, mk3=True):
    def ware(done):
        return {"research": {"unlocked": done}}
    return {"research_gt_consortium_mod_mk1": ware(mk1), "research_gt_consortium_mod_mk2": ware(mk2),
            "research_gt_consortium_mod_mk3": ware(mk3)}


def settings(enabled=True, vanilla_xp=False, toggle_present=True):
    modifications = {"Enabled": enabled} if toggle_present else {}
    return {"Modifications": modifications, "XP": {"UseVanillaXPOnly": vanilla_xp}}


def make_vm(libraries, global_settings, **research_flags):
    vm = ModsRuntime(libraries)
    vm.env["global"] = {"GT_GlobalSettings": global_settings}
    vm.wares = {**research(**research_flags),
                **{f"mod_{slot}_gt_level{i}": f"{slot}{i}" for slot in ("ship", "engine") for i in (1, 2, 3)}}
    vm.env["player"] = {"entity": {}}
    return vm


def call(vm, ref, **params):
    names = ", ".join(f'<param name="{k}" value="$p_{k}"/>' for k in params)
    node = etree.fromstring(f'<actions><run_actions ref="{ref}" result="$out">{names}</run_actions></actions>')
    for key, value in params.items():
        vm.env[f"p_{key}"] = value
    vm.run(node)
    return vm.env["out"]


def compute(vm, ship, level, enabled=True):
    return call(vm, "GT_Compute_Desired_Modifications", ship=ship, pilotLevel=level, modificationsEnabled=enabled)


# --- effective-enabled read -------------------------------------------------------------------

@pytest.mark.parametrize("config, expected", [
    (settings(enabled=True), (True, "enabled")),
    (settings(enabled=False), (False, "toggle_off")),
    (settings(enabled=True, vanilla_xp=True), (False, "vanilla_xp_mode")),
    (settings(enabled=False, vanilla_xp=True), (False, "vanilla_xp_mode")),
    (settings(toggle_present=False), (False, "toggle_unset")),
])
def test_effective_read_follows_toggle_and_vanilla_xp_mode(libraries, config, expected):
    vm = make_vm(libraries, config)
    result = call(vm, "GT_Read_Modifications_Effective")
    assert (result["Effective"], result["ReasonCode"]) == expected


def test_effective_read_without_any_settings_table_is_not_effective(libraries):
    vm = make_vm(libraries, {})
    assert call(vm, "GT_Read_Modifications_Effective")["Effective"] is False


def test_effective_read_override_replaces_toggle_but_not_vanilla_xp_mode(libraries):
    vm = make_vm(libraries, settings(enabled=False))
    assert call(vm, "GT_Read_Modifications_Effective", toggleOverride=True)["Effective"] is True
    vm = make_vm(libraries, settings(enabled=True))
    assert call(vm, "GT_Read_Modifications_Effective", toggleOverride=False)["Effective"] is False
    vm = make_vm(libraries, settings(enabled=False, vanilla_xp=True))
    assert call(vm, "GT_Read_Modifications_Effective", toggleOverride=True)["Effective"] is False


def test_effective_read_writes_nothing(libraries):
    vm = make_vm(libraries, settings(enabled=True))
    before = copy.deepcopy(vm.env["global"])
    call(vm, "GT_Read_Modifications_Effective")
    assert vm.env["global"] == before


# --- qualification: thresholds, unknown class -------------------------------------------------

@pytest.mark.parametrize("cls", CLASSES)
def test_first_bonus_tier_threshold_per_class(libraries, cls):
    first = FIRST_TIER_LEVEL[cls]
    vm = make_vm(libraries, settings())
    below = compute(vm, make_ship(cls), first - 1)
    at = compute(vm, make_ship(cls), first)
    above = compute(vm, make_ship(cls), first + 1)
    assert (below["QualificationState"], below["QualifyBonusLevel"]) == ("unqualified", 0)
    assert (at["QualificationState"], at["QualifyBonusLevel"]) == ("qualified", 1)
    assert above["QualificationState"] == "qualified"


@pytest.mark.parametrize("enabled", [True, False])
def test_unrecognised_class_is_unknown_not_level_zero(libraries, enabled):
    vm = make_vm(libraries, settings(enabled=enabled))
    result = compute(vm, make_ship("xs"), 15, enabled)
    assert result["ShipClass"] == "unknown"
    assert result["QualificationState"] == "unknown_class"
    assert result["QualifyBonusLevel"] is None
    assert result["DesiredBonusLevel"] == 0
    assert result["ReasonCode"] == ("unknown_class" if enabled else "disabled")


def test_qualification_is_reported_even_when_modifications_are_off(libraries):
    vm = make_vm(libraries, settings(enabled=False))
    result = compute(vm, make_ship("m"), 4, enabled=False)
    assert result["QualificationState"] == "qualified"
    assert result["ReasonCode"] == "disabled"
    assert result["DesiredBonusLevel"] == 0


# --- reason code and research-blocked tier ----------------------------------------------------

def test_unqualified_pilot_reason_code(libraries):
    vm = make_vm(libraries, settings())
    result = compute(vm, make_ship("l"), 6)
    assert result["ReasonCode"] == "below_threshold"
    assert result["ResearchBlockedTier"] == 0


def test_research_block_is_not_unqualified_and_returns_tier_and_code(libraries):
    vm = make_vm(libraries, settings(), mk1=False, mk2=False, mk3=False)
    result = compute(vm, make_ship("s"), 2)
    assert result["QualificationState"] == "qualified"
    assert result["ReasonCode"] == "research_blocked"
    assert result["ResearchBlockedTier"] == 1
    assert result["DesiredBonusLevel"] == 0
    # English detail strings are unchanged for existing diagnose callers.
    assert result["BlockReason"] == "Tier 1 needs Consortium Standard Refinement research"
    assert result["ResearchGateDetail"] == "Tier 1 needs Consortium Standard Refinement research"


@pytest.mark.parametrize("level, tier", [(2, 1), (4, 2), (7, 3)])
def test_research_blocked_tier_follows_the_qualified_tier(libraries, level, tier):
    vm = make_vm(libraries, settings(), mk1=False, mk2=False, mk3=False)
    result = compute(vm, make_ship("s"), level)
    assert result["ResearchBlockedTier"] == tier
    assert result["ReasonCode"] == "research_blocked"


def test_fully_researched_qualified_pilot_is_ready(libraries):
    vm = make_vm(libraries, settings())
    result = compute(vm, make_ship("xl"), 15)
    assert (result["ReasonCode"], result["ResearchBlockedTier"], result["DesiredBonusLevel"]) == ("ready", 0, 3)
    assert result["BlockReason"] == "Ready"


def test_partial_research_reports_lower_tier_ready(libraries):
    vm = make_vm(libraries, settings(), mk1=True, mk2=True, mk3=False)
    result = compute(vm, make_ship("s"), 7)
    assert result["ResearchBlockedTier"] == 3
    assert result["DesiredBonusLevel"] == 2
    assert result["ReasonCode"] == "ready"


def test_compute_writes_nothing(libraries):
    vm = make_vm(libraries, settings())
    before = copy.deepcopy(vm.env["global"])
    compute(vm, make_ship("xs"), 3)
    compute(vm, make_ship("s"), 3)
    assert vm.env["global"] == before


# --- reconciliation uses the shared read ------------------------------------------------------

def reconcile(libraries, config, override=None, **flags):
    vm = make_vm(libraries, config, **flags)
    ship, pilot = make_ship("s"), Record(exists=True)
    ship["pilot"] = pilot
    vm.env["global"]["GT_Pilots"] = {pilot: {"Level": 4}}
    try:
        call(vm, "GT_Reconcile_Ship_Modifications", ship=ship, pilot=pilot, modificationsEnabledOverride=override)
    except Stop:
        pass
    return vm


@pytest.mark.parametrize("config, override, outcome", [
    (settings(enabled=True), None, "reconcile"),
    (settings(enabled=False), None, "disable"),
    (settings(enabled=True, vanilla_xp=True), None, "disable"),
    (settings(enabled=False), True, "reconcile"),
    (settings(enabled=True), False, "disable"),
    (settings(enabled=False, vanilla_xp=True), True, "disable"),
    (settings(toggle_present=False), None, "disable"),
])
def test_reconcile_installs_or_disables_exactly_when_the_read_says_so(libraries, config, override, outcome):
    vm = reconcile(libraries, config, override)
    assert len(vm.events) == 1
    assert vm.events[0].endswith(f"|{outcome}'")
