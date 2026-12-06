# Per-user configuration for ai-bwrap.
#
# Copy to ~/.config/ai-sandbox/config.sh (or $XDG_CONFIG_HOME/ai-sandbox/).
# ai-bwrap sources it on the HOST, before the jail starts. It is never read
# from a project directory.
#
# AI_SANDBOX_BWRAP_ARGS holds extra bwrap arguments. They are inserted after
# the system binds and before the project bind: you can hide something under
# /usr, and the project stays writable even under a read-only parent. You can
# only add to the default whitelist, not remove from it.
#
# The project's ./.env is only parsed, never run, and its variables are given
# to the jail before these arguments: a --setenv or --unsetenv here wins over
# ./.env.
#
# If this file ends with a non-zero status or has a syntax error, ai-bwrap
# refuses to start rather than open a jail without your settings.

AI_SANDBOX_BWRAP_ARGS=(
    # A sibling directory the agent may read:
    # --ro-bind-try "$HOME/code/shared-lib" "$HOME/code/shared-lib"

    # A tool directory the agent may write to (here the default GOPATH):
    # --bind-try "$HOME/go" "$HOME/go"

    # Hide a host directory behind an empty one:
    # --tmpfs /usr/local/secret

    # Set an environment variable inside the jail:
    # --setenv EDITOR vi
)

# Directories whose mise config files are trusted inside the jail, colon
# separated. The current project is always added.
# MISE_TRUSTED_CONFIG_PATHS="$HOME/code"
