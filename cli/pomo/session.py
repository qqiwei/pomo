"""Session handling: start, inspect and stop the single running session."""

from __future__ import annotations

import os
import sqlite3
import subprocess
import sys
import time
import uuid
from datetime import datetime, timedelta
from pathlib import Path
from typing import Optional

from . import config, db
from .duration import fmt_minutes
from .i18n import pad, tr

RUNNING_ID = "running_id"
RUNNING_PID = "running_pid"
PKG_ROOT = str(Path(__file__).resolve().parent.parent)
LABEL_WIDTH = 10  # defaults; the live values are in the settings table
PROGRESS_WIDTH = 24
KILL_GRACE_SECONDS = 3.0


class AlreadyRunning(RuntimeError):
    def __init__(self, info: dict):
        super().__init__("a session is already running")
        self.info = info


def pid_alive(pid: int) -> bool:
    """True when ``pid`` exists and still belongs to a pomo process."""
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    # The pid may have been recycled by an unrelated process.
    try:
        out = subprocess.run(
            ["ps", "-p", str(pid), "-o", "command="],
            capture_output=True,
            text=True,
            timeout=5,
        ).stdout
    except Exception:  # noqa: BLE001 - ps is a heuristic only
        return True
    return "pomo" in out


def _clear(conn: sqlite3.Connection) -> None:
    db.clear_running_session(conn)
    conn.commit()


def get_running(conn: sqlite3.Connection) -> Optional[dict]:
    """Return info about the running pomo, or None. Stale state is cleaned up."""
    data = db.get_running_session(conn)
    if not data:
        return None
    pid = int(data.get("pid") or 0)
    if pid and not pid_alive(pid):
        _clear(conn)
        return None
    try:
        return _build_info(data, pid or None)
    except (KeyError, ValueError, TypeError):
        _clear(conn)
        return None


def _build_info(data: dict, pid: Optional[int]) -> dict:
    started = db.parse_iso(data["at"])
    elapsed = max(0.0, (db.now() - started).total_seconds() / 60.0)
    target = float(data.get("minutes") or 0.0)
    flow = target <= 0
    if flow:
        remaining = None
        progress = None
    else:
        elapsed = min(elapsed, max(target, 0.0))
        remaining = max(0.0, target - elapsed)
        progress = 1.0 if target <= 0 else min(1.0, elapsed / target)
    return {
        "id": data["id"],
        "at": started,
        "minutes": target,
        "tag": data.get("tag"),
        "mark": data.get("mark"),
        "pid": pid,
        "flow": flow,
        "elapsed": elapsed,
        "remaining": remaining,
        "progress": progress,
    }


def progress_bar(ratio: float, width: int = PROGRESS_WIDTH) -> str:
    filled = int(round(max(0.0, min(1.0, ratio)) * width))
    return "█" * filled + "░" * (width - filled)


def _row(label: str, value: str, width: int = LABEL_WIDTH) -> str:
    return f"  {pad(label, width)}{value}"


def format_running(
    info: dict,
    header: Optional[str] = None,
    label_width: int = LABEL_WIDTH,
    progress_width: int = PROGRESS_WIDTH,
) -> str:
    """Shared renderer used by ``pomo`` (no args), duplicate starts and ``-k``."""
    if info.get("flow"):
        lines = [
            header or tr("running.flow_header"),
            _row(tr("running.elapsed"), tr("running.elapsed_value", value=info["elapsed"]), label_width),
            _row(tr("running.started"), info["at"].strftime("%Y-%m-%d %H:%M:%S"), label_width),
        ]
        if info.get("tag"):
            lines.append(_row("tag", str(info["tag"]), label_width))
        if info.get("mark"):
            lines.append(_row("mark", str(info["mark"]), label_width))
        if info.get("pid"):
            lines.append(_row("pid", str(info["pid"]), label_width))
        return "\n".join(lines)

    lines = [
        header or tr("running.header"),
        _row(
            tr("running.target"),
            tr(
                "running.target_value",
                short=fmt_minutes(info["minutes"]),
                exact=info["minutes"],
            ),
            label_width,
        ),
        _row(tr("running.elapsed"), tr("running.elapsed_value", value=info["elapsed"]), label_width),
        _row(tr("running.remaining"), fmt_minutes(info["remaining"]), label_width),
        _row(tr("running.started"), info["at"].strftime("%Y-%m-%d %H:%M:%S"), label_width),
        _row(
            tr("running.progress"),
            f"[{progress_bar(info['progress'], progress_width)}] {info['progress'] * 100:5.1f}%",
            label_width,
        ),
    ]
    if info.get("tag"):
        lines.append(_row("tag", str(info["tag"]), label_width))
    if info.get("mark"):
        lines.append(_row("mark", str(info["mark"]), label_width))
    if info.get("pid"):
        lines.append(_row("pid", str(info["pid"]), label_width))
    return "\n".join(lines)


def _spawn_runner(pomo_id: str) -> subprocess.Popen:
    log_file = db.log_path()
    log_file.parent.mkdir(parents=True, exist_ok=True)

    env = dict(os.environ)
    env["PYTHONPATH"] = PKG_ROOT + (os.pathsep + env["PYTHONPATH"] if env.get("PYTHONPATH") else "")

    handle = open(log_file, "a", encoding="utf-8")
    try:
        proc = subprocess.Popen(
            [sys.executable, "-m", "pomo", "_run", pomo_id],
            stdin=subprocess.DEVNULL,
            stdout=handle,
            stderr=handle,
            cwd=PKG_ROOT,
            env=env,
            start_new_session=True,  # detach: survives closing the terminal
            close_fds=True,
        )
    finally:
        handle.close()
    return proc


def start(
    conn: sqlite3.Connection,
    minutes: float,
    tag: Optional[str] = None,
    mark: Optional[str] = None,
    flow: bool = False,
) -> dict:
    """Store the running session in ``runtime``, then launch the detached runner."""
    running = get_running(conn)
    if running:
        raise AlreadyRunning(running)

    pomo_id = str(uuid.uuid4())
    now = db.now()
    target = 0.0 if flow else float(minutes)
    data = {
        "id": pomo_id,
        "at": db.iso(now),
        "minutes": target,
        "tag": tag or None,
        "mark": mark or None,
        "pid": 0,
    }
    db.ensure_tag(conn, tag)
    db.ensure_mark(conn, mark)
    db.set_running_session(conn, data)
    conn.commit()
    try:
        proc = _spawn_runner(pomo_id)
    except Exception:
        db.clear_running_session(conn)
        conn.commit()
        raise
    data["pid"] = proc.pid
    db.set_running_session(conn, data)
    conn.commit()

    info = _build_info(data, proc.pid)
    if not flow:
        info["end_at"] = info["at"] + timedelta(minutes=float(minutes))
    return info


def _terminate(pid: int, grace: float = KILL_GRACE_SECONDS) -> None:
    """Signal the runner *and* its notification child (same process group)."""
    try:
        os.killpg(pid, 15)
    except ProcessLookupError:
        return
    except OSError:
        try:
            os.kill(pid, 15)
        except ProcessLookupError:
            return
    deadline = time.time() + grace
    while time.time() < deadline and pid_alive(pid):
        time.sleep(0.05)
    if pid_alive(pid):
        try:
            os.killpg(pid, 9)
        except OSError:
            try:
                os.kill(pid, 9)
            except ProcessLookupError:
                pass


def kill(conn: sqlite3.Connection, done: bool = True) -> Optional[dict]:
    """Terminate the running session and record its actual elapsed minutes.

    ``done=True`` records the session as completed; ``done=False`` discards it
    from statistics while keeping the real duration in the record.  Both fixed
    pomodoros and flows go through the same path.
    """
    running = get_running(conn)
    if not running:
        return None

    pid = running.get("pid") or 0
    if pid:
        _terminate(pid, config.get_float(conn, "kill_grace_seconds"))

    minutes = db.elapsed_minutes(running["at"])
    target_minutes = float(running.get("minutes") or 0.0)
    flow = bool(running.get("flow"))
    if done:
        db.record_session(
            conn,
            running["id"],
            running["at"],
            minutes,
            running.get("tag"),
            running.get("mark"),
            flow=flow,
            target_minutes=target_minutes if not flow else 0.0,
        )
    running["minutes"] = minutes
    running["elapsed"] = minutes
    running["done"] = 1 if done else 0

    _clear(conn)
    return running


def format_started(info: dict, label_width: int = LABEL_WIDTH) -> str:
    if info.get("flow"):
        lines = [
            tr("start.flow_header"),
            _row(tr("start.started"), info["at"].strftime("%Y-%m-%d %H:%M:%S"), label_width),
        ]
        hint = tr("start.flow_pid_hint")
    else:
        lines = [
            tr("start.header"),
            _row(tr("start.target"), fmt_minutes(info["minutes"]), label_width),
            _row(tr("start.end"), info["end_at"].strftime("%Y-%m-%d %H:%M:%S"), label_width),
        ]
        hint = tr("start.pid_hint")

    if info.get("tag"):
        lines.append(_row("tag", str(info["tag"]), label_width))
    if info.get("mark"):
        lines.append(_row("mark", str(info["mark"]), label_width))
    lines.append(
        _row(
            "pid",
            tr("start.pid_value", pid=info["pid"], hint=hint),
            label_width,
        )
    )
    return "\n".join(lines)
