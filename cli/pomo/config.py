"""User tunables, stored as rows of the sqlite ``settings`` table.

pomo has no config file and no command line flags for tuning: every knob is a
``settings`` row whose default is inserted the first time the database is
opened.  That makes the settings visible and editable with plain sqlite3::

    sqlite3 "$(pomo filepath)" "SELECT key, value FROM settings"
    sqlite3 "$(pomo filepath)" "UPDATE settings SET value = 14 WHERE key = 'lookup_days'"

The ``meta`` table is separate: it holds runtime state only (``running_id`` /
``running_pid``) and is emptied when no session is running.

Reads never fail: a missing, empty or unparseable value falls back to the
default, and numbers are clamped to their allowed range (``INT_LIMITS`` /
``FLOAT_LIMITS``).
"""

from __future__ import annotations

import sqlite3
from typing import Mapping, Optional, Sequence

from . import db

# key -> default value, exactly as stored in settings.value
DEFAULTS: Mapping[str, str] = {
    # state assumed before the first recorded switch
    "initial_state": "vacation",
    # split workday into workday/weekend by calendar in state breakdowns
    "split_weekends": "1",
    # default window for `pomo days` when no range token is given, in days
    "lookup_days": "7",
    # `pomo days` also prints the days histogram from this many days on
    "histogram_min_days": "14",
    # longest accepted session duration, in minutes
    "max_duration_minutes": "1440",
    # background runner poll interval, in seconds
    "poll_seconds": "5",
    # seconds the runner gets to exit before SIGKILL when stopping a session
    "kill_grace_seconds": "3",
    # label column width of the running/started panels
    "label_width": "10",
    # width of the running progress bar
    "progress_bar_width": "24",
    # width of the share bar in `pomo days`
    "share_bar_width": "18",
}

INT_LIMITS = {
    "label_width": (0, 40),
    "progress_bar_width": (4, 120),
    "share_bar_width": (4, 120),
}

FLOAT_LIMITS = {
    "lookup_days": (0.1, 3650.0),
    "histogram_min_days": (0.0, 3650.0),
    "max_duration_minutes": (1.0, 10080.0),
    "poll_seconds": (0.1, 3600.0),
    "kill_grace_seconds": (0.0, 60.0),
}


def ensure_defaults(conn: sqlite3.Connection) -> None:
    """Insert the default of every key that is not in ``settings`` yet.

    Existing rows are never overwritten, so user edits survive every command.
    A deleted key simply comes back with its default on the next open.
    """
    conn.executemany(
        "INSERT INTO settings(key, value) VALUES(?, ?) ON CONFLICT(key) DO NOTHING",
        list(DEFAULTS.items()),
    )


def set_value(conn: sqlite3.Connection, key: str, value: str) -> None:
    """Write one setting (the caller decides when to commit)."""
    conn.execute(
        "INSERT INTO settings(key, value) VALUES(?, ?) "
        "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        (key, str(value)),
    )


def _raw(conn: sqlite3.Connection, key: str) -> Optional[str]:
    row = conn.execute("SELECT value FROM settings WHERE key = ?", (key,)).fetchone()
    return None if row is None else row["value"]


def _text(conn: sqlite3.Connection, key: str) -> str:
    value = _raw(conn, key)
    if value is None or not value.strip():
        return DEFAULTS.get(key, "")
    return value.strip()


def get_str(conn: sqlite3.Connection, key: str) -> str:
    return _text(conn, key)


def _clamp(value: float, low: Optional[float], high: Optional[float]) -> float:
    if low is not None:
        value = max(value, low)
    if high is not None:
        value = min(value, high)
    return value


def get_int(conn: sqlite3.Connection, key: str) -> int:
    default = int(DEFAULTS.get(key, "0"))
    try:
        value = int(float(_text(conn, key)))
    except ValueError:
        return default
    low, high = INT_LIMITS.get(key, (None, None))
    return int(_clamp(value, low, high))


def get_float(conn: sqlite3.Connection, key: str) -> float:
    default = float(DEFAULTS.get(key, "0"))
    try:
        value = float(_text(conn, key))
    except ValueError:
        return default
    low, high = FLOAT_LIMITS.get(key, (None, None))
    return _clamp(value, low, high)


def get_bool(conn: sqlite3.Connection, key: str) -> bool:
    default = DEFAULTS.get(key, "0").strip().lower() in {"1", "true", "yes", "on"}
    value = _text(conn, key).strip().lower()
    if value in {"1", "true", "yes", "on"}:
        return True
    if value in {"0", "false", "no", "off"}:
        return False
    return default


def get_choice(conn: sqlite3.Connection, key: str, choices: Sequence[str]) -> str:
    value = _text(conn, key)
    if value in choices:
        return value
    default = DEFAULTS.get(key)
    return default if default in choices else choices[0]


def peek(key: str, default: Optional[str] = None) -> Optional[str]:
    """Read one raw value without creating the database.

    Opens the existing file read-only and silently gives up when it is absent,
    so querying a setting never creates or modifies the database.
    Databases from before the settings/meta split still keep tunables in
    ``meta``; that fallback is read-only because the migration runs on open.
    """
    try:
        uri = db.db_path().resolve().as_uri() + "?mode=ro"
        conn = sqlite3.connect(uri, uri=True)
    except (sqlite3.Error, OSError):
        return default
    try:
        try:
            row = conn.execute(
                "SELECT value FROM settings WHERE key = ?", (key,)
            ).fetchone()
            if row is None:
                for table in ("runtime", "meta"):
                    try:
                        row = conn.execute(
                            f"SELECT value FROM {table} WHERE key = ?", (key,)
                        ).fetchone()
                    except sqlite3.Error:
                        continue
                    if row is not None:
                        break
        except sqlite3.Error:
            try:
                row = conn.execute(
                    "SELECT value FROM meta WHERE key = ?", (key,)
                ).fetchone()
            except sqlite3.Error:
                row = None
    except sqlite3.Error:
        return default
    finally:
        conn.close()
    return row[0] if row is not None else default
