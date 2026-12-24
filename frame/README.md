# Steam Frame

Frame is an aarch64 machine running SteamOS with Nix and system-manager. [common/steamos](../common/steamos/README.md) covers setup, updates, and removal. The checkout needs its submodules initialised.

## Trackpad

The SteamOS kernel lacks the Magic Trackpad 2 Bluetooth drivers. The [userspace driver README](magic-trackpad-2-linux-userspace/README.md) covers pairing and the required BlueZ changes.

SteamVR converts touchpad input to wheel events before it reaches the nested desktop, so native gestures are unavailable.

## Nested desktops

KDE remains the standard Desktop Mode. `Niri Desktop` is a separate application, also available as `frame-niri`, that Steam can add as a non-Steam application. Both desktops hide the outer gamescope cursor only over their own windows. KDE also requires software cursor rendering in the headset.

Niri uses cached upstream packages rather than the workstation forks. It adapts the shared configuration for a nested session: Windows/Super remains the modifier, Fuzzel replaces Anyrun, and machine-specific outputs, workspaces, monitor controls, screen locking, and automatic suspend are omitted. SteamOS retains control of the hardware session. The shared bar and wallpaper remain enabled; no terminal opens automatically.

Niri runs with a private runtime directory and D-Bus session while sharing host audio and the SSH agent. Exiting it stops its applications. Screen sharing and portal integration remain unverified.
