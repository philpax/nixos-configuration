# Galaxy Note 8

lookback is a Samsung Galaxy Note 8 (SM-N950F) that runs NixOS from its internal storage. [nixos-note8](https://github.com/philpax/nixos-note8) has the hardware support and describes what works. The desktop is the one in `common/dev-desktop`, with a touch bar, an on-screen keyboard, and the S Pen.

## Setup

nixos-note8's template makes the first card and boot image. Then, on the phone:

```bash
git clone --recurse-submodules git@github.com:philpax/nixos-configuration.git ~/nixos-configuration
cd ~/nixos-configuration
sudo nix-channel --add "https://nixos.org/channels/nixos-$(cat nixos-version)" nixos
sudo nix-channel --update
echo '{ }' | sudo tee /etc/nixos/hardware-configuration.nix
./sync.sh lookback
```

Run `build.sh` as below, and then switch. The first system comes from a flake, so the first command needs the paths that later ones find by themselves:

```bash
sudo nixos-rebuild switch -I nixpkgs=/nix/var/nix/profiles/per-user/root/channels/nixos -I nixos-config=/etc/nixos/configuration.nix
```

The README of nixos-note8 describes how to move the system from the card to the internal storage, which is about ten times as fast.

Android apps run in Waydroid. Its images are not part of the system, so download them once:

```bash
sudo waydroid init
```

## Updates

`sync.sh` and `nixos-rebuild` run on the phone, as on the other machines. Another machine has to build some packages:

- **Kernel, firmware, boot image, the graphics driver for Waydroid, and the video decoders:** nixos-note8 builds them on x86_64. `nixos-rebuild` on the phone fails with "Required system: x86_64-linux" when it needs one that is not there yet.
- **Mesa and Ghostty:** both have patches, so they are in no cache.
- **Makima:** the build needs about 14 GB of memory, and the phone has 6 GB.
- **Other large packages:** the phone can compile them, but its CPU reaches 87 °C and the battery drains even on a USB port.

`lookback/build.sh` builds the first two on patlabor and copies them to the phone. The packages of Umbriel and Noctalia can come from their cache, which has aarch64 builds for the newest commits only. The arguments after `--` build more on patlabor:

```bash
lookback/build.sh philpax@lookback -- -A config.programs.umbriel.package -A config.programs.noctalia.package
```

The kernel, the device tree, and the initramfs are in the phone's `BOOT` partition rather than in the root filesystem. After a change to one of them, or to the kernel parameters, switch on the phone and then write the new boot image from patlabor over USB:

```bash
lookback/build.sh --flash
```

## Notes

- **Rollback:** there is no boot menu. If the desktop does not start, SSH works over WiFi and over USB, where the phone is `172.16.42.1`.
- **Suspend:** the phone suspends two minutes after the screen turns off, unless it charges, plays sound, or has an SSH connection. WiFi is off then, so SSH does not reach it. It wakes every 15 minutes for 30 to 45 seconds, so messages can arrive that much later. It uses about 111 mA on average, against 178 mA awake with the screen off. The power key wakes it. `systemctl --user stop auto-suspend` turns this off until the next restart.
- **Screen off:** the touchscreen and the pen are off along with the screen. The power key, the Bixby key, and the volume keys turn it on.
- **Lock screen:** off, because the on-screen keyboard cannot appear over it.
- **Greeter:** it needs a keyboard, so the first session after a boot starts without it.
- **Terminal:** Ghostty needs a patched Mesa and claims a newer OpenGL version than the driver has. `nixos/session.nix` sets that up. Alacritty works without it. A second patch gives Ghostty touch input: a tap clicks, a drag scrolls, press and hold and then drag selects, and press and hold alone is a right-click.
- **Pen:** its button is a right-click, which pastes in both terminals. Selecting text copies it.
- **Video:** Firefox and mpv decode in hardware. Firefox does not offer VP9 to streaming sites, so that they send H.264, which the hardware can decode there. `media.mediasource.vp9.enabled` in `about:config` changes that. VLC decodes in software.
- **Windows:** the third button of the bottom bar opens the edit mode. Tap one window to move, resize, or split it, or two to swap or stack them.
- **Touchpad:** the pointer button of the bottom bar opens it in the place of the keyboard. `packages/touchpad.c` lists the gestures.
- **Rotation:** a tap on the clock opens the control center. The rotation tile there shows the four positions of the phone, with a mark at its top, and a tap on one turns the screen. The phone starts upright.
- **Waydroid:** `waydroid show-full-ui` opens Android in a window. After an update of its images, restart `waydroid-container`: Android gets the patched graphics driver only if both have the same version of Mesa, and draws large text as blocks without it. 32-bit apps always have the driver without the patch.
- **Paseo** is off to save the battery.
- **Syncthing** is off. To enable it, add the phone's device ID and folders to `common/all/services/syncthing/topology.nix`, and set `philpax.syncthing.device`.
