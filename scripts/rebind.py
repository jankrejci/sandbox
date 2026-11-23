"""Keep the protected git paths read-only for the life of a session.

The sandbox holds each protected path read-only with a bind mount on
it. A host git command that rewrites a config renames a new file over
the old one, which detaches that mount in every other namespace and
leaves the new file writable from inside. This watches the directories
that hold the protected paths and binds each replacement read-only
again as it lands.

Usage: rebind.py <protected path>...   (bwrap's status stream on stdin)

It runs outside the namespace, as the user the sandbox runs as. bwrap
writes the host pid of the session's first process to its status
descriptor, which is stdin here, and closes it when the session ends,
which ends this too. stderr is the terminal the session draws on, so
nothing is written there unless the session is stopped.

How it gets in: the mount namespace belongs to the user namespace bwrap
made first, and the session runs one user namespace deeper, because
that is how --disable-userns works. No process stays in the outer one,
so it is reached as the parent of the session's own. Its owner is the
user this runs as, which gives this process every capability there. The
session holds none.

What it refuses. A replacement is bound again only when it is certain
that the host made it:

- A file the sandbox user owns is the session's own. When the sandbox
  runs as the operator, a host git command makes a file with that same
  owner, so the two cannot be told apart and the session is stopped.
- A file the sandbox user can write is refused whoever owns it: the
  session could fill it and rename it into place in the moment before
  the bind returns. The launcher gives each git directory a default ACL
  under which a file the operator's git makes is read-only to the
  sandbox user, so a host replacement passes.
- A file with a second name is refused, because git writes a new file
  with only one.
- A write in place is refused, because git replaces these files and
  never writes them, so the write came from the session or from an
  editor on the host, and the two cannot be told apart.

Each refusal kills the session and names the path, because the file now
on disk is one the operator has to inspect before their next git
command. So does any failure here: a session left unwatched is the hole
this closes.
"""

import ctypes
import json
import os
import re
import select
import signal
import struct
import sys
import time
from fcntl import ioctl

NS_GET_PARENT = 0xB702
CLONE_NEWNS = 0x00020000
CLONE_NEWUSER = 0x10000000
MS_RDONLY = 0x1
MS_REMOUNT = 0x20
MS_BIND = 0x1000
IN_MODIFY = 0x2
IN_MOVED_TO = 0x80
IN_CREATE = 0x100
IN_ONLYDIR = 0x1000000
WATCH_MASK = IN_MODIFY | IN_MOVED_TO | IN_CREATE | IN_ONLYDIR
INOTIFY_EVENT = struct.Struct("iIII")
# Room for a burst: one git command raises many events at once.
EVENT_BUFFER_BYTES = 64 * 1024
SETUP_POLL_SECONDS = 0.01
INSPECT = "Examine that file before you run git on the host"

libc = ctypes.CDLL(None, use_errno=True)


class Refused(Exception):
    """The watcher cannot keep a path protected."""


def syscall(result, what):
    if result < 0:
        raise Refused(f"{what}: {os.strerror(ctypes.get_errno())}")
    return result


def read_session_pid():
    """The session's pid, from the first status object that carries one."""
    while line := sys.stdin.readline():
        pid = json.loads(line).get("child-pid")
        if pid is not None:
            return pid
    # bwrap ended before it started a session.
    sys.exit(0)


def parent_userns(pid):
    """A descriptor on the parent of the user namespace of a process."""
    fd = os.open(f"/proc/{pid}/ns/user", os.O_RDONLY)
    try:
        return ioctl(fd, NS_GET_PARENT)
    finally:
        os.close(fd)


def wait_for_mounts(pid):
    """Wait until bwrap has built the mounts of the session.

    bwrap reports the pid before it makes a single mount, and makes the
    session's nested user namespace after the last one. So the mounts
    are done once the parent of the session's user namespace is no
    longer the namespace this process runs in.
    """
    own = os.stat("/proc/self/ns/user")
    while True:
        parent = parent_userns(pid)
        st = os.fstat(parent)
        os.close(parent)
        if (st.st_dev, st.st_ino) != (own.st_dev, own.st_ino):
            return
        time.sleep(SETUP_POLL_SECONDS)


def enter_namespaces(pid):
    """Join the user namespace that owns the session's mounts, then the mounts."""
    mounts = os.open(f"/proc/{pid}/ns/mnt", os.O_RDONLY)
    syscall(
        libc.setns(parent_userns(pid), CLONE_NEWUSER),
        "cannot enter the user namespace of the sandbox",
    )
    syscall(libc.setns(mounts, CLONE_NEWNS), "cannot enter the mount namespace of the sandbox")


def read_only_mount_points(mountinfo):
    """The read-only mount points of the session.

    The kernel builds the content at each read, so a file opened from
    the host's /proc before the namespaces were entered still reads the
    mounts as they stand now.
    """
    points = set()
    mountinfo.seek(0)
    for line in mountinfo:
        fields = line.split()
        if "ro" in fields[5].split(","):
            points.add(re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), fields[4]))
    return points


def bind_read_only(path):
    """Bind a path onto itself, read-only.

    The remount keeps the flags the new bind carries, because the kernel
    locks nosuid and nodev on a mount the namespace took from the host
    and refuses a remount that would clear them. The statvfs flags carry
    the same values as the mount flags.
    """
    raw = path.encode()
    syscall(libc.mount(raw, raw, None, MS_BIND, None), f"cannot bind {path}")
    flags = os.statvfs(path).f_flag | MS_REMOUNT | MS_BIND | MS_RDONLY
    syscall(libc.mount(None, raw, None, flags, None), f"cannot make {path} read-only")


def protect_again(path, runs_as_operator):
    """Bind a replaced path read-only again, if the host is who replaced it."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return
    if st.st_uid == os.getuid():
        if runs_as_operator:
            raise Refused(
                f"{path} was replaced, and the sandbox runs as the operator, so the watcher "
                f"cannot tell the session from a git command on the host. {INSPECT}"
            )
        raise Refused(f"the session replaced {path}. {INSPECT}")
    if os.access(path, os.W_OK):
        raise Refused(
            f"{path} was replaced by a file the session can write, so the watcher cannot "
            f"tell whether the session filled it. {INSPECT}"
        )
    if not os.path.isdir(path) and st.st_nlink > 1:
        raise Refused(f"{path} was replaced by a file with a second name. {INSPECT}")
    bind_read_only(path)


def watch(pid, protected):
    # Whether the sandbox runs as the owner of the home, read before the
    # namespaces change what the home looks like.
    runs_as_operator = os.stat(os.path.expanduser("~")).st_uid == os.getuid()

    wait_for_mounts(pid)
    mountinfo = open(f"/proc/{pid}/mountinfo")
    enter_namespaces(pid)

    inotify = syscall(libc.inotify_init1(os.O_CLOEXEC), "cannot start inotify")
    watched = {}
    for path in protected:
        parent, name = os.path.split(path)
        wd = syscall(
            libc.inotify_add_watch(inotify, parent.encode(), WATCH_MASK),
            f"cannot watch {parent}",
        )
        watched[(wd, name)] = path

    # A path replaced between the start of bwrap and the watches gets no
    # event, so it is bound here. The mounts are read after the watches
    # exist, so a replacement after this read raises one.
    mounted = read_only_mount_points(mountinfo)
    mountinfo.close()
    for path in protected:
        if path not in mounted:
            protect_again(path, runs_as_operator)

    while True:
        ready, _, _ = select.select([inotify, sys.stdin], [], [])
        if sys.stdin in ready and not sys.stdin.readline():
            return
        if inotify not in ready:
            continue
        buffer = os.read(inotify, EVENT_BUFFER_BYTES)
        offset = 0
        while offset < len(buffer):
            wd, mask, _, length = INOTIFY_EVENT.unpack_from(buffer, offset)
            start = offset + INOTIFY_EVENT.size
            name = os.fsdecode(buffer[start : start + length].rstrip(b"\0"))
            offset = start + length
            path = watched.get((wd, name))
            if path is None:
                continue
            if mask & IN_MODIFY:
                raise Refused(f"{path} was written in place. {INSPECT}")
            protect_again(path, runs_as_operator)


def main():
    # Every failure stops the session, not only the expected ones. The
    # session is held by a pidfd, which names that one process and never
    # a later one with the same pid.
    pidfd = None
    try:
        pid = read_session_pid()
        pidfd = os.pidfd_open(pid)
        watch(pid, sys.argv[1:])
    except Exception as e:
        if pidfd is None:
            print(f"rebind: {e}. The watcher did not start.", file=sys.stderr)
            sys.exit(1)
        try:
            signal.pidfd_send_signal(pidfd, signal.SIGKILL)
        except ProcessLookupError:
            print(f"rebind: {e}. The session had already ended.", file=sys.stderr)
            sys.exit(1)
        print(f"rebind: {e}. The watcher stopped the session.", file=sys.stderr)
        sys.exit(1)


main()
