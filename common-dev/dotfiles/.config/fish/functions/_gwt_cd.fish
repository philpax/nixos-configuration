function _gwt_cd --argument-names path
    cd $path; or return 1
    if test -f .envrc
        direnv allow; or return 1
    end
    return 0
end
