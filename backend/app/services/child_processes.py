"""Short-lived child commands the backend owns, so none outlives it.

`subprocess.run` gave the backend no handle on a running command. A Ming
install runs `uv` for up to an hour; when the app quit mid-install the backend
exited (or was killed after its grace period) and `uv` was reparented to
launchd, still downloading gigabytes. It also inherited fd 0, which is the
app's IPC listening socket, and the IPC token through the environment.

Commands started here get /dev/null for stdin, their own process group (so the
whole tree, including anything `uv` spawns, can be signalled at once), an
environment without backend secrets, and are tracked until they finish so
shutdown and the parent watchdog can kill them.
"""

from __future__ import annotations

import os
import signal
import subprocess
import threading
from collections.abc import Mapping

# Secrets only the backend itself may hold. Child processes never need them.
SECRET_ENVIRONMENT_KEYS = frozenset({"VOQORA_IPC_TOKEN"})

_live: set[subprocess.Popen] = set()
_lock = threading.Lock()


def scrubbed_environment(environment: Mapping[str, str]) -> dict[str, str]:
    return {k: v for k, v in environment.items() if k not in SECRET_ENVIRONMENT_KEYS}


def _kill_group(process: subprocess.Popen) -> None:
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


def run(
    command: list[str], *, env: Mapping[str, str], timeout: float
) -> subprocess.CompletedProcess:
    """`subprocess.run(capture_output=True, text=True)`, but owned and killable."""
    process = subprocess.Popen(
        command,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        env=scrubbed_environment(env),
        start_new_session=True,
    )
    with _lock:
        _live.add(process)
    try:
        try:
            stdout, stderr = process.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            _kill_group(process)
            process.communicate()
            raise
        return subprocess.CompletedProcess(command, process.returncode, stdout, stderr)
    finally:
        with _lock:
            _live.discard(process)


def kill_all() -> int:
    """Kill every running child command's process group. Returns how many."""
    with _lock:
        running = [p for p in _live if p.poll() is None]
    for process in running:
        _kill_group(process)
    return len(running)
