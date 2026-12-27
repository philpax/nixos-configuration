# Battery-first power policy for the Zephyrus G14.
#
# The machine idles at ~21.8 W with the dGPU awake and power-profiles-daemon
# left on `performance`. Switching the profile alone measured 18.2 W, and the
# dGPU was drawing a further 5.9 W of that, so this should land near 12 W —
# the second figure is arithmetic, not yet measured. Two things were doing the
# damage:
#
#   * power-profiles-daemon has no AC/battery logic of its own — GNOME and KDE
#     drive it and Umbriel has no equivalent — so it sat on whatever profile it was
#     last given, holding EPP=performance across all 16 cores. `ac-power-profile`
#     below follows the adapter instead.
#   * The RTX 5070 Ti drew ~5.9 W at P8 around the clock. `powerManagement.
#     finegrained` is armed (the driver reports DynamicPowerManagement: 2) but
#     can never engage while a compositor holds a GL context on it, as niri did
#     for as long as the session lived. Umbriel is told to ignore it, in
#     ../dotfiles/.config/umbriel/machine.toml. supergfxd takes
#     the card off the PCI bus entirely, which is 0 W rather than a better idle.
{ pkgs, lib, ... }:

let
  # Both the barrel jack (ACAD) and the two USB-C PD sources can power the
  # machine, and only one of them reads online at a time, so test all of them.
  # NixOS runs unit scripts under `set -e`, so this has to be a real `if` — a
  # `[ ... ] && on=1` exits the script on the first supply that reads 0, which
  # on battery is every one of them.
  onAc = ''
    on=0
    for p in /sys/class/power_supply/*/online; do
      if [ "$(cat "$p" 2>/dev/null)" = 1 ]; then on=1; fi
    done
  '';

  gfx = pkgs.writeShellScriptBin "gfx" ''
    set -eu
    PATH=${
      lib.makeBinPath [
        pkgs.supergfxctl
        pkgs.power-profiles-daemon
        pkgs.coreutils
        pkgs.lsof
      ]
    }:$PATH

    dgpu=/sys/bus/pci/devices/0000:01:00.0

    # supergfxd answers D-Bus from the same thread that runs mode changes, so a
    # removal wedged on a held card leaves every later call hanging for good.
    # Bound them all and say what that means instead.
    sgfx() {
      timeout 5 supergfxctl "$@" 2>/dev/null ||
        echo "unknown (supergfxd not answering; reboot to clear it)"
    }

    # Processes with the dGPU open. A program can open /dev/nvidia0 and
    # /dev/nvidiactl through EGL as well as the card's DRM nodes, and keep them
    # until it exits, so any of these pins the driver. lsof only sees our own processes
    # unprivileged, which covers the session.
    holders() {
      nodes=""
      for n in /dev/nvidia[0-9]* /dev/nvidiactl; do
        if [ -e "$n" ]; then nodes="$nodes $n"; fi
      done
      for d in "$dgpu"/drm/*; do
        if [ -e "$d" ]; then nodes="$nodes /dev/dri/''${d##*/}"; fi
      done
      [ -n "$nodes" ] || return 0
      for pid in $(lsof -t -w $nodes 2>/dev/null | sort -u); do
        echo "$(cat /proc/"$pid"/comm 2>/dev/null) ($pid)"
      done
    }

    case "''${1:-status}" in
      perf|on|hybrid)
        supergfxctl --mode Hybrid
        powerprofilesctl set performance
        ;;
      battery|off|integrated)
        powerprofilesctl set balanced
        held=$(holders)
        if [ -e "$dgpu" ] && [ -n "$held" ]; then
          # Asking supergfxd to switch now gets the card half removed: the
          # driver unbinds from under the holder, rmmod fails, and the daemon
          # blocks in the PCI removal until the holder exits, answering nothing
          # meanwhile. supergfxd-boot-integrated pins Integrated on every boot,
          # so a reboot is the switch; leave the daemon alone until then.
          echo "dGPU held by: $(echo $held)" >&2
          echo "not switching live; reboot to drop the dGPU (boot is always Integrated)." >&2
          exit 1
        fi
        supergfxctl --mode Integrated
        ;;
      status)
        echo "graphics: $(sgfx --get)"
        echo "profile:  $(powerprofilesctl get)"
        if [ -e "$dgpu" ]; then
          held=$(holders)
          [ -z "$held" ] || echo "dGPU held by: $(echo $held)"
        fi
        # current_now is the charge current while plugged in, not consumption,
        # so a draw figure is only meaningful while discharging.
        if [ "$(cat /sys/class/power_supply/BAT1/status 2>/dev/null)" = Discharging ]; then
          ${pkgs.gawk}/bin/awk \
            -v v="$(cat /sys/class/power_supply/BAT1/voltage_now)" \
            -v c="$(cat /sys/class/power_supply/BAT1/current_now)" \
            'BEGIN { printf "draw:     %.1f W\n", v / 1e6 * c / 1e6 }'
        fi
        ;;
      *)
        echo "usage: gfx [perf|battery|status]" >&2
        exit 2
        ;;
    esac

    # supergfxd reports a switch it cannot finish yet as a pending action
    # rather than failing, so surface it instead of leaving it silently queued.
    pend=$(sgfx --pend-action)
    [ -z "$pend" ] || [ "$pend" = "None" ] || echo "pending: $pend"
  '';
in
{
  # Driven by ac-power-profile below; nothing else in the session sets it.
  services.power-profiles-daemon.enable = true;

  # services.supergfxd.settings is deliberately unset: the daemon rewrites
  # /etc/supergfxd.conf whenever the mode changes, and the NixOS option would
  # symlink that path into the store read-only. supergfxd-boot-integrated
  # patches the file in place instead.
  services.supergfxd.enable = true;

  # Never restart supergfxd on a switch. The new daemon comes up, re-runs
  # supergfxd-boot-integrated, and tries to take a card the session still holds off
  # the bus; the nvidia unbind then spins in the kernel waiting for the usage
  # count to drop, and a task stuck there cannot be frozen, so every suspend
  # after it fails with EBUSY. An unattended autoUpgrade did exactly this. Mode
  # changes are boot-time anyway, so the new units take over on the next boot.
  systemd.services.supergfxd.restartIfChanged = false;

  # The nixpkgs module gives the unit kmod and pciutils only, so supergfxd logs
  # "The lsof util is missing from your system" and cannot identify processes
  # holding the card when it tries to take it off the bus.
  systemd.services.supergfxd.path = [ pkgs.lsof ];

  # The mode has to be right *before* supergfxd starts, not after. Asking the
  # running daemon to switch is what the first version did, and it fails: with
  # no mode configured supergfxd starts in Hybrid, modprobes the nvidia stack
  # and hands card1 to the compositor, so the switch to Integrated then needs a logout and
  # times out. Pinning the config first means the daemon comes up integrated
  # having never loaded the driver at all.
  #
  # no_logind drops supergfxd's logout gate. It gates every mode change while a
  # graphical session exists, without distinguishing adding the card from
  # removing it, so turning the dGPU on — which only adds a PCI device and loads
  # the driver — otherwise costs a logout for no reason. Turning it back off is
  # the direction that genuinely wants the session gone, since a program may hold card1;
  # reboot for that rather than trusting gfx battery to unpick it live.
  #
  # Only these three keys are rewritten, so anything else the daemon persists
  # survives; the fallback is only for a machine that has never run it.
  systemd.services.supergfxd-boot-integrated = {
    description = "Pin supergfxd to Integrated before it starts";
    before = [ "supergfxd.service" ];
    wantedBy = [ "supergfxd.service" ];
    restartIfChanged = false;
    serviceConfig.Type = "oneshot";
    script = ''
      conf=/etc/supergfxd.conf
      if [ -s "$conf" ]; then
        ${pkgs.jq}/bin/jq '.mode = "Integrated" | .hotplug_type = "Asus" | .no_logind = true' "$conf" > "$conf.new"
        mv "$conf.new" "$conf"
      else
        cat > "$conf" <<'JSON'
      {
        "mode": "Integrated",
        "vfio_enable": false,
        "vfio_save": false,
        "always_reboot": false,
        "no_logind": true,
        "logout_timeout_s": 180,
        "hotplug_type": "Asus"
      }
      JSON
      fi
    '';
  };

  # hotplug_type Asus routes the power cut through the dgpu_disable WMI rather
  # than a bare PCI remove, which is what actually takes the card off the rail.
  # supergfxd checks for the driver at startup and only waits two seconds for
  # it, so make sure it is there by then.
  boot.kernelModules = [ "asus_nb_wmi" ];

  # Deliberately not ordered after power-profiles-daemon: that closes a cycle
  # through multi-user.target and systemd resolves it by dropping this job from
  # the boot transaction altogether, which is how the first version silently
  # never ran. Nothing is lost by omitting it, because powerprofilesctl talks to
  # a D-Bus activatable service and will start the daemon on demand.
  systemd.services.ac-power-profile = {
    description = "Follow the AC adapter with a power-profiles-daemon profile";
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    # balanced rather than power-saver on battery: power-saver measured only
    # 0.6 W better and gives up noticeably more responsiveness for it.
    script = ''
      ${onAc}
      if [ "$on" = 1 ]; then
        ${pkgs.power-profiles-daemon}/bin/powerprofilesctl set performance
      else
        ${pkgs.power-profiles-daemon}/bin/powerprofilesctl set balanced
      fi
    '';
  };

  # dynamicBoost only means anything in Hybrid, but the nvidia module wants
  # nvidia-powerd at multi-user.target, so in Integrated mode it starts with no
  # GPU to talk to, fails with "Allocate Root client failed", and takes the exit
  # status of the whole nixos-rebuild with it. supergfxd starts and stops the
  # daemon along with the mode, so the boot-time want is redundant; the
  # condition makes it skip rather than fail if anything else asks for it while
  # the card is off the bus.
  #
  # The dynamicBoost udev rule also starts it on the power_supply events udev
  # replays at boot, which can land while supergfxd is still unloading the
  # driver and pin the module. Waiting on dgpu-settled first means the path
  # condition sees no card by the time it is evaluated.
  systemd.services.nvidia-powerd = {
    wantedBy = lib.mkForce [ ];
    wants = [ "dgpu-settled.service" ];
    after = [ "dgpu-settled.service" ];
    unitConfig.ConditionPathExists = "/sys/bus/pci/devices/0000:01:00.0";
  };

  # The CDI generator opens /dev/nvidia0 at boot, racing supergfxd's rmmod
  # pass. When it loses, it crashes with the device open, and its close
  # deadlocks the driver: the adapter shutdown holds the RM lock while flushing
  # the kacpi_notify queue, whose nvidia handlers wait on that same lock.
  # supergfxd's unbind then hangs behind it, and the next suspend never got past
  # the freeze. Wait for the card to be gone and skip; a condition skip still
  # satisfies the Requires from docker and podman. After gfx perf, restart this
  # unit by hand to get a spec.
  systemd.services.nvidia-container-toolkit-cdi-generator = {
    wants = [ "dgpu-settled.service" ];
    after = [ "dgpu-settled.service" ];
    unitConfig.ConditionPathExists = "/sys/bus/pci/devices/0000:01:00.0";
  };

  # supergfxd claims its bus name before the rmmod pass, so `After=` on it is
  # not enough; wait for the module and the card to actually be gone. The SDDM
  # greeter can otherwise open card1 in that window and pin the driver.
  systemd.services.dgpu-settled = {
    description = "Wait for supergfxd to finish taking the dGPU off the bus";
    wants = [ "supergfxd.service" ];
    after = [ "supergfxd.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      mode=$(${pkgs.jq}/bin/jq -r .mode /etc/supergfxd.conf 2>/dev/null || echo Integrated)
      [ "$mode" = Integrated ] || exit 0
      for _ in $(seq 60); do
        if ! grep -q '^nvidia ' /proc/modules && [ ! -e /sys/bus/pci/devices/0000:01:00.0 ]; then
          exit 0
        fi
        sleep 0.5
      done
      echo "dGPU still present after 30 s; continuing anyway" >&2
    '';
  };
  systemd.services.display-manager = {
    wants = [ "dgpu-settled.service" ];
    after = [ "dgpu-settled.service" ];
  };

  services.udev.extraRules = ''
    SUBSYSTEM=="power_supply", ATTR{online}=="?*", TAG+="systemd", ENV{SYSTEMD_WANTS}+="ac-power-profile.service"
  '';

  # The root ports and the NVMe link sit in L0 by default, which costs a little
  # over a watt at idle. Revert this first if the machine starts misbehaving
  # after resume — ASPM is the usual suspect for that class of fault.
  boot.kernelParams = [ "pcie_aspm.policy=powersave" ];

  environment.systemPackages = [ gfx ];
}
