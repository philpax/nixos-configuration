{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:

buildGoModule rec {
  # Tracks HEAD of main rather than a tagged release; update the version and
  # vendorHash with the pin.
  pname = "ttt";
  version = "unstable-2026-12-05";

  src = (import ../../../lib/pins.nix).source { inherit fetchFromGitHub; } "ttt";

  vendorHash = "sha256-4kvYNiRLmrEOmTOdtXxJbKI8IElYlqwo/QOapI2HaHo=";
  subPackages = [ "cmd/ttt" ];
  env.CGO_ENABLED = "0";
  ldflags = [
    "-s"
    "-w"
    "-X main.version=${version}"
  ];

  meta = {
    description = "Terminal text editor with IDE features";
    homepage = "https://github.com/eugenioenko/ttt";
    license = lib.licenses.mit;
    mainProgram = "ttt";
    platforms = lib.platforms.linux;
  };
}
