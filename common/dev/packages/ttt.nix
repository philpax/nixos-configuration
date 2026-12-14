{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:

buildGoModule rec {
  # Tracks HEAD of main rather than a tagged release; bump rev and both hashes
  # to the current commit when updating.
  pname = "ttt";
  version = "unstable-2026-12-05";

  src = fetchFromGitHub {
    owner = "eugenioenko";
    repo = "ttt";
    rev = "e3d901ad1728fc94d67b4c0bbb09a98471a26972";
    hash = "sha256-rTrrtYz5y8P9uMHHqkwEOJXLDeyuaqjPbNz0qP+ftrM=";
  };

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
