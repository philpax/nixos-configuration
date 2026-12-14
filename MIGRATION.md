# Moving a machine to the nested layers

In December 2026 the shared layers moved from `common-*/` to `common/*/`, and the AI parts of `common-all`, `common-dev`, and `common-ai` became `common/ai-inference` and `common/ai-use`. Links that point at the old paths dangle until the machine is synced.

1. On each NixOS machine, delete root's nixpkgs config link before pulling:

   ```bash
   sudo rm -f /root/.config/nixpkgs/config.nix
   ```

   `sudo nixos-rebuild` evaluates as root, and nixpkgs reads that path whenever a flake or module imports nixpkgs without a `config`. If it is a link into the old layout, evaluation fails on every machine except jinroh. No machine needs the file. Frame rebuilds as its own user, whose link sync repoints.

2. Deploy with `./deploy.sh <machine>`, or pull, sync, and rebuild on the machine. Sync repoints the links it recorded, and removes the ones it recorded under `/etc/nixos` other than `configuration.nix`. The rebuild stops before activating if the main user's uid is not the declared one; set `users.users.<name>.uid` for that machine if so.

3. Start new shells. Ones that were open keep the old layout's environment.

4. Delete links that sync never recorded. They are left over from older layouts and nothing reads them:

   ```bash
   sudo find /root /etc /home -xtype l -lname '*nixos-configuration*' -print -delete
   ```

redline's secrets stay in `redline/secrets`. A checkout from before August 2026 has them in `nixos/redline/secrets`, and they must be moved before rebuilding.
