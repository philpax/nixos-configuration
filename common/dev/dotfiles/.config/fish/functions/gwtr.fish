function gwtr --argument-names name --description 'Remove the worktree at .worktrees/<name>'
    if test -z "$name"
        echo "Usage: gwtr <name> [git worktree remove options]" >&2
        return 1
    end
    set -l root (_gwt_root); or return 1
    set -l path $root/.worktrees/$name
    # Can't remove the worktree we're standing in
    string match -q "$path*" (pwd -P); and cd $root
    git worktree remove $path $argv[2..]
end

complete -c gwtr -f -n 'test (count (commandline -opc)) -eq 1' \
    -a '(__gwt_worktrees)' -d 'Worktree'
