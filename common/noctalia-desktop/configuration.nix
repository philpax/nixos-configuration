# The Noctalia desktop, as an alternative to common/dev-desktop: the Umbriel compositor, the Noctalia
# shell, the Luciole file manager, and the Noctalia greeter. It shares the parts of dev-desktop that
# do not depend on the session.
{ _class, ... }:
{
  imports = import ../../lib/modules.nix _class ./. ++ [ ../dev-desktop/base/applications.nix ];
}
