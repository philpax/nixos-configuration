# Steam Frame

Frame is an aarch64 machine running SteamOS with Nix and system-manager. [common/steamos](../common/steamos/README.md) covers setup, updates, and removal. The checkout needs its submodules initialised.

## Trackpad

The SteamOS kernel lacks the Magic Trackpad 2 Bluetooth drivers. The [userspace driver README](magic-trackpad-2-linux-userspace/README.md) covers pairing and the required BlueZ changes.

SteamVR converts touchpad input to wheel events before it reaches the nested desktop, so native gestures are unavailable.

## Nested desktops

KDE remains the standard Desktop Mode. `Umbriel Desktop` is a separate application, also available as `frame-umbriel`, that Steam can add as a non-Steam application. KDE hides the outer gamescope cursor over its own window, and requires software cursor rendering in the headset. Umbriel should do both by itself, which is unverified on the device.

Umbriel uses the shared desktop configuration, with Windows/Super as the modifier. Machine-specific outputs, screen locking, the night light, and automatic suspend are omitted, as SteamOS retains control of the hardware session. There are no prebuilt aarch64 packages for Umbriel and Noctalia, so the device compiles both when they are updated.

Umbriel runs with a private runtime directory and D-Bus session while sharing host audio and the SSH agent. Exiting it stops its applications. Screen sharing and portal integration remain unverified.
