function gwti --description 'Initialise .worktrees/ (gitignored) in the current repo'
    set -l root (_gwt_root); or return 1
    mkdir -p $root/.worktrees
    echo '*' >$root/.worktrees/.gitignore
    echo "Initialised $root/.worktrees"
end
