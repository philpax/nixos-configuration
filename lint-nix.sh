#!/usr/bin/env nix-shell
#!nix-shell -i bash -p nixfmt deadnix statix
# Check the repository's Nix files, or correct them with --fix.
set -uo pipefail
cd "$(dirname "$0")" || exit

files() { git ls-files -z --cached --others --exclude-standard '*.nix' | while IFS= read -rd '' file; do [[ -f $file ]] && printf '%s\0' "$file"; done; }

case ${1-} in
--fix)
  # Each tool can expose work for the other: an emptied argument set becomes `_`.
  for _ in 1 2; do
    deadnix --edit . >/dev/null
    statix fix .
  done
  files | xargs -0 nixfmt
  ;;
"") ;;
*)
  echo "usage: $0 [--fix]" >&2
  exit 2
  ;;
esac

status=0
files | xargs -0 nixfmt --check || status=1
deadnix --fail . || status=1
statix check . || status=1
exit $status
