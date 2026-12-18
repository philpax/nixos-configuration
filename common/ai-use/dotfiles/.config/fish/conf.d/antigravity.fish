# Work account. --gemini_dir moves the config, but every config directory shares one
# keyring entry, so the token must also be kept in a file there. Needs agy 1.6.0 or later.
alias agyw 'AGY_CLI_FORCE_FILE_TOKEN_STORAGE=true agy --gemini_dir=$HOME/.gemini-work'
