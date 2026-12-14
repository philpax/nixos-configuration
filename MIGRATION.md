# Moving a machine to the nested layers

In December 2026 the shared layers moved from `common-*/` to `common/*/`, and the AI parts of `common-all`, `common-dev`, and `common-ai` became `common/ai-inference` and `common/ai-use`. Links that point at the old paths dangle until the machine is synced. This also applies to machines last synced before an older layout.

1. Pull, then sync. Sync repoints the links it owns, and removes the links under `/etc/nixos` other than `configuration.nix`:

   ```bash
   git pull --ff-only
   ./sync.sh <machine>
   ```

2. Repoint or remove links that sync does not own. Most belong to root:

   ```bash
   sudo find /root /etc /home -xtype l -lname '*nixos-configuration*'
   ```

   On mindgame, `/root/.config/nixpkgs/config.nix` must be fixed before rebuilding. nixpkgs reads that path when a module imports another nixpkgs without a `config`, and evaluation fails if the link dangles:

   ```bash
   sudo ln -sfn ~/nixos-configuration/common/all/dotfiles/.config/nixpkgs/config.nix /root/.config/nixpkgs/config.nix
   ```

3. Rebuild.

Run step 2 before `./deploy.sh`, which rebuilds straight after syncing.
