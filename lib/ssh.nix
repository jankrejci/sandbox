# The sandbox's own ssh identity and the client config that carries it
# to the declared hosts through the proxy. A session reaches a host over
# the same socket as everything else, with a key of its own and no
# other key in reach. With no host declared, nothing here is used.
{
  pkgs,
  name,
  proxy,
  sshHosts,
  # The config dir under the home, bound read-only, so the session can
  # use the key and cannot rewrite it.
  configDir,
  # The data dir, which the sandbox user writes. The two files the
  # session program writes live here.
  dataDir,
}:
let
  # Where the client records each host key on first contact. It is the
  # one ssh path the session writes, and every checkout shares it.
  knownHosts = "${dataDir}/ssh-known-hosts";
in
{
  enable = sshHosts != [ ];

  inherit knownHosts;

  # The key directory. The session program offers whatever keys it
  # holds.
  keyDir = "${configDir}/ssh";

  # Where the session program writes the finished config. The client
  # refuses a config its caller does not own, and a store path inside
  # the namespace belongs to nobody, so it is written as the sandbox
  # user.
  configFile = "${dataDir}/ssh-config";

  hostNames = map (h: h.name) sshHosts;

  # The config with the identities still to fill in, at the marker line.
  # The client speaks CONNECT itself through socat, so ssh opens no
  # listener and no second path out, and every connection is in the
  # proxy log by name. `~` expands from the sandbox's password file to
  # the private home.
  configTemplate = pkgs.writeText "${name}-ssh-config" (
    pkgs.lib.concatMapStringsSep "\n" (h: ''
      Host ${h.name}
        HostName ${h.host}
        Port ${toString h.port}
        User ${h.user}
      @IDENTITIES@
        IdentitiesOnly yes
        UserKnownHostsFile ~/${knownHosts}
        StrictHostKeyChecking accept-new
        ProxyCommand socat - PROXY:${proxy.loopback}:%h:%p,proxyport=${toString proxy.port}
    '') sshHosts
  );
}
