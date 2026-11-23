# The allowlist proxy: what a session may reach and on which ports.
# Every byte that leaves the sandbox passes this one filter and lands in
# one log, which is the whole account of a session's egress.
{
  pkgs,
  name,
}:
let
  inherit (pkgs) lib;
in
{
  # What every session may reach whichever agent it runs: the nix binary
  # cache, and the two hosts cargo downloads from.
  coreHosts = [
    "cache.nixos.org"
    "index.crates.io"
    "static.crates.io"
  ];

  # The allowlist as tinyproxy reads it: one extended regular expression
  # per line, anchored at both ends so a name matches only itself and a
  # pattern matches a whole host and nothing longer. FilterDefaultDeny
  # in the config turns it from a blocklist into an allowlist.
  # Arguments: the agent name, the hostnames, the patterns.
  mkFilter =
    agentName: hosts: patterns:
    pkgs.writeText "${name}-${agentName}-proxy-filter" (
      lib.concatMapStrings (p: "^${p}$\n") (map lib.escapeRegex hosts ++ patterns)
    );

  # The loopback port the proxy variables name inside the sandbox.
  port = 3128;

  # The host loopback port range tinyproxy listens on, one port per
  # checkout. It sits above the kernel's ip_local_port_range, which ends
  # at 60999 by default, so no outgoing connection can hold the port a
  # session is about to take.
  hostPortBase = 61000;
  hostPortCount = 1000;

  # Every listener on either side of the namespace sits on loopback.
  loopback = "127.0.0.1";
  loopback6 = "::1";

  # The ports the proxy admits CONNECT tunnels to. ConnectPort takes a
  # port and not a host, so each one opens on every host the filter
  # admits. TLS is always open; ssh opens only when the sandbox declares
  # an ssh host.
  tlsPort = 443;
  sshPort = 22;

  # The idle limit on an established tunnel. Closing an idle one cleanly
  # keeps a client from finding it dead at reuse.
  idleTimeoutSeconds = 600;

  # How long the session program waits for a proxy to bind. One that has
  # not bound by then failed, so the wait is short enough to report.
  startTimeoutSeconds = 5;
}
