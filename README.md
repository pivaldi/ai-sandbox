# AI CLI Custom Sandbox (Gemini & Claude)

A specialized, security-focused wrapper for running the [Google Gemini CLI](https://www.npmjs.com/package/@google/gemini-cli) and [Anthropic Claude Code](https://docs.anthropic.com/en/docs/agents-and-tools/claude-code/overview) against your projects **without handing the agent your whole machine**.

`ai-bwrap` runs the CLIs natively on your host (Claude Code installed on your host or fetched by `npx`, Antigravity via your installed `agy`), inside a [bubblewrap](https://github.com/containers/bubblewrap) namespace jail that whitelists only the current project directory plus a curated set of config/toolchain paths. Near-instant startup.

It solves the friction points of local AI-agent development — toolchain reuse and **blast radius** — while keeping the rest of your host out of the agent's reach: the agent gets the current directory (`$(pwd)`) plus the credentials, caches and paths on the whitelist in `ai-sandbox.sh`, and nothing else.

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

---

## Usage

Navigate to any project directory on your host machine.

`ai-bwrap` auto-sources `./.env` from the project directory first, then runs the CLI inside the jail.

| Command | Description |
| --- | --- |
| `ai-bwrap claude [args…]` | Runs your host's Claude Code inside the jail: the one on a whitelisted path (mise or npm install). A native-installer copy under `~/.local/share/claude` is not visible there. |
| `ai-bwrap npx -y @anthropic-ai/claude-code@latest [args…]` | Same, but always the latest release, fetched by `npx`. |
| `ai-bwrap agy [args…]` | Runs your host's `agy` (Antigravity) inside the jail. It is a native binary, so there is no `npx` form. |
| `ai-bwrap roborev [args…]` | Runs roborev inside the jail via `mise exec`, forwarding any extra arguments. |
| `ai-bwrap <command> [args…]` | Runs any other command inside the jail, e.g. `ai-bwrap bash` or `ai-bwrap ocr review`. |

The first three rows are plain uses of the last one; only `roborev` is special-cased.

Log in with `/login` from a Claude session inside the jail. On a machine where Claude Code has never run, `~/.claude` and `~/.claude.json` do not exist yet and the jail will not start: run `claude` (or `npx -y @anthropic-ai/claude-code@latest`) once on the host first.

The command must already be installed on the host in a path the jail can see (your `mise` tools, `~/.local/bin`, …): the toolchain binds are mostly read-only, so `npm install -g` and friends have to run outside the jail. A tool that keeps state in its own home directory needs a `--bind-try` line in the whitelist, as [open-code-review](https://github.com/alibaba/open-code-review) has for `~/.opencodereview`; otherwise what it writes there is lost when the jail exits.

---

## What happens under the hood?

`ai-bwrap` builds a single `bwrap` invocation that does `--unshare-all` and then re-adds only the network (`--share-net`). It read-only-binds the system directories the CLIs actually need (`/usr`, `/lib`, `/etc/ssl/certs`, `/etc/resolv.conf`, …) and read-write-binds **only** the current project plus a short whitelist (`~/.claude`, `~/.claude.json`, `~/.gemini`, roborev config, the npm and Go caches, the LadybugDB extension cache, among others; the `--bind` lines in `ai-sandbox.sh` are the full list). It does **not** bind `/etc` wholesale or your whole `$HOME` — anything not on the list simply doesn't exist inside the jail.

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
