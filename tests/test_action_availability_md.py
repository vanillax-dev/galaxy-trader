"""GT action availability rules (md/gt_action_availability.xml) executed in the repo's MD interpreter.

The ship context menu and the fleet screen both read these libraries, so what is asserted here is
what both offer. GLX_ShipIsInGTService is a double (its own rule lives in glx_lib_orders.xml).
"""
import re

import pytest
from lxml import etree

from fixtures import faction_filter_md as fm
from fixtures.faction_filter_md import Record, Runtime
from test_shared_qualification_read import settings, shared_reads

PROTECTED = ["GalaxyTraderMK3", "GalaxyTraderMK4Supply"]
STUBS = {
    "md.GLX_Lib_Orders.GLX_ShipIsInGTService":
        '<library><params><param name="ship"/></params><actions><return value="$ship.inservice"/></actions></library>',
}


@pytest.fixture(autouse=True)
def class_paths(monkeypatch):
    path = fm.PATH.replace("|md|this|", "|md|class|this|")
    monkeypatch.setattr(fm, "PATH", path)
    monkeypatch.setattr(fm, "TOKEN", re.compile(r"'[^']*'|" + path + r"|\b(?:true|false|null|gt|lt|ge|le)\b"))


@pytest.fixture
def libraries(mod_root):
    tree = etree.parse(str(mod_root / "md" / "gt_action_availability.xml"))
    found = shared_reads(mod_root)
    found.update({name: etree.fromstring(xml) for name, xml in STUBS.items()})
    found.update({lib.get("name"): lib for lib in tree.xpath("//library")})
    return found


def order(order_id, base=None):
    return Record(id=order_id, **({"baseorder": Record(id=base)} if base else {}))


def ship(default=None, commander=None, subordinates=0, player=True, inservice=True):
    s = Record(exists=True, isplayerowned=player, isclass={"ship": True}, inservice=inservice,
               allsubordinates=[object()] * subordinates)
    if default:
        s["defaultorder"] = default
    if commander:
        s["commander"] = commander
    return s


class AvailRuntime(Runtime):
    def get(self, path):
        # run_actions only carries global/lookup/datatype/md into a library, so class lookups resolve here.
        if path.lstrip("@").startswith("class."):
            return self.parts(path)[-1]
        return super().get(path)


def avail(libraries, name, target, vanilla_xp=False, gt_ships=()):
    vm = AvailRuntime(None)
    vm.libraries = libraries
    vm.env["global"] = {"GT_GlobalSettings": settings(vanilla_xp=vanilla_xp), "GT_ProtectedOrderIDs": PROTECTED,
                        "GT_Ships": {s: {} for s in gt_ships}}
    vm.env["p_ship"] = target
    vm.run(etree.fromstring(f'<actions><run_actions ref="{name}" result="$out">'
                            '<param name="ship" value="$p_ship"/></run_actions></actions>'))
    return vm.env["out"]


def gt_subordinate():
    commander = ship(order("GalaxyTraderMK3"), subordinates=1)
    return ship(order("Assist", base="GalaxyTraderMK3"), commander=commander)


# --- vanilla-XP-only mode ---------------------------------------------------------------------

def test_promote_is_offered_for_a_gt_subordinate(libraries):
    assert avail(libraries, "GT_Avail_Promote", gt_subordinate()) == "ok"


def test_promote_is_unavailable_with_a_reason_in_vanilla_xp_only_mode(libraries):
    assert avail(libraries, "GT_Avail_Promote", gt_subordinate(), vanilla_xp=True) == "vanillaXp"


def test_promote_still_names_a_non_gt_ship_first_in_vanilla_xp_only_mode(libraries):
    assert avail(libraries, "GT_Avail_Promote", ship(order("TradeRoutine")), vanilla_xp=True) == "noGTOrder"


@pytest.mark.parametrize("name", ["GT_Avail_Rename", "GT_Avail_Promote"])
def test_vanilla_xp_only_actions_follow_the_shared_read(libraries, name):
    assert avail(libraries, name, gt_subordinate(), vanilla_xp=True) == "vanillaXp"
    assert avail(libraries, name, gt_subordinate(), vanilla_xp=False) == "ok"


def test_diagnose_stays_available_in_vanilla_xp_only_mode(libraries):
    assert avail(libraries, "GT_Avail_Diagnose", gt_subordinate(), vanilla_xp=True) == "ok"
