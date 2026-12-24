function __gwta_branches
    git for-each-ref --format='%(refname:short)' refs/heads refs/remotes 2>/dev/null \
        | string match -v '*/HEAD'
end
