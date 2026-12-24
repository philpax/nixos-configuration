# The GU405AR firmware keeps the GPU at a low power limit on Linux until the
# ASUS WMI power attributes are written, and NVIDIA 620.73.04's open module
# fails to read the SBIOS platform power mode on this generation. Patch both,
# and re-apply the Manual-mode TGP/boost limits at boot.
{ pkgs, ... }:

{
  # 620.73.04 asserts when the PPMD/TGPU sensors are intermittently unavailable
  # and never sends the platform power-mode notification to nvidia-powerd.
  philpax.nvidia.extraOpenPatches = [ ./nvidia-prh-ppmd.patch ];

  # Kernel 7.3.8's asus-armoury table has no GU405AR entry, so its firmware
  # attributes are hidden. Add the limits from the ASUS GU405AR spec: 80 W base
  # TGP + up to 30 W extra TGP (110 W sustained), plus 20 W Dynamic Boost (130 W
  # total in Manual mode). Battery keeps only the temperature target.
  boot.kernelPatches = [
    {
      name = "asus-armoury-gu405ar";
      patch = ./asus-armoury-gu405ar.patch;
    }
  ];

  systemd.services.asus-gpu-power-limit = {
    description = "Apply the ASUS GU405AR Manual-mode dGPU power limits";
    wantedBy = [ "multi-user.target" ];
    after = [ "asusd.service" ];
    path = [
      pkgs.coreutils
      pkgs.systemd
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      attr=/sys/class/firmware-attributes/asus-armoury/attributes
      i=0
      while [ ! -e "$attr/nv_tgp/current_value" ] && [ "$i" -lt 100 ]; do
        sleep 0.2
        i=$((i + 1))
      done
      if [ ! -e "$attr/nv_tgp/current_value" ]; then
        echo "asus-armoury GPU power attributes unavailable; skipping" >&2
        exit 0
      fi
      echo 30 > "$attr/nv_tgp/current_value"
      echo 20 > "$attr/nv_dynamic_boost/current_value"
      echo 87 > "$attr/nv_temp_target/current_value"
      # Let nvidia-powerd re-query the new budget. It may not be active while
      # the dGPU is in Integrated mode; supergfxd starts it for Hybrid.
      systemctl try-restart nvidia-powerd.service || true
    '';
  };
}
