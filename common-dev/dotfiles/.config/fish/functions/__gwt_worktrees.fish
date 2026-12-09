function __gwt_worktrees
    git worktree list --porcelain 2>/dev/null \
        | string match -r '^worktree .*/\.worktrees/[^/]+$' \
        | string replace -r '^worktree .*/' ''
end
