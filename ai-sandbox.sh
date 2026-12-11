# The body runs in a subshell ( … ) so that nothing it sets stays behind in the
# calling shell: neither what the user's config.sh defines or exports, nor the
# positional parameters rewritten for roborev.
function ai-bwrap { (
    local subcommand="${1:-}"

    if [ -z "$subcommand" ]; then
        echo "Usage: ai-bwrap <command> [args…]" >&2
        return 2
    fi

    # Refuse to launch from $HOME or any ancestor of it: --bind "$(pwd)" would
    # hand the jail the very tree the whitelist exists to hide, and bwrap then
    # dies mounting whitelist entries onto symlinks such as ~/.nix-profile/bin.
    case "$HOME/" in
        "${PWD%/}/"*)
            echo "ai-bwrap: refusing to run from $PWD: it contains your home directory, so the jail would expose it read-write. cd into a project directory first." >&2
            return 1
            ;;
    esac

    # Resolve the directory this script lives in (follows the ~/.ai-sandbox
    # symlink) so we can bind repo-local dotfiles like .bashrc into the jail,
    # independent of the current project directory.
    local AI_SANDBOX_DIR
    AI_SANDBOX_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

    # The project's ./.env belongs to the project, so it is never sourced: it
    # is read as inert KEY=VALUE lines (no expansion, no command runs) and the
    # values go only to the process inside the jail, never to this shell or to
    # bwrap's own environment. Nothing in it can move, drop or add a bind.
    # ponytail: no backslash escapes and no multi-line values; add them if a
    # real .env needs them.
    local env_args=() line key value n=0
    local -r re_line='^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$'
    local -r re_dq='^"([^"]*)"[[:space:]]*(#.*)?$' re_sq="^'([^']*)'[[:space:]]*(#.*)?\$"
    # A .env that is a symlink to a file outside the project would carry that
    # file's contents, which the jail cannot otherwise see, into the jail.
    local env_file=""
    if [ -f "$(pwd)/.env" ]; then
        env_file="$(realpath -e -- "$(pwd -P)/.env" 2>/dev/null)"
        if [[ "$env_file" != "$(pwd -P)"/* ]]; then
            echo "ai-bwrap: ignoring .env: it is a symlink to a file outside the project." >&2
            env_file=""
        fi
    fi
    if [ -n "$env_file" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            n=$((n + 1))
            line="${line%$'\r'}"
            [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
            if [[ "$line" =~ $re_line ]]; then
                key="${BASH_REMATCH[2]}" value="${BASH_REMATCH[3]}"
                if [[ "$value" =~ $re_dq || "$value" =~ $re_sq ]]; then
                    value="${BASH_REMATCH[1]}"
                else
                    value="${value%%[[:space:]]#*}"           # trailing comment
                    value="${value%"${value##*[![:space:]]}"}" # trailing blanks
                fi
                # Variables that decide which code runs when a program starts
                # would let the repository run its own code inside the jail at
                # launch, before any prompt, next to the credentials bound
                # there: loader and shell startup, prompts (expanded by bash),
                # and where the wrapped tools look for their own config.
                # ponytail: a denylist of the direct ones, not every tool's
                # knob (PYTHONPATH, GIT_*, …); extend as needed.
                case "$key" in
                    LD_* | GCONV_PATH | PATH | HOME | XDG_* | CLAUDE_CONFIG_DIR | BASH_ENV | ENV | IFS | SHELLOPTS | BASHOPTS | PROMPT_COMMAND | PS[0-4] | NODE_OPTIONS)
                        echo "ai-bwrap: ignoring $key from .env (line $n): it changes how programs start inside the jail." >&2
                        continue
                        ;;
                esac
                env_args+=(--setenv "$key" "$value")
            else
                echo "ai-bwrap: ignoring .env line $n: not KEY=VALUE (the file is not run as a script)." >&2
            fi
        done <"$env_file"
    fi

    # Per-user config, never read from the project. It may fill
    # AI_SANDBOX_BWRAP_ARGS with extra bwrap arguments and set
    # MISE_TRUSTED_CONFIG_PATHS; see config.example.sh.
    local AI_SANDBOX_BWRAP_ARGS=()
    local config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/ai-sandbox"
    # A dangling symlink (dotfiles not mounted) is a broken config, not an
    # absent one, for the directory as for the file.
    if [ -L "$config_dir" ] && [ ! -e "$config_dir" ]; then
        echo "ai-bwrap: $config_dir is a broken symlink, not starting the jail." >&2
        return 1
    fi
    if [ -e "$config_dir/config.sh" ] || [ -L "$config_dir/config.sh" ]; then
        # A jail without the user's --tmpfs hides would be a silent leak, so
        # a broken config stops the launch.
        if ! source "$config_dir/config.sh"; then
            echo "ai-bwrap: error in $config_dir/config.sh, not starting the jail." >&2
            return 1
        fi
    fi

    # Ensure ocr's state dir exists on the host so its --bind-try below is never
    # silently skipped.
    [ -e "$HOME/.opencodereview" ] || mkdir -p "$HOME/.opencodereview"

    # ---------------------------------------------------------
    # The Ironclad Whitelist bwrap Command
    # ---------------------------------------------------------
    # We define the sandbox as an array so we can apply it to ANY agent.
    # Notice we do NOT bind /etc/ as a whole. We only bind the absolute
    # bare minimum files required for the internet to work.
    local nvm_bind=()
    [ -n "${NVM_DIR:-}" ] && nvm_bind=(--bind-try "$NVM_DIR" "$NVM_DIR")

    local -r sandbox_cmd=(
        bwrap
        --unshare-all
        --share-net
        # The parsed ./.env, as --setenv pairs read from fd 3: not on the
        # command line, where any local process could read its secrets. It
        # comes first so that everything below overrides it.
        --args 3
        # Subscription only: keep any API key out of the jail's environment,
        # whether it comes from the shell or from ./.env. Otherwise Claude
        # (also when started by roborev or ocr) silently bills the API.
        --unsetenv ANTHROPIC_API_KEY
        # Claude Code cannot update itself here (its install paths are
        # read-only), so it would fail at every launch: update on the host.
        --setenv DISABLE_AUTOUPDATER 1
        # Only the user's own trusted paths and the project.
        --setenv MISE_TRUSTED_CONFIG_PATHS "${MISE_TRUSTED_CONFIG_PATHS:+$MISE_TRUSTED_CONFIG_PATHS:}$(pwd)"
        --ro-bind /usr /usr
        --ro-bind /lib /lib
        --ro-bind /lib64 /lib64
        --ro-bind /bin /bin
        --ro-bind-try /sbin /sbin
        --ro-bind /etc/hosts /etc/hosts

        --ro-bind /etc/resolv.conf /etc/resolv.conf
        --ro-bind /etc/ssl/certs /etc/ssl/certs
        --ro-bind-try /etc/alternatives /etc/alternatives
        --ro-bind-try /etc/passwd /etc/passwd
        --ro-bind-try /etc/group /etc/group
        --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf
        --ro-bind-try /etc/profile /etc/profile
        --ro-bind-try /etc/bash.bashrc /etc/bash.bashrc
        --ro-bind-try /etc/ld.so.cache /etc/ld.so.cache
        --ro-bind-try /etc/localtime /etc/localtime
        --ro-bind-try /etc/timezone /etc/timezone

        --dev /dev
        # After --dev, which mounts a fresh /dev (if needed for VPNs/tunneling).
        --dev-bind-try /dev/net/tun /dev/net/tun
        --proc /proc
        --tmpfs /tmp
        # The user's own arguments: after the system binds, so they can hide
        # something under /usr; before the project bind, so the project stays
        # writable under a read-only parent.
        "${AI_SANDBOX_BWRAP_ARGS[@]}"
        --bind "$(pwd)" "$(pwd)"
        --bind-try "$HOME/.npm" "$HOME/.npm"
        --bind-try "$HOME/.npm-global" "$HOME/.npm-global"
        --bind-try "$HOME/.config/antigravity" "$HOME/.config/antigravity"
        "${nvm_bind[@]}"
        --ro-bind-try "$HOME/.local/bin" "$HOME/.local/bin"
        # Where ~/.local/bin/claude points for a native-installer Claude Code;
        # unbound, that symlink dangles inside the jail.
        --ro-bind-try "$HOME/.local/share/claude" "$HOME/.local/share/claude"
        --bind "$HOME/.claude" "$HOME/.claude"
        --bind "$HOME/.claude.json" "$HOME/.claude.json"
        --bind-try "$HOME/.gemini" "$HOME/.gemini"
        --bind-try "$HOME/.agents" "$HOME/.agents"
        --ro-bind-try "$HOME/.ssh/known_hosts" "$HOME/.ssh/known_hosts"
        --ro-bind-try "$HOME/.local/share/mise" "$HOME/.local/share/mise"
        --bind-try "$HOME/.local/state/mise" "$HOME/.local/state/mise"
        --ro-bind-try "$HOME/.config/mise" "$HOME/.config/mise"
        --ro-bind-try "$HOME/.cargo" "$HOME/.cargo"
        --bind-try "$HOME/.cache/go-build" "$HOME/.cache/go-build"
        --ro-bind-try "${HOME}/.nix-profile/bin" "${HOME}/.nix-profile/bin"
        --ro-bind-try "$AI_SANDBOX_DIR/.bashrc" "$HOME/.bashrc"
        # The user's bashrc, at a fixed in-jail path so that nothing inside
        # the jail has to work out where the config directory is.
        --ro-bind-try "$config_dir/bashrc" /etc/ai-sandbox/bashrc
        --ro-bind-try "$HOME/.profile" "$HOME/.profile"
        --ro-bind-try "$HOME/.bash_profile" "$HOME/.bash_profile"
        --ro-bind-try "$HOME/.config/composer/" "$HOME/.config/composer/"
        --bind-try "$HOME/.config/roborev" "$HOME/.config/roborev"
        --bind-try "$HOME/.roborev" "$HOME/.roborev"
        # open-code-review (ocr) keeps config, rules and sessions here; unbound,
        # `ocr config` writes into the jail's throwaway root and is lost on exit.
        --bind-try "$HOME/.opencodereview" "$HOME/.opencodereview"
        --ro-bind-try /nix/ /nix/
        --ro-bind-try "$HOME/node_modules" "$HOME/node_modules"
        # Writable, not read-only: installing a missing LadybugDB extension
        # (gitnexus analyze --repair-fts) writes into this cache, and a
        # read-only bind makes that look like a network failure.
        --bind-try "$HOME/.lbdb/" "$HOME/.lbdb/"
        --bind-try "$HOME/.gitnexus" "$HOME/.gitnexus"
        --chdir "$(pwd)"
        # End of bwrap options: whatever follows is the command, even if it
        # starts with a dash.
        --
    )

    # ---------------------------------------------------------
    # Execution Routing
    # ---------------------------------------------------------
    if [ "$subcommand" == "roborev" ]; then
        echo "Starting Roborev (Orchestrator Jail)..."

        # Every jail has its own PID namespace, so roborev cannot recognise a
        # daemon started by another jail: its descriptor pid looks dead, the
        # CLI tries to start a second daemon, and that one dies on the lock
        # in the shared ~/.roborev ("daemon logs are already owned") until the
        # 2m startup timeout. The network IS shared, so probe the advertised
        # address ourselves and connect explicitly when it answers.
        # ponytail: reuses a daemon whose jail may not see this repo; export a
        # per-project ROBOREV_DATA_DIR in your shell if cross-project reviews
        # matter (a ROBOREV_DATA_DIR in ./.env is not seen by this probe).
        local server_args=() desc addr
        for desc in "${ROBOREV_DATA_DIR:-$HOME/.roborev}"/runtime/daemon.*.json; do
            addr="$(jq -r 'select(.network == "tcp").address' "$desc" 2>/dev/null)"
            if [ -n "$addr" ] && curl -fs -m 2 -o /dev/null "http://$addr/api/status"; then
                server_args=(--server "http://$addr")
                break
            fi
        done

        set -- roborev "${server_args[@]}" "${@:2}"
    fi

    # Run the command inside the jail (e.g. ai-bwrap ocr review), with the
    # parsed ./.env on fd 3 for --args.
    "${sandbox_cmd[@]}" "$@" 3< <(((${#env_args[@]})) && printf '%s\0' "${env_args[@]}")
) }
