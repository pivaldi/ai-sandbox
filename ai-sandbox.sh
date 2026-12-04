function ai-bwrap {
    local subcommand="${1:-}"

    # Refuse to launch from $HOME or any ancestor of it: --bind "$(pwd)" would
    # hand the jail the very tree the whitelist exists to hide, and bwrap then
    # dies mounting whitelist entries onto symlinks such as ~/.nix-profile/bin.
    # login is exempt because it runs outside the jail.
    if [ "$subcommand" != "login" ]; then
        case "$HOME/" in
            "${PWD%/}/"*)
                echo "ai-bwrap: refusing to run from $PWD: it contains your home directory, so the jail would expose it read-write. cd into a project directory first." >&2
                return 1
                ;;
        esac
    fi

    # Resolve the directory this script lives in (follows the ~/.ai-sandbox
    # symlink) so we can bind repo-local dotfiles like .bashrc into the jail,
    # independent of the current project directory.
    local AI_SANDBOX_DIR
    AI_SANDBOX_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

    if [ -f "$(pwd)/.env" ]; then
        set -al
        source "$(pwd)/.env"
        set +al
    fi

    MISE_TRUSTED_CONFIG_PATHS="$HOME/code/ovya/:$HOME/code/pi/:$(pwd)"
    export MISE_TRUSTED_CONFIG_PATHS

    # Ensure the mise directories exist on the host so the bind doesn't crash,
    # and ocr's state dir so its --bind-try below is never silently skipped.
    for path in "$HOME/.local/share/mise" "$HOME/.local/state/mise" "$HOME/.config/mise" "$HOME/.opencodereview"; do
        [ -e "$path" ] || mkdir -p "$path"
    done

    # ---------------------------------------------------------
    # The Ironclad Whitelist bwrap Command
    # ---------------------------------------------------------
    # We define the sandbox as an array so we can apply it to ANY agent.
    # Notice we do NOT bind /etc/ as a whole. We only bind the absolute
    # bare minimum files required for the internet to work.
    local sandbox_cmd=(
        bwrap
        --unshare-all
        --share-net
        --ro-bind /usr /usr
        --tmpfs /usr/local/blockchain
        --ro-bind /lib /lib
        --ro-bind /lib64 /lib64
        --ro-bind /bin /bin
        --ro-bind-try /sbin /sbin
        --ro-bind /etc/hosts /etc/hosts
        --ro-bind-try /opt/emacs/ /opt/emacs/
        --dev-bind /dev/net/tun /dev/net/tun # (if needed for VPNs/tunneling)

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

        --bind-try "$HOME/.npm" "$HOME/.npm"
        --bind-try "$HOME/.npm-global" "$HOME/.npm-global"
        --bind-try "$NVM_DIR" "$NVM_DIR"
        --bind-try "$HOME/.config/antigravity" "$HOME/.config/antigravity"
        # --bind-try "$XDG_RUNTIME_DIR" "$XDG_RUNTIME_DIR"

        --dev /dev
        --proc /proc
        --tmpfs /tmp
        --ro-bind-try "$HOME/code/ovya" "$HOME/code/ovya"
        --ro-bind-try "$HOME/code/pi/ansible/" "$HOME/code/pi/ansible/"
        --ro-bind-try "$HOME/code/pi/ai-sandbox/" "$HOME/code/pi/ai-sandbox/"
        --ro-bind-try "$HOME/code/pi/peerloop/" "$HOME/code/pi/peerloop/"
        --ro-bind-try "$HOME/code/pi/piprim.fr/" "$HOME/code/pi/piprim.fr/"
        --ro-bind-try "$HOME/code/pi/piprime-blog/" "$HOME/code/pi/piprime-blog/"
        --bind "$(pwd)" "$(pwd)"
        --ro-bind-try "$HOME/.local/bin" "$HOME/.local/bin"
        --bind "$HOME/.claude" "$HOME/.claude"
        --bind "$HOME/.claude.json" "$HOME/.claude.json"
        --bind-try "$HOME/.gemini" "$HOME/.gemini"
        --bind-try "$HOME/.agents" "$HOME/.agents"
        --ro-bind-try "$HOME/.ssh/known_hosts" "$HOME/.ssh/known_hosts"
        --ro-bind-try "$HOME/.local/share/mise" "$HOME/.local/share/mise"
        --bind-try "$HOME/.local/state/mise" "$HOME/.local/state/mise"
        --ro-bind-try "$HOME/.config/mise" "$HOME/.config/mise"
        --ro-bind-try "$HOME/.cargo" "$HOME/.cargo"
        --bind-try "$HOME/bin/go" "$HOME/bin/go"
        --bind-try "$HOME/code/go" "$HOME/code/go"
        --bind-try "$HOME/.cache/go-build" "$HOME/.cache/go-build"
        --ro-bind-try "${HOME}/.nix-profile/bin" "${HOME}/.nix-profile/bin"
        --ro-bind-try "$AI_SANDBOX_DIR/.bashrc" "$HOME/.bashrc"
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
    )

    # ---------------------------------------------------------
    # Execution Routing
    # ---------------------------------------------------------
    if [ "$subcommand" == "pro" ]; then
        echo "Starting Claude (Custom Whitelist Jail - Pro Subscription)..."
        env -u ANTHROPIC_API_KEY "${sandbox_cmd[@]}" npx -y @anthropic-ai/claude-code@latest

    elif [ "$subcommand" == "api" ]; then
        echo "Starting Claude (Custom Whitelist Jail - Personal API Key)..."
        "${sandbox_cmd[@]}" npx -y @anthropic-ai/claude-code@latest

    elif [ "$subcommand" == "agy" ] || [ "$subcommand" == "gemini" ]; then
        echo "Starting Antigravity / Gemini CLI..."
        "${sandbox_cmd[@]}" agy
    elif [ "$subcommand" == "login" ]; then
        npx -y @anthropic-ai/claude-code@latest login

    elif [ "$subcommand" == "roborev" ]; then
        echo "Starting Roborev (Orchestrator Jail)..."

        # Every jail has its own PID namespace, so roborev cannot recognise a
        # daemon started by another jail: its descriptor pid looks dead, the
        # CLI tries to start a second daemon, and that one dies on the lock
        # in the shared ~/.roborev ("daemon logs are already owned") until the
        # 2m startup timeout. The network IS shared, so probe the advertised
        # address ourselves and connect explicitly when it answers.
        # ponytail: reuses a daemon whose jail may not see this repo; give each
        # project its own ROBOREV_DATA_DIR if cross-project reviews matter.
        local server_args=() desc addr
        for desc in "${ROBOREV_DATA_DIR:-$HOME/.roborev}"/runtime/daemon.*.json; do
            addr="$(jq -r 'select(.network == "tcp").address' "$desc" 2>/dev/null)"
            if [ -n "$addr" ] && curl -fs -m 2 -o /dev/null "http://$addr/api/status"; then
                server_args=(--server "http://$addr")
                break
            fi
        done

        "${sandbox_cmd[@]}" mise exec -- roborev "${server_args[@]}" "${@:2}"

    elif [ -n "$subcommand" ]; then
        # Fallback: run any other command inside the jail (e.g. ai-bwrap ocr review)
        "${sandbox_cmd[@]}" "$@"

    else
        echo "Usage: ai-bwrap [pro|api|gemini|login|roborev [args…]|<command> [args…]]"
    fi
}
