"""Fleet qualification visibility, MD side: the per-ship qualification read and its wiring.

The real library XML runs in the repo's small MD interpreter (same technique as
test_shared_qualification_read.py), so a library that registered a pilot or wrote anything would
fail outright. Expected thresholds are the spec literals (S 2, M 4, L 7, XL 10). Collecting the
whole snapshot (find_ship_by_true_owner) and the live signal round trip are in-game checks; the
wiring tests parse the MD sources instead.
"""
import copy

import pytest
from lxml import etree

from fixtures.faction_filter_md import Record
from test_shared_qualification_read import (CLASSES, FIRST_TIER_LEVEL, ModsRuntime, ware_paths,  # noqa: F401
                                            make_ship, research, settings, shared_reads)

MODS = "md.GT_Ship_Modifications."
FLEET = "md.GT_Fleet_Data."


@pytest.fixture
def libraries(mod_root):
    found = shared_reads(mod_root)
    for file, prefix in (("gt_ship_modifications.xml", MODS), ("gt_fleet_data.xml", FLEET)):
        tree = etree.parse(str(mod_root / "md" / file))
        found.update({prefix + lib.get("name"): lib for lib in tree.xpath("//library")})
        if file == "gt_ship_modifications.xml":  # its libraries call each other by short name
            found.update({lib.get("name"): lib for lib in tree.xpath("//library")})
    return found


def make_vm(libraries, pilots, **research_flags):
    vm = ModsRuntime(libraries)
    vm.env["global"] = {"GT_GlobalSettings": settings(), "GT_Pilots": pilots}
    vm.wares = {**research(**research_flags),
                **{f"mod_{slot}_gt_level{i}": f"{slot}{i}" for slot in ("ship", "engine") for i in (1, 2, 3)}}
    vm.env["player"] = {"entity": {}}
    return vm


def pilot_with(level=None):
    pilot = Record(exists=True)
    row = {} if level is None else {"Level": level}
    return pilot, {pilot: row}


def frozen(vm):
    """Registry content by pilot identity (Record keys compare by identity, deepcopy would break them)."""
    pilots = vm.env["global"].get("GT_Pilots")
    return (sorted((id(k), sorted(v.items())) for k, v in pilots.items()) if pilots is not None else None,
            copy.deepcopy(vm.env["global"]["GT_GlobalSettings"]), copy.deepcopy(vm.env["player"]))


def read(vm, ship, pilot):
    node = etree.fromstring(f'<actions><run_actions ref="{FLEET}GT_Fleet_ReadQualification" result="$out">'
                            '<param name="ship" value="$p_ship"/><param name="pilot" value="$p_pilot"/>'
                            '</run_actions></actions>')
    vm.env["p_ship"], vm.env["p_pilot"] = ship, pilot
    vm.run(node)
    return vm.env["out"]


def qualification(libraries, cls, level, **flags):
    pilot, pilots = pilot_with(level)
    return read(make_vm(libraries, pilots, **flags), make_ship(cls), pilot)


@pytest.mark.parametrize("cls", CLASSES)
def test_required_level_is_the_first_bonus_threshold_of_the_class(libraries, cls):
    first = FIRST_TIER_LEVEL[cls]
    below, at = qualification(libraries, cls, first - 1), qualification(libraries, cls, first)
    assert (below["State"], below["RequiredLevel"], below["PilotLevel"]) == ("unqualified", first, first - 1)
    assert (at["State"], at["RequiredLevel"], at["PilotLevel"]) == ("qualified", first, first)
    assert qualification(libraries, cls, first + 5)["State"] == "qualified"
    assert at["Class"] == cls


def test_unqualified_is_never_a_research_block(libraries):
    result = qualification(libraries, "m", 3, mk1=False, mk2=False, mk3=False)
    assert (result["State"], result["ResearchBlockedTier"]) == ("unqualified", 0)


@pytest.mark.parametrize("level, tier", [(2, 1), (4, 2), (7, 3)])
def test_research_block_is_a_qualified_pilot_with_a_blocked_tier(libraries, level, tier):
    result = qualification(libraries, "s", level, mk1=False, mk2=False, mk3=False)
    assert (result["State"], result["ResearchBlockedTier"]) == ("qualified", tier)


def test_fully_researched_pilot_has_no_blocked_tier(libraries):
    result = qualification(libraries, "xl", 15)
    assert (result["State"], result["ResearchBlockedTier"]) == ("qualified", 0)


def test_unrecognised_ship_class_is_unknown_not_unqualified(libraries):
    result = qualification(libraries, "xs", 15)
    assert result["State"] == "unknown_class"
    assert result["RequiredLevel"] is None and result["Class"] is None
    assert result["PilotLevel"] == 15


@pytest.mark.parametrize("case", ["no_pilot", "no_row", "no_level"])
def test_unknown_pilot_is_unknown_and_skips_the_library(libraries, case):
    pilot, pilots = pilot_with(None)
    if case == "no_pilot":
        pilot = None
    elif case == "no_row":
        pilots = {}
    vm = make_vm(libraries, pilots)
    before = frozen(vm)
    result = read(vm, make_ship("s"), pilot)
    assert result["State"] == "unknown_pilot"
    assert result["PilotLevel"] is None and result["RequiredLevel"] is None and result["Class"] is None
    assert frozen(vm) == before, "an unknown pilot is never registered"


def test_missing_pilot_registry_is_unknown(libraries):
    vm = make_vm(libraries, {})
    del vm.env["global"]["GT_Pilots"]
    assert read(vm, make_ship("s"), Record(exists=True))["State"] == "unknown_pilot"


def test_the_read_does_not_depend_on_the_modifications_toggle(libraries):
    pilot, pilots = pilot_with(4)
    vm = make_vm(libraries, pilots)
    vm.env["global"]["GT_GlobalSettings"] = settings(enabled=False)
    assert read(vm, make_ship("m"), pilot)["State"] == "qualified"
    vm.env["global"]["GT_GlobalSettings"] = settings(enabled=True, vanilla_xp=True)
    assert read(vm, make_ship("m"), pilot)["State"] == "qualified"


def test_the_read_writes_nothing(libraries):
    pilot, pilots = pilot_with(4)
    vm = make_vm(libraries, pilots)
    before = frozen(vm)
    read(vm, make_ship("m"), pilot)
    assert frozen(vm) == before


# --- wiring (parsed from the MD sources) ------------------------------------------------------

def test_snapshot_header_and_rows_carry_the_qualification_facts(mod_root):
    source = (mod_root / "md" / "gt_fleet_data.xml").read_text(encoding="utf-8")
    assert 'ref="md.GT_Ship_Modifications.GT_Read_Modifications_Effective"' in source
    for key in ("$ModificationsEffective", "$ModificationsReason", "$QualState", "$QualClass", "$QualPilotLevel",
                "$QualRequiredLevel", "$QualResearchTier"):
        assert key in source, key


def test_settings_changes_reach_the_screen_by_event_not_by_polling(mod_root):
    tree = etree.parse(str(mod_root / "md" / "gt_fleet_data.xml"))
    cue = tree.xpath('//cue[@name="GT_Fleet_ModificationsChanged"]')[0]
    signalled = cue.xpath("conditions/event_object_signalled")[0]
    assert (signalled.get("object"), signalled.get("param")) == ("player.galaxy", "'GT_Modifications_Settings_Changed'")
    assert not cue.xpath(".//delay|.//*[@timeout]|.//check_interval|conditions/check_value"), "no timers or polling"
    assert cue.xpath('.//run_actions[@ref="md.GT_Ship_Modifications.GT_Read_Modifications_Effective"]')
    assert cue.xpath('.//raise_lua_event[@name="\'gt.fleetModificationsChanged\'"]')
    # The signal this listens for is the one the settings menu raises for both toggles.
    menu = (mod_root / "md" / "glx_lib_settings_menu.xml").read_text(encoding="utf-8")
    assert "'GT_Modifications_Settings_Changed'" in menu and "$UseVanillaXPOnly" in menu
