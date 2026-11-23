# Plan: extract the agent sandbox into this repository

This repository will hold the bubblewrap sandbox that runs a coding
agent with its permission prompts off, as a flake any project can
import. The code exists today inside one project and is wired to it.
This plan is the work to lift it out, cut the project-specific parts
into parameters, and consume it from a first project.

Delete this file when the work lands.

## Source

- Tree: `~/projects/avalon-main/thermal-fixes`, commit `d458e61c`
  (`origin/master` on 2026-11-23).
- Code: `nix/agent/` (about 3,400 lines), wired in `nix/apps.nix`
  lines 383 to 430 and gated in `nix/checks.nix` (`agent-egress`,
  `agent-hardening`, `claude-settings`).
- Runbook and threat model: `docs/AGENT.md`.
- Red-team subagent: `.claude/agents/sandbox-escape.md`.
- Flake inputs it uses: `github:sadjow/claude-code-nix` and
  `github:sadjow/codex-cli-nix`, each on its own nixpkgs pin.

First consumer: `~/projects/vetroplach/main` (ESP32-S3 firmware and two
KiCad boards, GitHub remote, one developer).

## Blocker to settle before any code is copied

The source lives in the private half of a work repository, under a GPL
`COPYING`, and the files in `nix/agent/` carry no licence header of
their own. Whether this code may be published in a personal GitHub
repository, and under which licence, is not decided. Until it is:

- Do not push copied source to a public remote.
- Record the answer in `README.md` and add the licence file in the same
  commit that first adds source.

If the answer is no, the fallback is a clean rewrite from the design in
"What the sandbox guarantees" below, not a copy.

## What the sandbox guarantees

These are the invariants the extraction must keep. Each one has a
source check or an escape probe today, and must keep one.

1. **Mount namespace.** The checkout and a private home are read-write,
   `/nix` is read-only, `/tmp` and `/dev/shm` are bounded tmpfs, and
   every other host path is absent. Flags: `--unshare-all`,
   `--unshare-user`, `--disable-userns`, `--cap-drop ALL`, `env -i`,
   `--clearenv`, `--remount-ro /`, `--die-with-parent`.
2. **Own terminal.** `script` gives the session a new pty, so it cannot
   push input into the operator's shell.
3. **One egress path.** The network namespace is empty. A tinyproxy
   allowlist behind one unix socket carries everything and logs every
   request and refusal per checkout. No `--share-net`, no second
   listener.
4. **Untrusted nix daemon.** The session reaches the daemon only
   through `nix daemon --force-untrusted`, bound over the daemon
   socket.
5. **Git cannot run session code on the host.** The `config`, `hooks`,
   `commondir` and `config.worktree` of every git directory the
   checkout uses are read-only, other worktrees' admin directories are
   read-only, and `rebind.py` re-binds a protected file a host git
   command replaces, and stops the session if the session wrote it.
6. **Login isolation.** The operator's `~/.claude` never crosses. The
   agent has its own state directory shared by every checkout, with
   settings, plugins, skills and hooks bound back read-only and session
   state private to the checkout.
7. **Optional dedicated user.** The launcher re-execs as an
   unprivileged user named in the overlay and repairs group access on
   each start.
8. **Opt-in widening only by launcher flag.** `--board` binds the
   host `/dev` and `/sys`; `--write` binds a second credential
   directory. The overlay file can lower limits and name the user, and
   cannot add a bind, a host or a variable.

Known and accepted channels, to keep documented: a fixed-output
derivation fetches through the daemon past the allowlist; the shared
cargo download caches; the shared `ssh-known-hosts`; a writable
credential file when `/login` is used instead of a setup token.

## What is project-specific today

| Where | What | Becomes |
|---|---|---|
| Everywhere | The `avalon-agent` prefix in paths, package names and log lines | `name` parameter; default `agent-sandbox` |
| `proxy.nix` | GitLab, Atlassian, Braiins, lab hosts, the `10.36` network, the `192.168` pattern | `allowedHosts` and `allowedPatterns`; the core keeps only the agent, nix and cargo hosts |
| `proxy.nix`, `default.nix`, `sandbox.nix` | probe-rs and SCPI ports from `bench`, one socat bridge per lab | `connectPorts` list and a `bridges` list (`{ name, host, port, loopback }`), both empty by default |
| `default.nix`, `onboard.sh` | `gitHost`, GitLab token files, Atlassian token files, the write variants | A `credentials` list: `{ name, file, writeFile ? null, prompt, kind = "git" \| "basic" }`; `gitHost` optional |
| `ssh.nix`, `onboard.sh` | Lab registry from `nuc/labs.nix`, `agent-<host>-bmm-lab` key, `nuc/nuc.nix` hints | `sshHosts` list, empty by default; with it empty no key step runs and no ssh config is written |
| `onboard.sh`, `avalon-agent.sh`, `escape-probes.sh` | Submodule init, pin and branch steps; probes that name `ubos-main` | Discover submodules from git; run the steps and probes only when one exists |
| `claude-prompt.txt`, `codex-prompt.txt` | Lab, GitLab and Jira paragraphs | A generic base prompt plus a `promptExtra` file from the consumer |
| `sandbox.nix` | `packages` on PATH | Base list plus `extraPackages` |
| `default.nix` | Cargo shared cache directories | `sharedCaches` list; cargo entries stay the default |
| `docs/AGENT.md` | Lab key, Atlassian, bench and write-token sections | Core runbook here; project sections stay with the project |

Nothing in `rebind.py` or `read-overlay.py` is project-specific beyond
names.

## Target layout

```
flake.nix            # inputs: nixpkgs, claude-code-nix, codex-cli-nix
lib/default.nix      # mkSandbox: the one entry point
lib/agents.nix       # claude, codex, escape as data
lib/proxy.nix
lib/ssh.nix
lib/sandbox.nix
lib/checks.nix       # agent-egress, agent-hardening, claude-settings
scripts/launcher.sh  # was avalon-agent.sh
scripts/sandbox.sh
scripts/onboard.sh
scripts/escape-probes.sh
scripts/rebind.py
scripts/read-overlay.py
prompts/claude.txt
prompts/codex.txt
agents/sandbox-escape.md
docs/SANDBOX.md      # threat model and runbook, was docs/AGENT.md
examples/minimal/    # a flake that consumes the lib with defaults
README.md
```

## The interface

One function, exported as `lib.mkSandbox`, returning apps and checks:

```nix
sandbox.lib.mkSandbox {
  inherit pkgs;
  name = "vetroplach-agent";          # paths, package names, log lines
  allowedHosts = [ "github.com" ... ]; # appended to the core list
  allowedPatterns = [ ];               # anchored regexes, e.g. a LAN
  connectPorts = [ ];                  # beyond 443 and 22
  bridges = [ ];
  sshHosts = [ ];
  credentials = [ ];
  gitHost = "github.com";              # ssh-to-https rewrite; optional
  extraPackages = [ ];
  promptExtra = ./agent-prompt.txt;    # optional
  limits = { tmpfsSizeMiB = 8192; shmSizeMiB = 2048; };
}
# => { apps = { claude, codex, escape-test }; checks = { ... }; }
```

Rules for the interface:

- Every parameter has a default, so `mkSandbox { inherit pkgs; }` is a
  working sandbox with the agent, nix and cargo hosts only.
- A parameter can add reach and is visible in the consumer's flake, so
  a widening is a reviewed line there. The overlay file keeps its rule:
  it only narrows.
- `--board` and `--write` stay launcher flags. `--write` is refused
  when no credential has a `writeFile`.
- The consumer's checks come from the returned `checks`, so the
  egress and hardening gates run in the consumer's `nix flake check`
  against the source in the pinned input.

Consumption is a flake input pinned in the consumer's `flake.lock`. A
git submodule is possible and not planned: it would put the sandbox
source inside the read-write checkout, and needs flake submodule
support and a gitlink discipline the source project had to gate.

## Steps

Each step is one branch-sized change that leaves `nix flake check`
green.

1. **Scaffold.** `flake.nix`, `README.md` with the licence answer,
   nixfmt and shellcheck checks, gitlint config. No sandbox code.
2. **Import verbatim.** Copy `nix/agent/`, the three checks and
   `docs/AGENT.md` unchanged into the layout above, with the source
   commit hash in the commit body. This commit is the baseline that
   later diffs are read against. It does not need to evaluate.
3. **Rename.** Replace the `avalon-agent` prefix with the `name`
   parameter everywhere, including the host layout
   (`~/.config/<name>`, `~/.local/share/<name>`, `~/.cache/<name>`).
4. **Parameterise the network.** `allowedHosts`, `allowedPatterns`,
   `connectPorts`, `bridges`. Remove `labs` and `bench`. Rewrite the
   `agent-egress` check: it counts listener spellings, and the count
   changes when the per-lab bridge becomes a generic one.
5. **Parameterise credentials and ssh.** The `credentials` list drives
   both `onboard.sh` and the binds. GitHub is the tested case: a
   fine-grained token in the `store` helper file. Remove the Atlassian
   special case.
6. **Make submodules optional.** Onboarding, the git-directory
   protection and the escape probes work on a repository with none,
   on one with a submodule, and on a bare-repository-plus-worktrees
   layout (the layout of both the source project and vetroplach).
7. **Prompts and docs.** Generic base prompts, `promptExtra`, and
   `docs/SANDBOX.md` cut down to the core. Every path the doc names
   must exist.
8. **Example and escape run.** `examples/minimal` builds in
   `nix flake check`. Run `nix run .#escape-test` from it on this
   machine and record the result in the commit body; a build cannot
   create a user namespace, so this is a manual gate.
9. **Consume from vetroplach.** Add the input, call `mkSandbox`, add a
   short section to its `CLAUDE.md`, run the escape battery there, and
   run one supervised session that builds the firmware and runs the
   DRC check.

## Done means

- `nix run .#claude` in `examples/minimal` and in vetroplach starts a
  session that can build and commit, and cannot read `~/.ssh`,
  `~/.claude` or another checkout.
- `nix run .#escape-test` reports no `ESCAPED` line in both.
- `grep -ri 'avalon\|ubos\|braiins\|gitlab\|atlassian\|bmm'` over this
  repository finds nothing outside this plan and commit history.
- The egress, hardening and settings checks pass in the consumer's
  `nix flake check`.

## Vetroplach as the first consumer

What it needs from the interface, to check the design against:

- Hosts: `github.com`, `api.github.com`, `codeload.github.com`,
  `objects.githubusercontent.com`, `raw.githubusercontent.com`,
  `doc.rust-lang.org`, `docs.rust-embedded.org`, `docs.espressif.com`.
  Part search hosts for JLCPCB and LCSC are a later, separate decision.
- No `bridges`, no `sshHosts`, no `connectPorts`.
- One credential: a GitHub fine-grained token, read-only by default,
  with a write variant limited to contents and pull requests.
- `--board` for the ESP32-S3 USB-JTAG probe. The host needs a udev rule
  that gives the probe node to a group the sandbox user holds.
- KiCad: `kicad-cli` runs headless inside the namespace through the
  project's own dev shell, so the sandbox carries no KiCad. The KiCad
  GUI stays outside; binding a display socket would be a second path
  out of the namespace and is out of scope.
- The host already has an `agent` group and user from the source
  project. A new `name` means a new config directory and one
  onboarding run; the old directories are left alone.

## Not in scope

- macOS. bubblewrap is Linux only.
- A firewall for the daemon's fixed-output build channel. It needs
  root on the host.
- The bench, lab and remote-probe machinery of the source project.
- Agents other than Claude Code and Codex.

## Not verified

- Nothing here was built. The split between generic and specific code
  comes from reading `default.nix`, `proxy.nix`, `agents.nix`,
  `ssh.nix`, the head of `sandbox.nix`, the prompts, `docs/AGENT.md`
  and a grep of the scripts. `launcher.sh` (871 lines), `sandbox.sh`
  (427) and `onboard.sh` (589) were not read line by line, so step 2's
  baseline is where hidden coupling will show.
- Whether the `claude-settings` check, which reads settings file names
  out of the Claude Code binary, works unchanged against the current
  `claude-code-nix` release.
- Whether Codex is wanted at all in the first consumer. It is kept
  because it is data in `agents.nix`, not a second code path.
