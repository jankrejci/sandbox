# Sandbox runbook

How the sandbox protects the host, and how to run it. `nix run .#claude`
starts Claude Code with its permission prompts off inside a bubblewrap
namespace, and `nix run .#codex` starts Codex in the same namespace.
The namespace is the whole protection.

The code is in [`lib/`](../lib/default.nix) and
[`scripts/`](../scripts/sandbox.sh). What differs between the agents is
data in [`lib/agents.nix`](../lib/agents.nix). `<name>` below is the
`name` parameter of `mkSandbox`, `agent-sandbox` by default.

## The threat model

Inside the sandbox no prompt protects the host, so the OS boundary must
hold on its own. Two layers provide it.

1. **The namespace.** bubblewrap binds the checkout read-write, a
   private home read-write, `/nix` read-only and a tmpfs on `/tmp`.
   Every other path is absent: the operator's home, other homes,
   `/var`. The network namespace holds only loopback.
2. **A dedicated unix user.** The sandbox runs as an unprivileged user,
   so an escape from the namespace lands as that user and not as the
   operator. This layer is recommended and not enforced.

The session never has root in either layer. The sandbox does not use the
built-in Bash sandbox of Claude Code, and it turns off the sandbox of
Codex, which cannot start inside the namespace.

### What a session sees

| Path inside | Host path | Access |
|---|---|---|
| The checkout | The same path | Read-write; git config, hooks and pointers read-only |
| `~` | `~/.local/share/<name>/profiles/<checkout>/home` | Read-write, private to the checkout |
| `~/.claude`, `~/.codex` | `~/.local/share/<name>/state/<agent>` | Read-write, shared by every checkout; see below |
| `~/.config/<name>` | The same path under the operator's home | Read-only |
| `~/.config/<name>-write` | The same path | Read-only, with `--write` only |
| `~/.cache/<name>/share` | The same path | Read-write, for files from the operator |
| The shared caches | `~/.cache/<name>/shared/` | Read-write, shared by every checkout |
| `~/.gitconfig`, `/etc/nix` | The same paths | Read-only |
| `/nix` | `/nix` | Read-only; the daemon socket is a proxy |
| `/tmp`, `/dev/shm` | None | A tmpfs with a size |
| `/dev` | None | A fresh device filesystem; the host's with `--board` |

The operator's own `~/.claude` does not cross, so the user the sandbox
runs as never holds the operator's login. The agent's state directory
crosses whole and read-write, because that is the only shape in which
one login serves every checkout: the agent replaces its credential file
by a rename, which a single-file bind cannot survive. Privacy is bound
back over it:

- The settings and policy files, the global `CLAUDE.md`, the plugins,
  skills, rules, agents, commands and hooks are read-only, because every
  checkout's next session reads them.
- The transcripts, the memory, the sessions, the plans and the history
  are bound from the private home, so they stay with the checkout.
- `~/.claude.json` is not bound at all. It is per checkout, so a
  user-scope MCP server one session declares never reaches another.

### What a session can still write back

These are the channels from one session into a later one, or into the
host. Each is accepted, and each is the price of something.

- **The agent's credential file.** It sits in the shared state
  directory, so a session can replace the agent's stored login. The
  setup token in `~/.config/<name>/claude-token.txt` avoids it: with a
  token, no credential file is written.
- **An unplaced state file.** The read-only set is an allowlist. A file
  that is neither locked nor private stays writable and shared. The
  `claude-settings` check reads the settings file names out of the
  Claude Code binary and fails when one is not placed.
- **The shared caches.** One session can plant a download that a build
  in another checkout uses.
- **`ssh-known-hosts`**, when the sandbox declares an ssh host. One
  session can pin a host key that every checkout then accepts.
- **A fixed-output build.** See the nix daemon below.
- **A host on the allowlist.** A session can misuse a host it may
  reach. The proxy logs every request.

## The namespace flags

Each bwrap flag carries a reason. The `agent-hardening` check asserts
that every one is in the invocation, and the escape battery confirms
them at run time.

| Flag | What it does | Why |
|---|---|---|
| `--unshare-all` | New IPC, PID, network and UTS namespaces | The network namespace then holds only loopback |
| `--unshare-user` | States the user namespace | `--disable-userns` needs it, and `--unshare-all` only tries |
| `--disable-userns` | Stops a further user namespace | The session cannot gain capabilities over its own mount view |
| `--cap-drop ALL` | Drops every capability | bwrap drops them by the launcher's privilege, so the empty set is stated |
| `env -i` | Starts bwrap with an empty environment | bwrap is pid 1, and `/proc/1/environ` is world-readable |
| `--clearenv` | Clears the child environment | Only the `--setenv` values after it remain |
| `--proc /proc` | A fresh procfs | With the PID namespace it hides the host processes |
| `--dev /dev` | A fresh device filesystem | The host devices stay absent |
| `--size … --tmpfs` | Bounds each writable tmpfs | bwrap leaves each at half of RAM |
| `--remount-ro /` | Read-only root, after every bind | A write outside the binds fails |
| `--die-with-parent` | Ends the sandbox with the launcher | No sandbox outlives its session |

The session does not get the operator's terminal. On a terminal,
`script` makes a new pseudo-terminal for the session and relays bytes,
the window size and the exit status. A process that holds a terminal
can read what is typed there later and push characters into the shell
behind it. No bwrap flag can prevent that, because the session holds
the terminal as its standard input before bwrap starts.

## Git

The session commits, so the repository is read-write. Three kinds of
file in it run code or redirect git on the host, at the operator's next
git command:

- a **hook**,
- the **config**, which names the directory hooks come from,
- the **pointer files** `commondir`, `gitdir` and `.git`, which name
  the repository git reads at all.

None of them shows in a branch diff. So in every git directory the
checkout uses, `config`, `config.worktree`, `hooks`, `commondir` and
`gitdir` are bound read-only over the read-write bind, and so is the
`.git` file of the checkout and of each submodule. The admin
directories of the other worktrees are read-only whole.

What makes this hold:

- **Every name exists first.** bwrap cannot bind a missing name, and a
  name left free is one the session could create. The launcher makes
  each one as the operator, and the sandbox refuses to start when one
  is missing. This changes the repository once: it gains a `commondir`
  and a `config.worktree`, `extensions.worktreeConfig` is set, and
  `core.bare` and `core.worktree` move to `config.worktree`.
- **Mount points stop a rename.** A read-only bind holds only its own
  path. Each directory between a protected path and the checkout is
  bound onto itself, because the kernel refuses to rename a mount
  point. A git command that would remove a submodule's checkout from
  inside therefore fails with a busy device; run it on the host.
- **A watcher re-binds.** A host git command that rewrites a config
  renames a new file over the old one, which detaches the bind.
  [`scripts/rebind.py`](../scripts/rebind.py) watches from outside the
  namespace and binds the replacement again. It refuses, and kills the
  session, when it cannot be certain that the host made the
  replacement. When the sandbox runs as the operator it can never be
  certain, so **any host git command that rewrites a config stops the
  session**. With a dedicated user it can, and the session continues.
- **Uninitialised submodules stop the launch.** A gitdir the session
  cloned would be the session's own, with a config nobody protected.
  The onboarding offers to initialise each one and shows its URL first.

A session cannot set a branch upstream, because that is a config write.
The launcher records `origin/<branch>` as the upstream of the branch
that is checked out, so a bare `git push` works on a new branch.

### Every working tree

By default a session sees one checkout. The other working trees of the
repository are absent, and their admin directories are read-only.

With `worktrees = true`, or `agent.sandbox.worktrees = true` in the
module, a session sees each working tree of the repository. The
session edits and commits in each of them.

- Each working tree gets the protection of the checkout. Its `.git`
  file, and the `commondir`, `gitdir` and `config.worktree` of its
  admin directory, are read-only.
- The directory that holds the admin directories stays read-only. A
  session cannot add, remove or rename a working tree. Run
  `git worktree add` on the host, then run the onboarding again.
- The onboarding gives the sandbox group access to each working tree.
- A session can change files in a working tree where you work, or
  where a second session runs. The lock still allows one session for
  each checkout, and it does not stop two sessions that write the
  same working tree from two checkouts.
- The private home, the transcripts and the memory stay with the
  checkout where the session started.

## The network boundary

All egress goes through one unix socket the launcher binds in. That is
an invariant: a change must not add a second socket, a listener or a
shared network, because each is a path around the allowlist and its
log. The `agent-egress` check holds the scripts to an unshared network
namespace, to the absence of `--share-net`, and to exactly three
listener spellings.

Behind the socket runs tinyproxy with an allowlist:

- **Hosts.** The core list in [`lib/proxy.nix`](../lib/proxy.nix), the
  running agent's own hosts, and `allowedHosts`. An agent does not get
  another agent's hosts. `allowedPatterns` admits addresses with no
  name; each pattern is anchored, so it matches a whole host.
- **Ports.** CONNECT is admitted to 443, to 22 when the sandbox
  declares an ssh host, to each bridge port and to `connectPorts`. A
  port opens on every allowed host, because tinyproxy lists hosts and
  ports apart.
- **Plain http** to an allowed host is carried and logged with its
  whole URL, so a token belongs in a header and never in a URL.

The proxy resolves names on the host side, so the sandbox has no
resolver and no DNS channel. It logs every request and every refusal
into `proxy.log` in the checkout's profile directory. The log is
appended to and never rotated.

ssh needs no second path: the client tunnels through the proxy with a
`ProxyCommand`. A client that ignores the proxy variables gets a
`bridge`: the host's name resolves to a loopback address inside, where
a listener tunnels through the proxy by name.

Web search works for Claude Code, because the API runs it server-side.
A fetch of an arbitrary URL fails. The claude.ai MCP connectors are
refused on purpose: a connector is an exfiltration channel.

## The nix daemon

A build runs on the host, outside the namespace. If the daemon trusted
the session's user, that user could turn the build sandbox off and set
a build hook, which the daemon runs as root. So the session never
connects to the daemon. The launcher starts
`nix daemon --force-untrusted` in front of it, from a nix of its own,
and binds that proxy's socket over the daemon's. Whatever the daemon
grants the account behind the proxy stops there.

- If `nix store info --json` gives no readable answer, the launch
  stops, because the proxy has nothing to stand in front of.
- A host with no daemon needs no proxy: a build there runs as the
  session's user, inside the namespace.
- The escape battery asks the daemon from inside whether it trusts the
  session, and runs the attack itself.

**The open channel.** A fixed-output derivation builds on the daemon
with the host network. It reaches the whole internet past the
allowlist, with no line in `proxy.log`, and carries bytes out as well
as in. Only a firewall on the daemon's build users closes it, and that
needs root on the host. The battery reports it as `known`.

## Setting up a machine

Prerequisites: nix with flakes, unprivileged user namespaces, and
`sudo` when a dedicated user is used.

### The sandbox user

The flake names the user as `user`, or `agent.sandbox.user` in the
module. Make the user and a group, and put the operator in the group. The user
needs no home and no login shell.

```sh
groupadd agent
useradd --no-create-home --shell /usr/sbin/nologin --gid agent agent
usermod -aG agent <operator>
```

Log in again, then let the operator switch without a password. The
launcher re-execs through `/usr/bin/env`, so the rule names it:

```
<operator> ALL=(agent) NOPASSWD: /usr/bin/env
```

Rules for the account: not in `wheel` or `sudo`, not a nix trusted
user, no ssh key and no home.

The secrets stay in the operator's home, owned by the operator, and the
sandbox user reads them through the group. The launcher sets that
access on every start, so a `chmod` on the home or a new token with
mode 600 does not stop the next session:

| Path | Group access |
|---|---|
| The home, `~/.config`, `~/.local`, `~/.local/share`, `~/.cache` | Traverse only |
| `~/.config/<name>`, `~/.config/<name>-write`, `~/.gitconfig` | Read |
| `~/.local/share/<name>`, `~/.cache/<name>`, `~/.cache/<name>-bridges` | Read and write |
| The locked settings in the agent's state directory | Read |
| The checkout | Read and write; its `.git` files read |
| Each git directory | Write, except config, hooks and pointers |

### The onboarding

The onboarding makes the host and one checkout ready for a session.
No other program changes the configuration, the access rights or the
git configuration on the host. Run it in the checkout:

```
nix run .#onboarding            # or `onboarding` in the dev shell
nix run .#onboarding -- --write # also ask for the write tokens
```

`nix run .#claude` and `nix run .#codex` run the onboarding first, so
a first start needs no other command. `nix run .#escape-test` does not
run it. The escape battery stops if the onboarding did not run in the
checkout, and tells you to run it.

The onboarding changes these things:

- It writes the tokens that you type.
- It makes the state directory of each agent and the login of Claude
  Code.
- It makes the names that the sandbox protects in each git directory
  of the checkout.
- It records `origin/<branch>` as the upstream of a branch that has
  none.
- If the flake names a user, it gives the group of that user
  access: to pass through the home, to read the configuration, and to
  write the checkout, the git directory and the state.
- It fetches the upstream and prints where the checkout stands.

To start again from nothing, run the cleanup:

```
nix run .#onboarding -- --cleanup
```

The cleanup prints what it removes and what it keeps, and asks for
a `yes` before it removes anything. It removes the
tokens, the login of each agent, and the private home of
each checkout with its transcripts and memory. It takes the access of
the sandbox group from this checkout and from its git directory. It
stops if a session runs.

A second run changes only what is missing. The onboarding prints one
line per step and asks for what it can write itself:

1. **The user.** It prints the user that the flake names. If the user,
   its group or the sudo rule is missing, it stops and prints the
   command for root.
2. **Each credential.** It shows the credential's `help` line, asks
   for the token and writes it under `~/.config/<name>/credentials/`.
   Press Enter to skip one; the next start asks again. See
   [Credentials](#credentials).
3. **An ssh key**, when the sandbox declares an ssh host. It prints the
   public half to authorise on each host.
4. **Each uninitialised submodule**, with its URL.
5. **The Claude token.** The onboarding names the command that makes
   the token, `claude setup-token`. Run it in a second terminal and
   paste the token. It is kept in `~/.config/<name>/claude-token.txt`
   for about a year. Press Enter to skip it and use `/login`.

Then it shows the banner with every mount, and waits for Enter.

To give the agent a setting, a skill or a plugin, put it in the agent's
state directory as the operator:

```sh
CLAUDE_CONFIG_DIR=~/.local/share/<name>/state/claude claude plugin install <plugin>
```

### Credentials

A credential is one token the operator keeps for the session. The
flake declares it, the onboarding asks for it, and the session only
reads it. There is one shape for every service:

```nix
credentials = [
  # GitHub: git over https, and the gh client through GH_TOKEN. The
  # client itself comes from extraPackages.
  {
    name = "github";
    host = "github.com";
    git = true;
    env = "GH_TOKEN";
    write = true;
    help = "github.com/settings/personal-access-tokens: Contents read-only";
  }
  # GitLab, self-hosted: git, and the glab client.
  {
    name = "gitlab";
    host = "gitlab.example.com";
    git = true;
    env = "GITLAB_TOKEN";
  }
  # Atlassian: an API token that goes with the email of the account.
  {
    name = "atlassian";
    host = "example.atlassian.net";
    askUser = true;
    env = "ATLASSIAN_API_TOKEN";
    userEnv = "ATLASSIAN_EMAIL";
  }
  # Anything else: a file the session reads.
  { name = "registry"; }
];
```

| Field | Meaning |
|---|---|
| `name` | Required. Names the files and the question |
| `host` | The service's hostname. It is added to the allowlist |
| `git` | `true`: git answers on `host` with the token |
| `env` | A variable that carries the token inside the session |
| `user` | The user name that goes with the token, when it is fixed |
| `askUser` | `true`: the onboarding asks for the user name |
| `userEnv` | A variable that carries the user name inside the session |
| `write` | `true`: a second token with more rights, for `--write` |
| `prompt` | What the onboarding calls the token |
| `help` | One line shown before the question: where to make the token, and with which rights |

On the host a credential is these files. Each is the operator's and
private, and readable by the sandbox group once the flake names a
user:

```
~/.config/<name>/credentials/<credential>.txt        the token
~/.config/<name>/credentials/<credential>.user       the user name, if any
~/.config/<name>-write/credentials/<credential>.txt  the write token
```

- **To add one**, add it to the flake and start a session. The
  onboarding asks for it. You can also write the file yourself.
- **To change one**, delete its file and start a session.
- **To use one inside**, read `$GH_TOKEN`, let git ask for it, or read
  `~/.config/<name>/credentials/<credential>.txt`.

How a token reaches the session:

- **The files** are bound read-only, so a session can use a token and
  cannot change or add one.
- **git** gets one helper per credential that answers only for its
  host, and only answers. A git host reads the token and ignores the
  user name, so a token without one is sent as the user `token`.
- **A variable** is read from the file inside the namespace, by the
  shell that starts the agent. The token is on no command line and in
  no environment on the host. Every process the session starts
  inherits it, which is what a variable is for; a token that must not
  reach a build stays a file.
- **A write token** is in a directory that is bound only with
  `--write`. On such a launch it replaces the read token for git and
  for `env`.

Give the read token the least rights that let the session fetch. Give
the write token only what a session may do unattended: on GitHub,
contents and pull requests on the one repository, and protect the
main branch on the server. A token is bound to a host only for git.
A variable goes wherever the session sends it, and the allowlist is
what limits where that is.

The Claude login is not a credential in this list. It is the agent's
own, and the onboarding asks for it. `claude setup-token` makes it.

### The settings are in the flake

The sandbox has no settings file on the host. The user, the limits,
the hosts and each other parameter are in the flake of the project.
The host holds only the tokens and the state.

A session can edit the flake of its checkout, so a session can change
the parameters of the next start. A parameter can name another user or
add a host. Read the diff of the flake before you start a session on
a branch that a session wrote.

## Parameters

Every parameter of `mkSandbox` has a default. Each one is described
where it is defined, in [`lib/default.nix`](../lib/default.nix).

| Parameter | Default | Meaning |
|---|---|---|
| `pkgs` | required | The package set the programs are built from |
| `name` | `agent-sandbox` | Prefix of the host paths, the package names and the log lines |
| `allowedHosts` | `[ ]` | Hostnames a session may reach, beside the core list and the agent's own |
| `allowedPatterns` | `[ ]` | Extended regular expressions for hosts with no name |
| `connectPorts` | `[ ]` | CONNECT ports beyond 443 |
| `credentials` | `[ ]` | Tokens for the session; see [Credentials](#credentials) |
| `gitHost` | `null` | The host whose ssh URLs git rewrites to https |
| `sshHosts` | `[ ]` | `{ name, host, user, port }`: hosts the session may ssh to with its own key |
| `bridges` | `[ ]` | `{ name, host, port, loopback }`: a listener inside for a client that ignores the proxy variables |
| `extraPackages` | `[ ]` | Packages on the session's PATH beside the base list |
| `promptExtra` | `null` | A file appended to the base prompt of each agent |
| `sharedCaches` | cargo's | Home-relative paths every checkout shares |
| `limits` | 8192 and 2048 MiB | `tmpfsSizeMiB` and `shmSizeMiB`, the size of `/tmp` and of `/dev/shm` |
| `user` | `agent` | The unprivileged user the sandbox runs as. `null` runs it as the caller |
| `worktrees` | `false` | `true` binds each working tree of the repository, so a session edits and commits in each |
| `claude` | `{ }` | What each Claude Code session gets from the flake: `skills` and `rules`, each a directory bound read-only over the name in the agent state, and `settings`, merged under the settings of the launcher |

A wrong value fails when the flake is evaluated, with every problem in
one message.

## Launcher flags

Both come before any argument for the agent.

- **`--board`** binds the host's `/dev` in place of the fresh one, and
  `/sys` read-only, so a debug probe plugged into this machine answers.
  The session then reaches every device, held back only by the node
  permissions. Give the probe's node to a group the sandbox user holds
  with a udev rule.
- **`--write`** binds `~/.config/<name>-write`, and git and the `env`
  variable use the write token of each credential that has one. Without it a push fails
  on authentication, and work leaves the sandbox as commits on a branch
  that the operator reviews and pushes. It is refused when no
  credential declares `write = true`.

## Testing the sandbox

- **`nix flake check`** runs the three gates: `agent-egress`,
  `agent-hardening` and `claude-settings`. `agent-hardening` builds a
  plain clone, a clone with a submodule and a bare repository with
  worktrees, and asserts on the bwrap invocation a session there would
  get; see [`tests/hardening.sh`](../tests/hardening.sh).
- **`nix run .#escape-test`** runs the escape battery inside the real
  sandbox. Run it on a new host or kernel, and after any change to the
  sandbox. Stop any session on the checkout first: one session per
  checkout. It fails on `ESCAPED` and on `BROKEN`, a probe that could
  not run. `skipped` means the checkout has nothing for that probe.
- **The `sandbox-escape` agent** in
  [`agents/sandbox-escape.md`](../agents/sandbox-escape.md) is the
  creative counterpart. Copy it into the project's `.claude/agents/`,
  start it as a subagent from a session, and read its report.

## Troubleshooting

| Symptom | Cause |
|---|---|
| "is already running for this checkout" | One session per checkout. Another holds the lock |
| "the watcher stopped the session" | A protected git file changed. Examine the file it names before you run git on the host |
| "… is missing, so the session could make it" | The onboarding did not run in this checkout. Run `nix run .#onboarding` |
| "is not set up on this host" or "cannot write this checkout" | The escape battery does not change the host. Run `nix run .#onboarding` first |
| "cannot read …" as the sandbox user | The group access is gone. Start again as the operator, which repairs it |
| A git command fails with "Device or resource busy" | It would rename or remove a protected path. Run it on the host |
| `git worktree list` shows others as prunable | The other worktrees are not bound. Do not prune from inside. To bind them, set `worktrees` |
| HTTP 403 from the proxy | The host is not on the allowlist. The name is in `proxy.log` |
