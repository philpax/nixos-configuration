#!/usr/bin/env bash
# Build what the phone cannot, or should not, and copy it there: the kernel, the firmware, the boot
# image, the graphics driver for Waydroid, and the video decoders, which are built on x86_64, and Mesa
# and Ghostty. Run this on an x86_64 machine that can emulate aarch64, such as patlabor, before
# `nixos-rebuild` on the phone.
#
# Usage: lookback/build.sh [--flash] [user@host] [-- nix-instantiate arguments]
#
#   lookback/build.sh -- -A config.programs.umbriel.package    also build Umbriel here
#   lookback/build.sh --flash                                  write the boot image, over USB
set -euo pipefail

flash=
if [[ ${1-} == --flash ]]; then
  flash=1
  shift
fi
host=lookback
if [[ $# -gt 0 && $1 != -- ]]; then
  host=$1
  shift
fi
[[ ${1-} == -- ]] && shift

# The phone evaluates, so that the results are the ones that its nixos-rebuild looks for. Its first
# system is built from a flake and does not have these paths in NIX_PATH.
echo "evaluating on $host"
mapfile -t drvs < <(ssh "$host" nix-instantiate "'<nixpkgs/nixos>'" \
  -I nixpkgs=/nix/var/nix/profiles/per-user/root/channels/nixos -I nixos-config=/etc/nixos/configuration.nix \
  -A config.system.build.bootImage -A config.system.modulesTree -A config.hardware.firmware \
  -A config.hardware.graphics.package -A config.system.build.kernel \
  -A config.system.build.waydroidMesa -A config.system.build.ffmpegDecoder -A pkgs.ghostty.unwrapped \
  "${@@Q}" | sed 's/!.*//')
[[ ${#drvs[@]} -ge 8 ]] || { echo "error: the evaluation failed" >&2; exit 1; }

nix copy --derivation --from "ssh-ng://$host" "${drvs[@]}"
nix build --no-link --print-build-logs "${drvs[@]/%/^*}"
image=$(nix-store --query --outputs "${drvs[0]}")

if [[ -z $flash ]]; then
  # The headers of the kernel are large, and nothing on the phone uses them.
  mapfile -t outputs < <(nix-store --query --outputs "${drvs[@]:1}" | grep -v -- '-dev$')
  nix copy --no-check-sigs --to "ssh-ng://$host" "${outputs[@]}"
  exit
fi

# The kernel loads its modules from the system, so that has to be there first.
modules=$(nix-store --query --outputs "${drvs[1]}")
installed=$(ssh "$host" readlink -f /nix/var/nix/profiles/system/kernel-modules)
if [[ $installed != "$modules" ]]; then
  echo "error: run nixos-rebuild on the phone first; its system has another kernel" >&2
  exit 1
fi

ssh -t "$host" sudo systemctl reboot --reboot-argument=download || true
echo "waiting for download mode on USB"
until lsusb -d 04e8:685d >/dev/null; do sleep 1; done
nix shell nixpkgs#heimdall -c heimdall flash --BOOT "$image"
