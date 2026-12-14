# Moving a machine to the nested layers

In December 2026 the shared layers moved from `common-*/` to `common/*/`, and the AI parts of `common-all`, `common-dev`, and `common-ai` became `common/ai-inference` and `common/ai-use`. Links that point at the old paths dangle until the machine is synced. For this move, take each machine through these steps by hand rather than with `./deploy.sh`, which rebuilds straight after syncing.

1. Pull, then sync. Sync repoints the links it recorded, and removes the ones it recorded under `/etc/nixos` other than `configuration.nix`:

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

3. Rebuild. This stops before activating if the main user's uid is not the declared one; set `users.users.<name>.uid` for that machine if so.

4. Start new shells. Ones that were open keep the old layout's environment.

redline's secrets stay in `redline/secrets`. A checkout from before August 2026 has them in `nixos/redline/secrets`, and they must be moved before step 3.
