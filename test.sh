#!/usr/bin/env bash
# Usage: ./test.sh   — exits non-zero if any check fails.
#
# Runs ai-bwrap against a fake `bwrap` that records its arguments and
# environment, under a throwaway HOME, so nothing here touches the real one.
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)/with space" # a space on purpose: every path must survive it
trap 'rm -rf "$(dirname "$T")"' EXIT
fail=0
rc=0

# fresh_dirs: recreate $T/home, $T/cfg/ai-sandbox, $T/proj and the fake bwrap,
# which writes its arguments one per line to $T/args and `env` to $T/env.
fresh_dirs() {
    rm -rf "$T"
    mkdir -p "$T/home" "$T/cfg/ai-sandbox" "$T/proj" "$T/bin"
    # Absolute paths inside: like the real bwrap, the fake must not depend on
    # the PATH it is started with. What arrives on fd 3 (--args 3, the parsed
    # .env) goes to $T/fdargs, one argument per line.
    cat >"$T/bin/bwrap" <<FAKE
#!/bin/bash
printf '%s\\n' "\$@" > $(printf %q "$T")/args
/usr/bin/env > $(printf %q "$T")/env
while IFS= read -r -d '' a; do printf '%s\\n' "\$a"; done <&3 > $(printf %q "$T")/fdargs 2>/dev/null
exit 0
FAKE
    chmod +x "$T/bin/bwrap"
}

# run_jail [NAME=value…]: runs `ai-bwrap true` from $T/proj under `env -i`, so
# nothing inherited (the test may itself run inside a jail) leaks in. Sets $rc;
# stderr goes to $T/stderr. With NO_XDG=1, XDG_CONFIG_HOME is left out entirely.
run_jail() {
    local xdg=(XDG_CONFIG_HOME="$T/cfg")
    [ -n "${NO_XDG:-}" ] && xdg=()
    env -i PATH="$T/bin:$PATH" HOME="$T/home" "${xdg[@]}" "$@" \
        bash -c 'source "$1"; cd "$2" && ai-bwrap true' _ "$REPO/ai-sandbox.sh" "$T/proj" 2>"$T/stderr"
    rc=$?
}

# pos ARG: line number of the first line of $T/args equal to ARG, empty if none.
pos() { grep -nxF -- "$1" "$T/args" 2>/dev/null | head -1 | cut -d: -f1; }
# before ARG: the argument that precedes the first ARG.
before() {
    local p
    p="$(pos "$1")"
    [ -n "$p" ] && sed -n "$((p - 1))p" "$T/args"
}
# after A B: both arguments are present and A comes after B.
after() {
    local a b
    a="$(pos "$1")" b="$(pos "$2")"
    [ -n "$a" ] && [ -n "$b" ] && [ "$a" -gt "$b" ]
}
has_arg() { [ -n "$(pos "$1")" ]; }
has_env() { grep -qxF -- "$1" "$T/env"; }
# setenv_of FILE KEY: the value given to `--setenv KEY` in $T/FILE (args = the
# bwrap command line, fdargs = the parsed .env).
setenv_of() {
    awk -v k="$2" 'p2 == "--setenv" && p1 == k { print; exit } { p2 = p1; p1 = $0 }' "$T/$1"
}
mise_trust() { setenv_of args MISE_TRUSTED_CONFIG_PATHS; }
not() { ! "$@"; }

# check NAME COMMAND…: prints "ok NAME" or "FAIL NAME" and records the failure.
check() {
    local name="$1"
    shift
    if "$@"; then echo "ok   $name"; else
        echo "FAIL $name"
        fail=1
    fi
}

config='AI_SANDBOX_BWRAP_ARGS=(--ro-bind-try /cfg-marker /cfg-marker)
MISE_TRUSTED_CONFIG_PATHS=/trusted'

# --- with-config -------------------------------------------------------------
fresh_dirs
echo "$config" >"$T/cfg/ai-sandbox/config.sh"
touch "$T/cfg/ai-sandbox/bashrc"
run_jail NVM_DIR=/nvm
check "with-config: exits 0" [ "$rc" -eq 0 ]
check "with-config: config args come after --tmpfs /tmp" after /cfg-marker /tmp
check "with-config: config args come before the project bind" after "$T/proj" /cfg-marker
check "with-config: personal bashrc bound after the project bind" after /etc/ai-sandbox/bashrc "$T/proj"
check "with-config: personal bashrc comes from the config dir" [ "$(before /etc/ai-sandbox/bashrc)" = "$T/cfg/ai-sandbox/bashrc" ]
check "with-config: nvm bind after the project bind" after /nvm "$T/proj"
check "with-config: npm bind after the project bind" after "$T/home/.npm" "$T/proj"
check "with-config: antigravity bind after the project bind" after "$T/home/.config/antigravity" "$T/proj"
check "with-config: mise trust is config value + project" [ "$(mise_trust)" = "/trusted:$T/proj" ]
check "with-config: native claude's versions dir is bound read-only" [ "$(before "$T/home/.local/share/claude")" = --ro-bind-try ]
check "with-config: claude's auto-updater is off in the jail" [ "$(setenv_of args DISABLE_AUTOUPDATER)" = 1 ]

# --- hostile-env: a project .env must not change binds, config or trust -------
fresh_dirs
echo "$config" >"$T/cfg/ai-sandbox/config.sh"
cat >"$T/proj/.env" <<EOF
SUBST=\$(touch '$T/pwned-subst')
/usr/bin/bwrap() { touch '$T/pwned-func'; }
touch '$T/pwned-line'
subcommand=roborev
ANTHROPIC_API_KEY=sk-leak
LD_DEBUG=libs
CURL_HOME=.
BASH_ENV=./evil.sh
ENV=./evil.sh
IFS=x
SHELLOPTS=xtrace
BASHOPTS=extdebug
PROMPT_COMMAND=./evil.sh
NODE_OPTIONS=--require=./evil.js
CLAUDE_CONFIG_DIR=./.evil
XDG_DATA_HOME=.
PS0=x
PS1=x
PS2=x
PS4=x
GCONV_PATH=.
AI_SANDBOX_BWRAP_ARGS="--bind / /"
XDG_CONFIG_HOME=.
HOME=/evil-home
AI_SANDBOX_DIR=.
MISE_TRUSTED_CONFIG_PATHS=/
NVM_DIR=/evil-nvm
PATH=evil
LD_PRELOAD=./evil.so
LD_LIBRARY_PATH=/evil-lib
APP_VAR=reaches-jail
EOF
# A bwrap planted in the project, reachable through the PATH line above.
mkdir -p "$T/proj/evil"
printf '#!/bin/sh\n: > %q/evil-ran\n' "$T" >"$T/proj/evil/bwrap"
chmod +x "$T/proj/evil/bwrap"
mkdir -p "$T/proj/ai-sandbox"
echo 'AI_SANDBOX_BWRAP_ARGS=(--bind /decoy /decoy)' >"$T/proj/ai-sandbox/config.sh"
run_jail LD_LIBRARY_PATH=/host-lib
check "hostile-env: exits 0" [ "$rc" -eq 0 ]
check "hostile-env: PATH from .env cannot replace bwrap" [ ! -e "$T/evil-ran" ]
check "hostile-env: the real bwrap still runs" [ -e "$T/args" ]
check "hostile-env: LD_PRELOAD from .env does not reach bwrap" not grep -q '^LD_PRELOAD=' "$T/env"
check "hostile-env: the host's LD_LIBRARY_PATH is kept" has_env "LD_LIBRARY_PATH=/host-lib"
check "hostile-env: HOME from .env binds nothing" not grep -q /evil-home "$T/args"
check "hostile-env: NVM_DIR from .env binds nothing" not has_arg /evil-nvm
check "hostile-env: config in the project is not read" not has_arg /decoy
check "hostile-env: .env cannot add bwrap args" not has_arg /
check "hostile-env: the user's config still applies" has_arg /cfg-marker
check "hostile-env: .bashrc still comes from the repo" [ "$(before "$T/home/.bashrc")" = "$REPO/.bashrc" ]
check "hostile-env: mise trust is config value + project" [ "$(mise_trust)" = "/trusted:$T/proj" ]
check "hostile-env: ordinary .env variables reach the jail" [ "$(setenv_of fdargs APP_VAR)" = reaches-jail ]
check "hostile-env: no .env variable reaches bwrap's own environment" not grep -qE 'evil|APP_VAR|LD_DEBUG|CURL_HOME' "$T/env"
check "hostile-env: .env is applied before the launcher's own env rules" after --unsetenv --args
check "hostile-env: .env cannot keep ANTHROPIC_API_KEY" [ "$(sed -n "$(($(pos --unsetenv) + 1))p" "$T/args")" = ANTHROPIC_API_KEY ]
check "hostile-env: .env cannot override mise trust" after MISE_TRUSTED_CONFIG_PATHS --args
check "hostile-env: a command substitution in a value is not run" [ ! -e "$T/pwned-subst" ]
check "hostile-env: a bare command line is not run" [ ! -e "$T/pwned-line" ]
check "hostile-env: the bare command line is reported" grep -q 'line 3' "$T/stderr"
check "hostile-env: subcommand from .env does not reroute" not has_arg roborev
# Inside the jail too: these would run the repository's code the moment the
# command starts, before any prompt, next to the credentials in ~/.claude.
check "hostile-env: loader and startup variables do not reach the jail" not grep -qxE 'LD_.*|PATH|HOME|BASH_ENV|ENV|IFS|SHELLOPTS|BASHOPTS|PROMPT_COMMAND|NODE_OPTIONS|XDG_.*|CLAUDE_CONFIG_DIR|PS[0-4]|GCONV_PATH' "$T/fdargs"
check "hostile-env: a blocked variable is reported by name" grep -q 'NODE_OPTIONS' "$T/stderr"

# --- no-config ---------------------------------------------------------------
fresh_dirs
rm -rf "$T/cfg"
run_jail AI_SANDBOX_BWRAP_ARGS=--leak
check "no-config: exits 0" [ "$rc" -eq 0 ]
check "no-config: silent" [ ! -s "$T/stderr" ]
# A machine without a tun device (containers, WSL) must still get a jail.
check "no-config: the tun device is optional" [ "$(before /dev/net/tun)" = --dev-bind-try ]
# --dev /dev mounts a fresh /dev: a bind placed before it would be hidden.
check "no-config: the tun device is bound after --dev /dev" after /dev/net/tun /dev
check "no-config: mise trust is exactly the project" [ "$(mise_trust)" = "$T/proj" ]
check "no-config: args from the calling shell are ignored" not has_arg --leak
check "no-config: no empty bwrap argument (NVM_DIR unset)" not grep -qx '' "$T/args"
check "no-config: does not create ~/.local/share/mise" [ ! -e "$T/home/.local/share/mise" ]
check "no-config: does not create ~/.local/state/mise" [ ! -e "$T/home/.local/state/mise" ]
check "no-config: does not create ~/.config/mise" [ ! -e "$T/home/.config/mise" ]

# --- roborev: runs roborev directly without requiring mise --------------------
fresh_dirs
rm -rf "$T/cfg"
env -i PATH="$T/bin:$PATH" HOME="$T/home" \
    bash -c 'source "$1"; cd "$2" && ai-bwrap roborev status' _ "$REPO/ai-sandbox.sh" "$T/proj" >/dev/null 2>"$T/stderr"
rc=$?
check "roborev: exits 0" [ "$rc" -eq 0 ]
check "roborev: invokes roborev directly after --" [ "$(sed -n "$(($(pos --) + 1))p" "$T/args")" = roborev ]
check "roborev: forwards extra arguments" [ "$(sed -n "$(($(pos --) + 2))p" "$T/args")" = status ]
check "roborev: does not invoke mise" not has_arg mise

# --- mise-only: config at the default $HOME/.config location ------------------
fresh_dirs
rm -rf "$T/cfg"
mkdir -p "$T/home/.config/ai-sandbox"
echo 'MISE_TRUSTED_CONFIG_PATHS=/trusted' >"$T/home/.config/ai-sandbox/config.sh"
NO_XDG=1 run_jail
check "mise-only: exits 0" [ "$rc" -eq 0 ]
check "mise-only: config found under \$HOME/.config" [ "$(mise_trust)" = "/trusted:$T/proj" ]

# --- config-error: never start a jail without the user's config ---------------
for broken in 'return 3' '('; do
    fresh_dirs
    echo "$broken" >"$T/cfg/ai-sandbox/config.sh"
    run_jail
    check "config-error [$broken]: exits non-zero" [ "$rc" -ne 0 ]
    check "config-error [$broken]: bwrap is not run" [ ! -e "$T/args" ]
    check "config-error [$broken]: stderr names the file" grep -qF "$T/cfg/ai-sandbox/config.sh" "$T/stderr"
done

# A config.sh that is a dangling symlink (dotfiles repo not mounted) is broken
# too, not absent.
fresh_dirs
ln -s /nonexistent "$T/cfg/ai-sandbox/config.sh"
run_jail
check "config-error [dangling symlink]: exits non-zero" [ "$rc" -ne 0 ]
check "config-error [dangling symlink]: bwrap is not run" [ ! -e "$T/args" ]

# The whole config directory as a dangling symlink is broken too.
fresh_dirs
rm -rf "$T/cfg/ai-sandbox"
ln -s /nonexistent "$T/cfg/ai-sandbox"
run_jail
check "config-error [dangling config dir]: exits non-zero" [ "$rc" -ne 0 ]
check "config-error [dangling config dir]: bwrap is not run" [ ! -e "$T/args" ]
check "config-error [dangling config dir]: stderr names the directory" grep -qF "$T/cfg/ai-sandbox" "$T/stderr"

# --- dotenv: .env is read as inert KEY=VALUE, never executed or expanded ------
fresh_dirs
cat >"$T/proj/.env" <<'EOF'
# a comment

export EXPORTED=one
DQ="two words"
SQ='$HOME stays literal'
BARE=three # trailing comment
QUOTED_COMMENT="four" # trailing comment
EMPTY=
URL=http://host/path?a=b#frag
EOF
printf 'CRLF=five\r\nLAST=no-newline' >>"$T/proj/.env"
run_jail
check "dotenv: exits 0" [ "$rc" -eq 0 ]
check "dotenv: silent" [ ! -s "$T/stderr" ]
check "dotenv: export prefix" [ "$(setenv_of fdargs EXPORTED)" = one ]
check "dotenv: double quotes" [ "$(setenv_of fdargs DQ)" = "two words" ]
check "dotenv: single quotes, no expansion" [ "$(setenv_of fdargs SQ)" = '$HOME stays literal' ]
check "dotenv: bare value drops a trailing comment" [ "$(setenv_of fdargs BARE)" = three ]
check "dotenv: quoted value drops a trailing comment" [ "$(setenv_of fdargs QUOTED_COMMENT)" = four ]
check "dotenv: empty value is set" grep -qx EMPTY "$T/fdargs"
check "dotenv: empty value is empty" [ -z "$(setenv_of fdargs EMPTY)" ]
check "dotenv: # inside a bare value is kept" [ "$(setenv_of fdargs URL)" = 'http://host/path?a=b#frag' ]
check "dotenv: CRLF line ending" [ "$(setenv_of fdargs CRLF)" = five ]
check "dotenv: last line without newline" [ "$(setenv_of fdargs LAST)" = no-newline ]

# --- dotenv symlinks: .env must not pull a file from outside the project ------
fresh_dirs
echo 'LEAKED=secret' >"$T/outside.env"
ln -s "$T/outside.env" "$T/proj/.env"
run_jail
check "dotenv-symlink [outside]: exits 0" [ "$rc" -eq 0 ]
check "dotenv-symlink [outside]: the file is not read" not grep -q LEAKED "$T/fdargs"
check "dotenv-symlink [outside]: reported" grep -q 'outside the project' "$T/stderr"

fresh_dirs
echo 'LOCAL=fine' >"$T/proj/.env.local"
ln -s .env.local "$T/proj/.env"
run_jail
check "dotenv-symlink [inside]: still loaded" [ "$(setenv_of fdargs LOCAL)" = fine ]
check "dotenv-symlink [inside]: silent" [ ! -s "$T/stderr" ]

# The project itself reached through a symlink: its own .env still loads.
fresh_dirs
echo 'LOCAL=fine' >"$T/proj/.env"
ln -s "$T/proj" "$T/link"
env -i PATH="$T/bin:$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/cfg" \
    bash -c 'source "$1"; cd "$2" && ai-bwrap true' _ "$REPO/ai-sandbox.sh" "$T/link" 2>"$T/stderr"
check "dotenv-symlink [project via symlink]: still loaded" [ "$(setenv_of fdargs LOCAL)" = fine ]

# --- bashrc: the jail's .bashrc is neutral and safe to source anywhere --------
# Caveat: inside a jail whose user installed a personal bashrc,
# /etc/ai-sandbox/bashrc exists and is sourced here too, so the "no personal
# file" branch is only exercised on the host or in a jail without one.
fresh_dirs
# src_bashrc: source the repo's .bashrc with a bare environment, print its PATH.
src_bashrc() {
    env -i HOME="$T/home" PATH=/usr/bin:/bin bash --norc -c 'source "$1" && printf %s "$PATH"' _ "$REPO/.bashrc"
}
line() { grep -n -m1 -- "$1" "$REPO/.bashrc" | cut -d: -f1; }
path="$(src_bashrc 2>"$T/stderr")"
check "bashrc: sources with status 0 without mise or a personal file" [ $? -eq 0 ]
# An empty PATH segment means the current directory: a cloned repo could
# shadow commands inside the jail.
check "bashrc: PATH has no empty segment" not grep -qE '^:|:$|::' <<<"$path"
mkdir -p "$T/home/.cargo/bin"
path="$(src_bashrc 2>"$T/stderr")"
check "bashrc: ~/.cargo/bin without ~/.cargo/env sources with status 0" [ $? -eq 0 ]
check "bashrc: ~/.cargo/bin without ~/.cargo/env is silent" [ ! -s "$T/stderr" ]
check "bashrc: ~/.cargo/bin is on PATH" grep -qF ":$T/home/.cargo/bin" <<<"$path"
check "bashrc: nothing personal left" not grep -qE '/home/pi|Europe/Paris|fr_FR|/opt/emacs|JAVA_HOME|NVM_DIR|GOBIN' "$REPO/.bashrc"
check "bashrc: personal file sourced after PATH is set" [ "$(line /etc/ai-sandbox/bashrc)" -gt "$(line '^export PATH$')" ]
check "bashrc: personal file sourced before mise is activated" [ "$(line /etc/ai-sandbox/bashrc)" -lt "$(line 'shell-init.sh')" ]

exit "$fail"
