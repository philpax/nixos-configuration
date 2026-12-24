function gwtc --argument-names name --description 'cd to .worktrees/<name>, or to the repo root if omitted'
    set -l root (_gwt_root); or return 1
    if test -z "$name"
        _gwt_cd $root
    else if test -d $root/.worktrees/$name
        _gwt_cd $root/.worktrees/$name
    else
        echo "No worktree at $root/.worktrees/$name" >&2
        return 1
    end
end

complete -c gwtc -f -n 'test (count (commandline -opc)) -eq 1' \
    -a '(__gwt_worktrees)' -d 'Worktree'
