# The jail's ~/.bashrc. Nothing personal belongs here: your own settings go in
# ~/.config/ai-sandbox/bashrc (see bashrc.example), which is sourced below.

[ -e /etc/profile ] && source /etc/profile

# Never use `export PATH="$PATH:/x/y/z/"` because recursive launching will increase the value
PATH="/usr/local/bin:/usr/bin:/bin:/usr/local/games:/usr/games"
for d in \
    "$HOME/.local/bin" \
    "$HOME/.cargo/bin" \
    "$HOME/.nix-profile/bin" \
    /nix/var/nix/profiles/default/bin \
    "$HOME/.config/composer/vendor/bin" \
    "$HOME/node_modules/.bin"; do
    [ -d "$d" ] && PATH="$PATH:$d"
done
unset d
export PATH

export GITNEXUS_LBUG_EXTENSION_INSTALL=auto

# The user's ~/.config/ai-sandbox/bashrc, bound here by ai-bwrap.
[ -e /etc/ai-sandbox/bashrc ] && source /etc/ai-sandbox/bashrc

if type mise &>/dev/null && [ -e "$HOME/.config/mise/shell-init.sh" ]; then
    source "$HOME/.config/mise/shell-init.sh"
fi
