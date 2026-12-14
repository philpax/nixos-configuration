# Everything a machine needs to describe what it serves:
#   ai = import ../../common/ai-inference/lib { inherit pkgs; };
{ pkgs }:
import ./models.nix { inherit (pkgs) lib; }
// import ./images.nix { inherit pkgs; }
// {
  ninferAll = import ./ninfer-all.nix { inherit pkgs; };
}
