"""Run one agent and be sure that it, and everything it started, is over afterwards. Used by pr-loop and flow.

Agents start their shell commands in sessions of their own, so ending the agent's process group is not enough: a build or
a simulator run would go on and write into the next try. This module follows the whole family with `ps` and keeps it in a
file, so the next start can also end what a killed runner left behind.
"""
import json
import os
import signal
import subprocess
import time


class TimeOver(Exception):
    pass


def processes():
    """pid -> (parent, start time). The start time tells a process from a later one with the same number."""
    out = subprocess.run(["ps", "-axo", "pid=,ppid=,stat=,lstart="], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.decode("utf-8", "replace")
    table = {}
    for line in out.splitlines():
        parts = line.split(None, 3)
        if len(parts) == 4 and not parts[2].startswith("Z"):  # a zombie has ended, only nobody has read its exit code
            table[int(parts[0])] = (int(parts[1]), parts[3].strip())
    return table


def grow(family, table):
    """Add every living descendant of the living members. A child stays in the family when its parent ends."""
    alive = {pid for pid, started in family.items() if table.get(pid, (0, ""))[1] == started}
    while True:
        new = {pid for pid, (parent, _) in table.items() if parent in alive and pid not in alive}
        if not new:
            return alive
        alive |= new
        family.update({pid: table[pid][1] for pid in new})


def end(family):
    for _ in range(20):
        alive = grow(family, processes()) - {os.getpid()}
        if not alive:
            return
        for pid in alive:
            try:
                os.kill(pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
        time.sleep(0.05)


def end_leftover(record):
    """End the family that a killed runner left in `record`."""
    try:
        with open(record, encoding="utf-8") as f:
            family = {int(pid): started for pid, started in json.load(f).items()}
    except (OSError, ValueError, AttributeError):
        return
    end(family)
    os.remove(record)


def stop_on_signals():
    """launchctl unload, logout and `kill` send these: leave through `finally`, so the agent ends with its runner."""
    def leave(number, _frame):
        raise SystemExit(128 + number)
    for number in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(number, leave)


def run(command, record, seconds, cwd=None, env=None, output=None, check=lambda: None):
    """Return the exit code. Raises TimeOver when time runs out; `check` may raise to end the agent early."""
    end_leftover(record)
    process = subprocess.Popen(command, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT if output else None,
                               start_new_session=True)
    family, over, look = {}, time.monotonic() + seconds, 0
    try:
        while process.poll() is None:
            if time.monotonic() >= look:
                table = processes()
                if process.pid in table:
                    family[process.pid] = table[process.pid][1]
                known = len(family)
                grow(family, table)
                if len(family) != known or not look:
                    with open(record + ".new", "w", encoding="utf-8") as f:
                        json.dump(family, f)
                    os.replace(record + ".new", record)
                look = time.monotonic() + 1
            check()
            if time.monotonic() > over:
                raise TimeOver()
            time.sleep(0.05)
        return process.returncode
    finally:
        end(family)
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
        process.wait()
        if os.path.exists(record):
            os.remove(record)
