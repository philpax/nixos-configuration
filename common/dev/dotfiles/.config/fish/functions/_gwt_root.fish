function _gwt_root --description 'Print the main worktree root, or fail'
    set -l root (git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
    or begin
        echo "Not in a git repository" >&2
        return 1
    end
    # .git dir of the main worktree; its parent is the main checkout
    dirname $root
end
