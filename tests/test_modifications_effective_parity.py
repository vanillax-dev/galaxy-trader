"""One source of truth for "GT ship modifications are effective".

GT_Read_Modifications_Effective (md/gt_ship_modifications.xml) decides it: toggle on and
vanilla-XP-only mode off, an unset toggle is off. Fleet-wide reconciliation runs here in the repo's
MD interpreter; Diagnose and the performance display are cues/libraries too large to execute, so
their wiring is parsed from the sources.
"""
import pytest
from lxml import etree

from fixtures.faction_filter_md import Record
from test_shared_qualification_read import ModsRuntime, settings, shared_reads, ware_paths  # noqa: F401

READ = "md.GT_Ship_Modifications.GT_Read_Modifications_Effective"
VANILLA_READ = "md.GT_Libraries_General.GT_Read_VanillaXpOnly"
REFRESH, CLEANUP = "md.GT_Ship_Modifications.DeferredShipModificationRefresh", "cleanup"

STUBS = {
    "md.GT_Ship_State_Utilities.GT_CheckGTOrderStatus":
        '<library><actions><return value="table[$IsGTControlled = $ship.gtcontrolled]"/></actions></library>',
    "GT_Cleanup_NonGT_Ship_Modifications":
        f'<library><actions><signal_cue_instantly cue="{CLEANUP}"/></actions></library>',
}


class FleetRuntime(ModsRuntime):
    def external_action(self, node):
        if node.tag == "signal_cue_instantly":
            self.events.append((node.get("cue"), self.env.get("ship")))
            return
        raise AssertionError("Unexpected side-effecting action: " + node.tag)


@pytest.fixture
def libraries(mod_root):
    tree = etree.parse(str(mod_root / "md" / "gt_ship_modifications.xml"))
    found = {**shared_reads(mod_root), **{lib.get("name"): lib for lib in tree.xpath("//library")}}
    found.update({name: etree.fromstring(xml) for name, xml in STUBS.items()})
    return found


def ship(gt):
    return Record(exists=True, iswreck=False, isoperational=True, gtcontrolled=gt)


def reconcile_all(libraries, config, override=None):
    gt_ship, other_ship = ship(True), ship(False)
    vm = FleetRuntime(libraries)
    vm.env["global"] = {"GT_GlobalSettings": config, "GT_Ships": {gt_ship: {}, other_ship: {}}}
    vm.env["p_override"] = override
    vm.run(etree.fromstring('<actions><run_actions ref="GT_Reconcile_All_GT_Ship_Modifications">'
                            '<param name="modificationsEnabledOverride" value="$p_override"/>'
                            '</run_actions></actions>'))
    outcome = {s: cue for cue, s in vm.events}
    return outcome[gt_ship], outcome[other_ship]


@pytest.mark.parametrize("config, override, expected", [
    (settings(enabled=True), None, (REFRESH, CLEANUP)),
    (settings(enabled=False), None, (REFRESH, REFRESH)),
    (settings(toggle_present=False), None, (REFRESH, REFRESH)),
    (settings(enabled=True, vanilla_xp=True), None, (REFRESH, REFRESH)),
    (settings(enabled=False), True, (REFRESH, CLEANUP)),
    (settings(enabled=True), False, (REFRESH, REFRESH)),
    (settings(enabled=False, vanilla_xp=True), True, (REFRESH, REFRESH)),
])
def test_fleet_reconcile_follows_the_effective_read(libraries, config, override, expected):
    """Effective: GT ships converge, non-GT ships are cleaned. Not effective: every ship takes the
    disable refresh - the same answer single-ship reconcile gives (unset toggle and vanilla-XP-only are off)."""
    assert reconcile_all(libraries, config, override) == expected


def library(mod_root, file, name):
    return etree.parse(str(mod_root / "md" / file)).xpath(f'//library[@name="{name}"]')[0]


def source(element):
    return etree.tostring(element, encoding="unicode")


@pytest.mark.parametrize("file, name", [
    ("gt_ship_modifications.xml", "GT_Reconcile_All_GT_Ship_Modifications"),
    ("gt_ship_management.xml", "Calculate_Performance_Modifier"),
])
def test_library_decides_through_the_effective_read(mod_root, file, name):
    element = library(mod_root, file, name)
    text = source(element)
    assert "$Modifications.$Enabled" not in text and "$UseVanillaXPOnly" not in text, name
    assert any(r.get("ref") in (READ, "GT_Read_Modifications_Effective") for r in element.iter("run_actions")), name


def test_diagnose_reports_the_effective_read(mod_root):
    text = (mod_root / "md" / "gt_context_diagnose.xml").read_text(encoding="utf-8")
    assert "$Modifications.$Enabled" not in text, "Diagnose must not keep its own copy of the toggle rule"
    assert f'ref="{READ}"' in text


def test_vanilla_xp_only_is_read_in_one_place(mod_root):
    for file in ("gt_ship_modifications.xml", "gt_action_availability.xml"):
        text = (mod_root / "md" / file).read_text(encoding="utf-8")
        assert "$UseVanillaXPOnly" not in text, file
        assert f'ref="{VANILLA_READ}"' in text, file
    assert "$UseVanillaXPOnly" in source(library(mod_root, "gt_libraries_general.xml", "GT_Read_VanillaXpOnly"))
