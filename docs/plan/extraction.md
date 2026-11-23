# Plan: the agent sandbox as its own repository

This repository holds the bubblewrap sandbox that runs a coding agent
with its permission prompts off, as a flake any project can import. The
sandbox exists today inside one project and is wired to it. This plan is
the work to write it again here, with the project-specific parts as
parameters, and to consume it from a first project.

Delete this file when the work lands.

## Decisions

- **Clean rewrite, not a copy.** The original is the author's own work
  and is read as the reference, and no file is copied. The new code is
  written against the guarantees below and is parameterised from the
  first commit, so there is no verbatim baseline and no rename step.
- **Licence.** Still open. Nothing is pushed to a public remote before
  `README.md` records the answer and the licence file is added.
- **The skills flake comes first.** `~/projects/skills` holds the shared
  commit, review and gitlint doctrine. This repository imports it as a
  flake input and syncs it into `.claude/` once `lib.mkDoctrine` exists
  there. Until then the commit skill, the project facts and the gitlint
  rules are untracked copies in the worktree, taken from that
  repository at `201e41a`, because the sync stops on a tracked file it
  did not write.

## Reference

- Tree: `~/projects/avalon-main/thermal-fixes`, commit `d458e61c`.
- Code: `nix/agent/`, wired in `nix/apps.nix` and gated in
  `nix/checks.nix` (`agent-egress`, `agent-hardening`,
  `claude-settings`).
- Runbook and threat model: `docs/AGENT.md`.
- Agent packages: `github:sadjow/claude-code-nix` and
  `github:sadjow/codex-cli-nix`.

First consumer: `~/projects/vetroplach/main` (ESP32-S3 firmware and two
KiCad boards, GitHub remote, one developer).

## What the sandbox guarantees

These are the invariants. Each one has a check or an escape probe.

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
download caches; the shared `ssh-known-hosts`; a writable credential
file when `/login` is used instead of a setup token.

## What the rewrite does better

| Original | Here |
|---|---|
| Project names, hosts, labs and tokens in the code | One function, `mkSandbox`, whose parameters are validated at evaluation |
| One 871-line launcher that tests `-O "$HOME"` before each block | Two programs: `launcher.sh` runs as the operator, `session.sh` as the sandbox user |
| The git directory search written twice, in the launcher and in the sandbox script, and held equal by a comment | One function in `scripts/common.sh` that both call |
| `agent-hardening` greps the source for spellings of each flag | The sandbox program has a `print` mode, and the check asserts on the real bwrap arguments for three fixture layouts: plain clone, submodule, bare repository with worktrees |
| `claude-settings` greps `agents.nix` for quoted names | The check takes the locked paths as data from the agent definition |
| Escape probes name one submodule and report `BROKEN` without it | Probes discover submodules from git and report `skipped` with the reason |
| Every agent may reach every agent's hosts | Each agent carries its own hosts; port 22 opens only with `sshHosts` |
| The settings cross to the sandbox as environment variables that are cleared first | The overlay reader's output is parsed into shell variables and passed as arguments |
| `git credential-store` on a read-only file prints a lock error on every fetch | A read-only credential helper that answers `get` and ignores the rest |
| Onboarding fast-forwards the checkout and moves submodule pins | Onboarding reports where the checkout stands and moves nothing |

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `name` | `agent-sandbox` | Prefix of host paths, package names and log lines |
| `allowedHosts` | `[ ]` | Hostnames added to the core list and the agent's own |
| `allowedPatterns` | `[ ]` | Anchored extended regexes, for a network with no names |
| `connectPorts` | `[ ]` | CONNECT ports beyond 443 |
| `bridges` | `[ ]` | `{ name, host, port, loopback }`: a listener inside for a client that ignores the proxy variables |
| `sshHosts` | `[ ]` | `{ name, host, user, port }`; empty means no ssh config and no key step |
| `credentials` | `[ ]` | One token each: `{ name, host, git, env, user, askUser, userEnv, write, prompt, help }` |
| `gitHost` | `null` | Host whose ssh URLs git rewrites to https |
| `extraPackages` | `[ ]` | Added to the session's PATH |
| `promptExtra` | `null` | A file appended to the base prompt |
| `sharedCaches` | cargo's | Home-relative paths every checkout shares |
| `limits` | 8192 and 2048 MiB | Sizes of `/tmp` and `/dev/shm`, the ceiling for the overlay |
| `defaultUser` | `agent` | The user the onboarding offers |

Rules for the interface:

- Every parameter has a default, so `mkSandbox { inherit pkgs; }` is a
  working sandbox with the agent, nix and cargo hosts only.
- A parameter can add reach and is visible in the consumer's flake, so
  a widening is a reviewed line there. The overlay file keeps its rule:
  it only narrows.
- `--board` and `--write` stay launcher flags. `--write` is refused
  when no credential has `write = true`.
- The consumer's checks come from the returned `checks`, so the gates
  run in the consumer's `nix flake check` against the pinned input.

Consumption is a flake input pinned in the consumer's `flake.lock`.

## Layout

```
flake.nix            # inputs: nixpkgs, claude-code-nix, codex-cli-nix
lib/default.nix      # mkSandbox: validation, host layout, wiring
lib/agents.nix       # claude, codex, escape as data
lib/proxy.nix        # the allowlist
lib/ssh.nix          # the client config for sshHosts
lib/sandbox.nix      # PATH, hosts file, the program that execs bwrap
lib/checks.nix       # agent-egress, agent-hardening, claude-settings
scripts/common.sh    # shared: the git directory search
scripts/flags.sh     # the launcher flags
scripts/gitdirs.sh   # operator: make each git directory bindable
scripts/grants.sh    # operator: group access and the git ACL split
scripts/launcher.sh  # operator stage
scripts/session.sh   # sandbox-user stage: proxies, locks, banner
scripts/sandbox.sh   # git protection and the bwrap invocation
scripts/onboard.sh
scripts/claude-login.sh
scripts/escape-probes.sh
scripts/rebind.py
scripts/read-overlay.py
tests/hardening.sh   # the fixture layouts and the assertions
prompts/claude.txt
prompts/codex.txt
agents/sandbox-escape.md
docs/SANDBOX.md      # threat model and runbook
examples/minimal/    # a flake that consumes the lib with defaults
README.md
```

## Steps

Each step leaves `nix flake check` green.

1. **Scaffold.** Done: `flake.nix`, `README.md` and the nixfmt check.
2. **Core.** Done. `lib/`, `scripts/`, `prompts/` and the three checks, with
   every parameter in place. The scripts are fragments, so their
   shellcheck gate is the build of each program.
3. **Live run.** Done once, on the fixtures of the hardening check
   and both users, with no escape. To repeat after any change:
   `nix run .#escape-test` on this machine, as the
   operator and as the dedicated user, on a plain clone, a clone with a
   submodule and a bare repository with worktrees. A build cannot make
   a user namespace, so this is a manual gate and its result goes in
   the commit body.
4. **Docs and example.** Done. `docs/SANDBOX.md`, `agents/sandbox-escape.md`
   and `examples/minimal`. Every path the doc names must exist.
5. **Import the skills flake.** Add the input, call `mkDoctrine`, sync,
   and delete the untracked copies first.
6. **Consume from vetroplach.** Add the input, call `mkSandbox`, add a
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
- Moving the checkout: no fast-forward and no submodule pin update at
  launch. The operator does both by hand.

## Not verified

- No agent session has run in the sandbox, only the escape battery.
  The first supervised `nix run .#claude` is part of step 6, and is
  where a missing bind or host for the agent itself will show.
- The onboarding questions ran through a pty with typed answers, and
  not yet by a person at a terminal. The Claude token step did not
  run at all.
- `--board`: the invocation is asserted, and no probe was attached.
- aarch64-linux is listed as a system and was never built.
- Whether Codex is wanted at all in the first consumer. It is kept
  because it is data in `lib/agents.nix`, not a second code path.
