function gwtp --description 'Prune worktree metadata for directories that are gone'
    git worktree prune -v $argv
end
