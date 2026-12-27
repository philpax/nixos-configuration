"""Tests for Frame's nested desktop."""

import importlib.util
import sys
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

import pytest

ROOT = Path(__file__).resolve().parents[1]


def load_module(name, path, modules=None):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    with patch.dict(sys.modules, modules or {}):
        spec.loader.exec_module(module)
    return module


@pytest.fixture
def umbriel_launch():
    return load_module("frame_umbriel_launch", ROOT / "frame" / "umbriel-launch.py")


def test_session_environment_targets_nested_umbriel_and_cleans_inherited_session(
    umbriel_launch, tmp_path
):
    parent = {
        "DISPLAY": ":42",
        "XDG_RUNTIME_DIR": "/run/user/999",
        "XDG_SESSION_TYPE": "x11",
        "XDG_CURRENT_DESKTOP": "KDE",
        "XDG_SESSION_DESKTOP": "plasma",
        "WAYLAND_DISPLAY": "wayland-9",
        "WAYLAND_SOCKET": "8",
        "UMBRIEL_SOCKET": "/run/user/999/umbriel-wayland-0.sock",
        "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/999/bus",
        "DBUS_SESSION_BUS_PID": "999",
        "XDG_DESKTOP_PORTAL_DIR": "/run/user/999/xdg-desktop-portal",
        "LD_PRELOAD": "/tmp/injected.so",
        "QT_QPA_PLATFORM": "wayland",
        "QT_QPA_PLATFORMTHEME": "qt5ct",
        "PULSE_SERVER": "unix:/run/user/999/pulse/native",
        "PIPEWIRE_REMOTE": "pipewire-9",
        "UNRELATED_VALUE": "keep me",
    }

    env = umbriel_launch.session_environment(parent, tmp_path / "nested-runtime")

    assert env["DISPLAY"] == ":0"
    assert env["XDG_RUNTIME_DIR"] == str(tmp_path / "nested-runtime")
    assert env["XDG_SESSION_TYPE"] == "wayland"
    assert env["XDG_CURRENT_DESKTOP"] == "umbriel"
    assert env["XDG_SESSION_DESKTOP"] == "umbriel"
    assert env["XCURSOR_SIZE"] == "24"
    assert env["XCURSOR_THEME"] == "volantes_light_cursors"
    for key in (
        "WAYLAND_DISPLAY",
        "WAYLAND_SOCKET",
        "UMBRIEL_SOCKET",
        "DBUS_SESSION_BUS_ADDRESS",
        "DBUS_SESSION_BUS_PID",
        "XDG_DESKTOP_PORTAL_DIR",
        "LD_PRELOAD",
        "QT_QPA_PLATFORM",
        "QT_QPA_PLATFORMTHEME",
    ):
        assert key not in env
    assert env["PULSE_SERVER"] == parent["PULSE_SERVER"]
    assert env["PIPEWIRE_REMOTE"] == parent["PIPEWIRE_REMOTE"]
    assert env["UNRELATED_VALUE"] == parent["UNRELATED_VALUE"]
    assert parent["DISPLAY"] == ":42"
    assert parent["UMBRIEL_SOCKET"] == "/run/user/999/umbriel-wayland-0.sock"


def test_link_session_sockets_links_only_existing_allowed_host_sockets(umbriel_launch, tmp_path):
    host_runtime = tmp_path / "host-runtime"
    runtime = tmp_path / "nested-runtime"
    host_runtime.mkdir()
    runtime.mkdir()
    existing = ("pulse", "pipewire-0", "pipewire-0-manager", "ssh-agent")
    for name in (*existing, "wayland-0", "bus"):
        (host_runtime / name).touch()

    umbriel_launch.link_session_sockets(host_runtime, runtime)

    assert {path.name for path in runtime.iterdir()} == set(existing)
    for name in existing:
        linked = runtime / name
        assert linked.is_symlink()
        assert linked.resolve() == host_runtime / name
    assert not (runtime / "wayland-0").exists()
    assert not (runtime / "bus").exists()


def test_service_command_cleans_entire_desktop_without_importing_global_environment(umbriel_launch):
    args = SimpleNamespace(
        systemd_run="/usr/bin/systemd-run",
        dbus_run_session="/nix/dbus-run-session",
        umbriel="/nix/umbriel",
        config="/nix/frame-config.toml",
    )
    command = umbriel_launch.service_command(args, {"DISPLAY": ":0", "XDG_RUNTIME_DIR": "/private"})
    assert "--property=KillMode=control-group" in command
    assert "--property=TimeoutStopSec=10s" in command
    assert "--unit=frame-umbriel-desktop.service" in command
    assert "--setenv=DISPLAY=:0" in command
    assert "--setenv=XDG_RUNTIME_DIR=/private" in command
    assert "--property=UnsetEnvironment=" + " ".join(umbriel_launch.UNSET_ENVIRONMENT) in command
    assert "--session" not in command
    assert command[-6:] == [
        "--",
        "/nix/dbus-run-session",
        "--",
        "/nix/umbriel",
        "-c",
        "/nix/frame-config.toml",
    ]


@pytest.mark.parametrize("state", ["inactive", "failed"])
def test_stop_service_accepts_collected_or_inactive_unit(umbriel_launch, state):
    args = SimpleNamespace(systemctl="/usr/bin/systemctl")
    with patch.object(umbriel_launch.subprocess, "run", return_value=SimpleNamespace(stdout=state)):
        umbriel_launch.stop_service(args, {"XDG_RUNTIME_DIR": "/host"})


def test_stop_service_stops_active_unit_and_confirms_shutdown(umbriel_launch):
    args = SimpleNamespace(systemctl="/usr/bin/systemctl")
    stopped = []

    def run(argv, **kwargs):
        # Answer polls from the service state that results once stop has run.
        if "stop" in argv:
            stopped.append((argv, kwargs))
            return None
        return SimpleNamespace(stdout="inactive" if stopped else "active")

    with patch.object(umbriel_launch.subprocess, "run", side_effect=run):
        umbriel_launch.stop_service(args, {})

    assert [argv for argv, _ in stopped] == [
        ["/usr/bin/systemctl", "--user", "stop", umbriel_launch.UNIT]
    ]
    assert stopped[0][1]["check"] is True


def test_stop_service_rejects_unconfirmed_shutdown(umbriel_launch):
    args = SimpleNamespace(systemctl="/usr/bin/systemctl")
    with patch.object(umbriel_launch.subprocess, "run") as run:
        run.side_effect = [SimpleNamespace(stdout="active"), None, SimpleNamespace(stdout="active")]
        with pytest.raises(RuntimeError, match="did not stop"):
            umbriel_launch.stop_service(args, {})


@pytest.mark.parametrize("shutdown_fails", [False, True])
def test_main_confirms_shutdown_after_monitor_client_exits(
    umbriel_launch, tmp_path, shutdown_fails
):
    host = tmp_path / "host"
    host.mkdir()
    runtime = tmp_path / "private"
    runtime.mkdir()
    monitor = Mock()
    monitor.wait.return_value = -15

    def path_for(value):
        # The host runtime is the only fixed path; everything else stays real.
        return host if str(value).startswith("/run/user/") else Path(value)

    with (
        patch.object(
            sys,
            "argv",
            [
                "frame-umbriel",
                "--umbriel",
                "/umbriel",
                "--dbus-run-session",
                "/dbus",
                "--config",
                "/config",
            ],
        ),
        patch.object(umbriel_launch, "Path", side_effect=path_for),
        patch.object(umbriel_launch.tempfile, "mkdtemp", return_value=str(runtime)),
        patch.object(umbriel_launch.subprocess, "Popen", return_value=monitor),
        patch.object(umbriel_launch, "service_stopped", return_value=True),
        patch.object(umbriel_launch, "stop_service") as stop,
    ):
        if shutdown_fails:
            stop.side_effect = RuntimeError("shutdown failed")
            with pytest.raises(RuntimeError, match="shutdown failed"):
                umbriel_launch.main()
        else:
            with pytest.raises(SystemExit) as result:
                umbriel_launch.main()
            assert result.value.code == -15
    stop.assert_called_once()
    assert runtime.exists() is shutdown_fails
