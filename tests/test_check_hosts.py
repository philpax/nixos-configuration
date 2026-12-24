"""check-hosts.py copies a checkout that, on redline, holds real secrets."""

import importlib.util
import subprocess
from pathlib import Path

import pytest

_spec = importlib.util.spec_from_file_location(
    "check_hosts", Path(__file__).resolve().parent / "check-hosts.py"
)
check_hosts = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check_hosts)


@pytest.fixture
def checkout(tmp_path, monkeypatch):
    repo = tmp_path / "repo"
    (repo / "redline/secrets").mkdir(parents=True)
    (repo / "base.nix").write_text(f"{{ imports = [ {check_hosts.HARDWARE} ]; }}")
    subprocess.run(["git", "init", "-q", str(repo)], check=True)
    monkeypatch.setattr(check_hosts, "REPO", repo)
    return repo


def test_stubs_never_write_through_linked_secrets(checkout, tmp_path):
    real = tmp_path / "restic.nix"
    real.write_text("real")
    (checkout / "redline/secrets/restic.nix").symlink_to(real)
    (checkout / "redline/secrets/extra.nix").write_text("real")
    tree = check_hosts.export(tmp_path / "copy", None, stub=True)
    assert real.read_text() == "real"
    stubs = {path.name: path.read_text() for path in check_hosts.STUBS.glob("secrets/*")}
    copied = {path.name: path.read_text() for path in (tree / "redline/secrets").iterdir()}
    assert copied == stubs
    assert check_hosts.HARDWARE not in (tree / "base.nix").read_text()


def test_build_uses_the_real_inputs(checkout, tmp_path):
    (checkout / "redline/secrets/restic.nix").write_text("real")
    tree = check_hosts.export(tmp_path / "copy", None, stub=False)
    assert (tree / "redline/secrets/restic.nix").read_text() == "real"
    assert check_hosts.HARDWARE in (tree / "base.nix").read_text()
