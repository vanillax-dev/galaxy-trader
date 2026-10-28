import sys
from pathlib import Path

import pytest

MOD_ROOT = Path(__file__).resolve().parents[1]
WORKSPACE_ROOT = MOD_ROOT.parent
SCRIPTS = WORKSPACE_ROOT / "scripts"

if str(SCRIPTS) not in sys.path:
    sys.path.insert(0, str(SCRIPTS))


@pytest.fixture
def mod_root() -> Path:
    return MOD_ROOT


@pytest.fixture
def workspace_root() -> Path:
    return WORKSPACE_ROOT
