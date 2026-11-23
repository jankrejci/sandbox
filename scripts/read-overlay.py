"""Read the sandbox overlay and print the settings it carries.

The overlay lives in the operator's home, outside the checkout, so a
session can read it and cannot edit its own sandbox. It has no key for a
bind, a host or an environment variable, so it cannot widen what the
sandbox reaches. Each size it sets is held at or below the ceiling the
caller passes in, and the user it names changes who the sandbox runs as
and nothing it reaches.

Usage: read-overlay.py <file> <tmp ceiling MiB> <shm ceiling MiB>

Prints one `key=value` line per setting the file carries: `user`,
`tmpfs_size` and `shm_size`, the sizes in bytes. An absent file prints
nothing. An unknown key or a bad value is an error, because the operator
wrote the file for a reason and a silent default would hide the mistake.
"""

import re
import sys
import tomllib

MIB = 1024 * 1024
USER_NAME = re.compile(r"[a-z_][a-z0-9_-]*")
# The limit keys, each with the name it is printed under.
LIMITS = {"tmp_size_mb": "tmpfs_size", "shm_size_mb": "shm_size"}


def fail(path, message):
    print(f"sandbox overlay {path}: {message}", file=sys.stderr)
    sys.exit(1)


def load(path):
    try:
        with open(path, "rb") as f:
            return tomllib.load(f)
    except FileNotFoundError:
        sys.exit(0)
    except OSError as e:
        fail(path, e.strerror)
    except tomllib.TOMLDecodeError as e:
        fail(path, str(e))


def main():
    path = sys.argv[1]
    ceilings = dict(zip(LIMITS, (int(sys.argv[2]), int(sys.argv[3]))))
    data = load(path)

    for key in data:
        if key not in ("user", "limits"):
            fail(path, f"unknown key {key}")
    limits = data.get("limits", {})
    if not isinstance(limits, dict):
        fail(path, "[limits] must be a table")
    for key in limits:
        if key not in LIMITS:
            fail(path, f"unknown key limits.{key}")

    for key, printed in LIMITS.items():
        value = limits.get(key)
        if value is None:
            continue
        if not isinstance(value, int) or isinstance(value, bool) or value <= 0:
            fail(path, f"limits.{key} must be a positive whole number of megabytes")
        if value > ceilings[key]:
            fail(path, f"limits.{key} must not be more than {ceilings[key]}")
        print(f"{printed}={value * MIB}")

    user = data.get("user")
    if user is not None:
        if not isinstance(user, str) or not USER_NAME.fullmatch(user):
            fail(path, "user must be a user name")
        print(f"user={user}")


main()
