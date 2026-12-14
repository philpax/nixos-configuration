# Syncthing device IDs and folder membership. Machines opt in with
# philpax.syncthing.device (../syncthing.nix).
{
  devices = {
    redline = "MHZ62PM-H2JVD52-Z73DOWH-WSSOQKI-CYGJSMR-QVSKHGB-DHCTCU2-LKURZAU";
    paprika = "6AJNFQE-DCDVHBD-UVPZINA-5HGY655-VGVCG2H-X7D7EL6-IEWWMIZ-F2LJSAQ";
    patlabor = "WHCBAD4-M5576SY-4FN5OES-BMZBIZ7-N5BVMGX-FUD3QRM-NSOEHAH-OQY5ZA5";
    mindgame-nixos = "WR5TFWE-WWAFQ5H-I6RW6BD-UBBJRH3-LIOK4YC-B74DSU6-DKV75EF-JG3YRAB";
    mindgame-windows = "6TUTJSN-X6S2MSP-2WPFOT2-4LT33IM-NPMZGMT-W7KXKCY-NBLNC4B-HPUIPAE";
    iphone = "CTLWMSO-UZTMF6D-DKMOSXI-4DST6YP-W2GN3YW-Y5AV4UD-LUXBIBV-WBJXXQ6";
    aynthor = "ANRYBLG-F2D6L6L-RCMFYAZ-TP5CX4G-3VMZ2E3-O6SIO2B-4JYMOLJ-7ZKYXQS";
    frame = "RUA2WKC-IHROCOL-W2AYYXX-A5Z7O3A-NPCGM5O-NZY53FV-XKVB5OC-T4XIVA6";
  };

  folders = {
    Main = [
      "redline"
      "paprika"
      "patlabor"
      "mindgame-nixos"
      "mindgame-windows"
      "iphone"
      "frame"
    ];
  };
}
