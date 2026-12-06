# AI CLI Custom Sandbox (Gemini & Claude)

A specialized, security-focused wrapper for running the [Google Gemini CLI](https://www.npmjs.com/package/@google/gemini-cli) and [Anthropic Claude Code](https://docs.anthropic.com/en/docs/agents-and-tools/claude-code/overview) against your projects **without handing the agent your whole machine**.

`ai-bwrap` runs the CLIs natively on your host (Claude Code installed on your host or fetched by `npx`, Antigravity via your installed `agy`), inside a [bubblewrap](https://github.com/containers/bubblewrap) namespace jail that whitelists only the current project directory plus a curated set of config/toolchain paths. Near-instant startup.

It solves the friction points of local AI-agent development — toolchain reuse and **blast radius** — while keeping the rest of your host out of the agent's reach: the agent gets the current directory (`$(pwd)`) plus the credentials, caches and paths on the default whitelist in `ai-sandbox.sh`, plus whatever you add in [your own config](#configuration), and nothing else.

---

## Key Features

* **Dual AI support:** run both `claude` and `agy`.
* **Subscription only:** `ANTHROPIC_API_KEY` is removed from the jail's environment, even when it is exported in your shell or set in a project's `./.env`, so a key lying around in your environment doesn't silently switch a session to metered billing.
* **Host toolchain reuse:** the jail reuses the toolchains already installed on your host (`mise`, `cargo`, `go`, `nix`), mostly read-only.

---

## Available Tools

Nothing is bundled: Claude Code is installed on your host or fetched by `npx`; the other tools (`agy` (Antigravity), `mise`, roborev, GitNexus) are the ones installed on your host.

* **Claude Code** & **Gemini CLI**
* **[Mise](https://mise.run/):** supplies your host toolchains (Go/Node/Python…) inside the jail.
* **[roborev](https://roborev.io):** continuous code review for AI coding agents.
* **[GitNexus](https://github.com/abhigyanpatwari/GitNexus):** indexes any codebase into a knowledge graph so AI agents never miss context.

---

## Installation

**1. Clone this repository** anywhere on your machine:

```bash
git clone https://github.com/pivaldi/ai-sandbox.git .
```

**2. Create a symbolic link** from the `ai-sandbox` folder to `~/.ai-sandbox`:

```bash
ln -s "$(pwd)" ~/.ai-sandbox
```

**3. Install the prerequisites:**

* `bubblewrap` (e.g. `sudo apt install bubblewrap`).
* Node.js (which provides `npx`), only if you launch Claude Code with `npx`.
* For `ai-bwrap roborev`: `jq`, `curl` and `mise`.

**4. Set your global environment variable** (place it in your `~/.bashrc`):

```bash
export GEMINI_API_KEY="your-gemini-key"
```

**5. Source the script from your `~/.bashrc`** (the function is bash-only). This file defines the `ai-bwrap` function:

```bash
echo 'source ~/.ai-sandbox/ai-sandbox.sh' >> ~/.bashrc
```

**6. Reload your shell:**

```bash
source ~/.bashrc
```

**7. Optional: add your own mounts and shell settings** (see [Configuration](#configuration)):

```bash
mkdir -p ~/.config/ai-sandbox
cp ~/.ai-sandbox/config.example.sh ~/.config/ai-sandbox/config.sh
cp ~/.ai-sandbox/bashrc.example ~/.config/ai-sandbox/bashrc
```

---

## Usage

Navigate to any project directory on your host machine.

`ai-bwrap` reads `./.env` from the project directory and gives its variables to the command inside the jail.

The file is read as plain `KEY=VALUE` lines and is **never run as a script**: no `$VAR` expansion, no `$(command)`, and any other line is ignored with a warning. Supported: `#` comments, an optional `export ` prefix, single or double quotes around the value. A `.env` that is a symlink to a file outside the project is ignored with a warning. Variables that decide which code runs when a program starts (`PATH`, `HOME`, `XDG_*`, `CLAUDE_CONFIG_DIR`, `LD_*`, `GCONV_PATH`, `BASH_ENV`, `ENV`, `IFS`, `SHELLOPTS`, `BASHOPTS`, `PROMPT_COMMAND`, `PS0`–`PS4`, `NODE_OPTIONS`) are dropped with a warning; this list is not exhaustive (`PYTHONPATH`, `GIT_*` and other tool settings still pass), so read the `.env` of a repository you do not trust. The remaining variables exist only inside the jail; `ai-bwrap` itself, `bwrap`, and the roborev daemon probe never see them.

| Command | Description |
| --- | --- |
| `ai-bwrap claude [args…]` | Runs your host's Claude Code inside the jail: the one on a whitelisted path (mise or npm install). A native-installer copy under `~/.local/share/claude` is not visible there. |
| `ai-bwrap npx -y @anthropic-ai/claude-code@latest [args…]` | Same, but always the latest release, fetched by `npx`. |
| `ai-bwrap agy [args…]` | Runs your host's `agy` (Antigravity) inside the jail. It is a native binary, so there is no `npx` form. |
| `ai-bwrap roborev [args…]` | Runs roborev inside the jail via `mise exec`, forwarding any extra arguments. |
| `ai-bwrap <command> [args…]` | Runs any other command inside the jail, e.g. `ai-bwrap bash` or `ai-bwrap ocr review`. |

The first three rows are plain uses of the last one; only `roborev` is special-cased.

Log in with `/login` from a Claude session inside the jail. On a machine where Claude Code has never run, `~/.claude` and `~/.claude.json` do not exist yet and the jail will not start: run `claude` (or `npx -y @anthropic-ai/claude-code@latest`) once on the host first.

The command must already be installed on the host in a path the jail can see (your `mise` tools, `~/.local/bin`, …): the toolchain binds are mostly read-only, so `npm install -g` and friends have to run outside the jail. A tool that keeps state in its own home directory needs a `--bind-try` line, as [open-code-review](https://github.com/alibaba/open-code-review) has for `~/.opencodereview` in the defaults; otherwise what it writes there is lost when the jail exits. Add yours in [your `config.sh`](#configuration), not in the script.

---

## Configuration

The script holds no personal paths. Yours go in `${XDG_CONFIG_HOME:-~/.config}/ai-sandbox/`, in two optional files; without them you get the default jail.

| File | Read | For |
|---|---|---|
| `config.sh` | by `ai-bwrap` on the host, before the jail starts | extra mounts, hidden directories, mise trusted paths |
| `bashrc` | inside the jail, by its `~/.bashrc` | timezone, locale, extra `PATH` entries, … |

`config.sh` fills a bash array with plain `bwrap` arguments:

```bash
AI_SANDBOX_BWRAP_ARGS=(
    --ro-bind-try "$HOME/code/shared-lib" "$HOME/code/shared-lib"   # readable
    --bind-try "$HOME/go" "$HOME/go"                                # writable
    --tmpfs /usr/local/secret                                       # hidden
)
MISE_TRUSTED_CONFIG_PATHS="$HOME/code"   # the current project is always added
```

* **Order:** system binds, then your arguments, then the project, then the default `$HOME` binds. Your arguments can hide something under `/usr`, and the project stays writable under a read-only parent.
* **Additions only:** there is no way to remove a default bind from the config.
* **Never from the project:** the config is read only from your config directory, and the project's `./.env` is parsed, not executed, and reaches only the inside of the jail. A repository you `cd` into cannot widen its own jail, run anything on your host, or replace `bwrap`.
* **Errors stop the launch:** if `config.sh` fails or the config path is a broken symlink, `ai-bwrap` refuses to start rather than open a jail without your hidden directories.

`config.example.sh` and `bashrc.example` are commented starting points. `./test.sh` checks all of the above against a fake `bwrap`.

---

## What happens under the hood?

`ai-bwrap` builds a single `bwrap` invocation that does `--unshare-all` and then re-adds only the network (`--share-net`). It read-only-binds the system directories the CLIs actually need (`/usr`, `/lib`, `/etc/ssl/certs`, `/etc/resolv.conf`, …) and read-write-binds **only** the current project plus a short whitelist (`~/.claude`, `~/.claude.json`, `~/.gemini`, roborev config, the npm and Go caches, the LadybugDB extension cache, among others; the `--bind` lines in `ai-sandbox.sh` plus your own `config.sh` are the full list). It does **not** bind `/etc` wholesale or your whole `$HOME` — anything not on the list simply doesn't exist inside the jail.

---

## Security Note

This is not a VM. Be honest with yourself about what it does and does not protect:

* **Your project directory is writable inside the sandbox.** `$(pwd)` is bound read-write. A misbehaving agent can still rewrite, delete, or exfiltrate files in the current project. Commit often; do not point this at a directory you cannot afford to lose.
* **Credentials are exposed to the agent.** `~/.claude`, `~/.claude.json`, and `~/.gemini` are bound so the CLIs can authenticate. `ANTHROPIC_API_KEY` is removed from the jail's environment, but the Claude OAuth token in `~/.claude` is always reachable. The project's `./.env` file itself stays readable inside the jail, and a roborev daemon that is already running keeps the environment it was started with: restart it after upgrading.
* **Bubblewrap shares your kernel and runs as you.** `ai-bwrap` is a namespace + filesystem jail, not a container. Everything on its read-write whitelist (project dir, credential dirs, roborev config, npm and Go caches, …) is fair game; only paths *outside* the whitelist are hidden.
* **Trust boundary is the prompt, not the sandbox.** The isolation guards against the agent doing something dumb on its own. It does not guard against you pasting a prompt that instructs it to. Review tool calls when running with `--dangerously-skip-permissions` or equivalent.

If you need stronger isolation (e.g. running fully untrusted code), run the whole stack inside a disposable VM rather than on your dev host.

---

## A Cherry for Emacs Users

Because both the Claude and Gemini CLIs use complex Terminal User Interfaces (TUIs) with rich ANSI escape sequences, standard Emacs shells (`M-x shell` or `M-x eshell`) will mangle the output.

To run this sandbox flawlessly inside Emacs, use **[vterm](https://github.com/akermu/emacs-libvterm)** (a fully-fledged terminal emulator compiled as a dynamic module).

### Quick Elisp Integration

If you use `vterm`, add this interactive function to your `init.el` to spawn a sandbox session from anywhere, with an interactive menu to pick your mode:

```elisp
(defun ai-bwrap-launch (mode)
  "Launch ai-bwrap in a dedicated vterm buffer.
Select MODE (claude, agy, roborev, bash) interactively."
  (interactive
   (list (completing-read "Select AI Sandbox Mode: "
                          '("claude" "agy" "roborev" "bash"))))
  (let* ((buf-name (format "*ai-bwrap-%s*" mode)))
    ;; Open vterm in a new window/buffer
    (vterm buf-name)
    ;; Send the command to the active vterm process
    (vterm-send-string (format "ai-bwrap %s\n" mode))))
```

**Usage:** type `M-x ai-bwrap-launch`, select `claude`, and you land straight in the secure agent environment without leaving Emacs.
