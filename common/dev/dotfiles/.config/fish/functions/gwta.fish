function gwta --argument-names name ref --description 'Create or enter .worktrees/<name>, optionally starting a new branch at <ref>'
    if test -z "$name"
        echo "Usage: gwta <name> [ref]" >&2
        return 1
    end
    set -l root (_gwt_root); or return 1
    set -l path $root/.worktrees/$name
    set -l action
    if test -d $path
        if test -n "$ref"
            echo "Warning: worktree '$name' already exists; ignoring starting ref '$ref'." >&2
        end
        set action "Using existing worktree; no branch or worktree created."
    else
        if git show-ref --verify --quiet refs/heads/$name
            if test -n "$ref"
                echo "Warning: branch '$name' already exists; ignoring starting ref '$ref'." >&2
            end
            test -d $root/.worktrees; or gwti; or return 1
            git worktree add $path $name; or return 1
            set action "Created worktree for existing branch '$name'; no branch created."
        else
            if test -z "$ref"
                set ref $name
                if not git rev-parse --verify --quiet --end-of-options "$ref^{commit}" >/dev/null
                    set ref HEAD
                    echo "No starting ref supplied and '$name' does not resolve to a commit; using HEAD."
                end
            end
            set -l start_commit (git rev-parse --verify --quiet --end-of-options "$ref^{commit}")
            or begin
                echo "Error: starting ref '$ref' does not resolve to a commit; no branch or worktree created." >&2
                return 1
            end
            test -d $root/.worktrees; or gwti; or return 1
            git worktree add -b $name $path $ref; or return 1
            set action "Created branch '$name' from '$ref' ($start_commit) and created worktree."
        end
    end
    echo $action
    _gwt_cd $path; or return 1
    set -l branch (git symbolic-ref --quiet HEAD | string replace -r '^refs/heads/' '')
    or set branch '(detached HEAD)'
    set -l commit (git rev-parse --short HEAD); or return 1
    echo "Directory: $PWD"
    echo "Branch: $branch ($commit)"
end

complete -c gwta -f -n 'test (count (commandline -opc)) -eq 1' \
    -a '(__gwta_branches)' -d 'Branch / worktree name'
complete -c gwta -f -n 'test (count (commandline -opc)) -eq 2' \
    -a '(__gwta_branches)' -d 'Starting branch'
