# Keep the session awake while an OpenXR runtime is running. Nothing touches the mouse or keyboard in
# VR, and locking the session takes the headset's display away from the runtime. Noctalia's idle
# timers respect logind's inhibitors.
{ pkgs, ... }:
let
  runtimes = [
    "monado.service"
    "wivrn.service"
  ];
in
{
  systemd.user.services.vr-stay-awake = {
    description = "Keep the session awake during VR";
    wantedBy = runtimes;
    partOf = runtimes;
    serviceConfig.ExecStart = "${pkgs.systemd}/bin/systemd-inhibit --what=idle --who=VR --why='The headset is in use' ${pkgs.coreutils}/bin/sleep infinity";
  };
}
