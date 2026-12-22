_:

# VR facial tracking packages from the nix-vrft flake
# (github.com/Naraenda/nix-vrft): Baballonia (eye/face tracking for social
# VR) and VRCFaceTracking (OSC bridge that feeds tracked data to VRChat).
#
# Match the flake's `baballonia-cuda` recipe: build against the exact nixpkgs
# revision the flake locks, with CUDA support enabled. The readme explicitly
# recommends that nixpkgs so the dotnet-based packages build against the same
# dependency set as upstream; others cause dotnet/nuget version mismatches.
let
  inherit ((import ../../lib/pins.nix).inputs) nix-vrft;

  # What the flake calls `pkgsCuda` (allowUnfree + cudaSupport). Baballonia's
  # onnxruntime is then built with CUDA, matching `nix run .#baballonia-cuda`.
  pkgsCuda = import nix-vrft.inputs.nixpkgs {
    system = "x86_64-linux";
    config = {
      allowUnfree = true;
      cudaSupport = true;
    };
  };

  baballonia = pkgsCuda.callPackage "${nix-vrft}/pkgs/baballonia" {
    # nix-vrft's mkPkg wires babble-trainer in as an explicit override so the
    # calibration trainer ships alongside Baballonia itself.
    babble-trainer = pkgsCuda.callPackage "${nix-vrft}/pkgs/babble-trainer" { };
  };

  vrcft = pkgsCuda.callPackage "${nix-vrft}/pkgs/vrcft" { };
in
{
  # The desktop apps are launched from the systemd user session; expose both.
  environment.systemPackages = [
    baballonia
    vrcft
  ];
}
