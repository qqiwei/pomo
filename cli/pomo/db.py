"""SQLite storage layer for pomo.

The database lives outside the repository (see :func:`db_path`) so that it is
never part of the git history.  It holds seven tables:

``pomos``    one row per completed session (id/at/minutes/tag/mark/days_done)
``days``     per-day, per-hour minute buckets (day/hour/minutes)
``tags``     distinct tags (tag/aggregated: folded into days yet?)
``marks``    distinct marks (mark/aggregated: folded into days yet?)
``states``   state transitions (since/state)
``settings`` user tunables declared in :mod:`pomo.config` (seeded on open)
``runtime``  transient state: the running session (JSON) and pending tag/mark
"""

from __future__ import annotations

import json
import os
import sqlite3
import sys
import time
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Iterable, Optional

APP_NAME = "pomo"
TIME_FMT = "%Y-%m-%dT%H:%M:%S"

#: Reserved value for ``--delete`` filters: it means the real ``NULL`` column,
#: so a session can never use the literal string ``null`` as a tag or mark.
NULL_TOKEN = "null"


def is_null_token(value: object) -> bool:
    """True when ``value`` is the reserved ``null`` word (case insensitive)."""
    return isinstance(value, str) and value.strip().lower() == NULL_TOKEN


SCHEMA = """
CREATE TABLE IF NOT EXISTS pomos (
    id        TEXT PRIMARY KEY,
    at        TEXT NOT NULL,
    minutes   REAL NOT NULL,
    tag       TEXT,
    mark      TEXT,
    days_done INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS days (
    day     TEXT NOT NULL,
    hour    INTEGER NOT NULL,
    minutes REAL NOT NULL DEFAULT 0,
    PRIMARY KEY (day, hour)
);

CREATE TABLE IF NOT EXISTS tags (
    tag        TEXT NOT NULL PRIMARY KEY,
    aggregated INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS marks (
    mark       TEXT NOT NULL PRIMARY KEY,
    aggregated INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS states (
    since TEXT PRIMARY KEY,
    state TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS runtime (
    key   TEXT PRIMARY KEY,
    value TEXT
);

CREATE TABLE IF NOT EXISTS settings (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS applied_events (
    event_id    TEXT PRIMARY KEY,
    hlc         TEXT NOT NULL,
    device_id   TEXT NOT NULL,
    type        TEXT NOT NULL,
    event_json  TEXT NOT NULL,
    local       INTEGER NOT NULL DEFAULT 0,
    exported    INTEGER NOT NULL DEFAULT 0,
    received_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_state (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_applied_events_export
    ON applied_events(local, exported);
"""


def data_dir() -> Path:
    """Directory holding the database and the background runner log."""
    env = os.environ.get("POMO_DATA_DIR")
    if env:
        return Path(env).expanduser()
    if sys.platform == "darwin":
        base = Path.home() / "Library" / "Application Support"
    else:
        base = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share"))
    return base / APP_NAME


def db_path() -> Path:
    """Path of the sqlite database (override with ``POMO_DB``)."""
    env = os.environ.get("POMO_DB")
    if env:
        return Path(env).expanduser()
    return data_dir() / "pomo.db"


def log_path() -> Path:
    """Runner log, kept next to the database file."""
    return db_path().parent / "pomo.log"


def now() -> datetime:
    """Current local time, truncated to seconds."""
    return datetime.now().replace(microsecond=0)


def iso(dt: datetime) -> str:
    return dt.strftime(TIME_FMT)


def elapsed_minutes(start: datetime) -> float:
    """Actual minutes spent since ``start``, kept to two decimals."""
    seconds = max(0.0, (now() - start).total_seconds())
    return round(seconds / 60.0, 2)


def parse_iso(value: str) -> datetime:
    return datetime.strptime(value[:19], TIME_FMT)


def connect(path: Optional[Path] = None) -> sqlite3.Connection:
    target = Path(path) if path is not None else db_path()
    target.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(target))
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA busy_timeout = 5000")
    conn.execute("PRAGMA journal_mode = DELETE")
    conn.executescript(SCHEMA)
    _migrate(conn)
    # Local import: config owns the tunables and their defaults.
    from . import config

    config.ensure_defaults(conn)
    init_sync_events(conn)
    conn.commit()
    return conn


def _migrate(conn: sqlite3.Connection) -> None:
    """Bring older databases up to the current schema."""
    old_meta = conn.execute(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='meta'"
    ).fetchone()
    if old_meta:
        conn.execute(
            "INSERT OR IGNORE INTO runtime(key, value) "
            "SELECT key, value FROM meta WHERE key NOT IN "
            "('running_id', 'running_pid', 'days_cursor_at', 'days_cursor_id')"
        )
        conn.execute("DROP TABLE meta")

    columns = {row["name"] for row in conn.execute("PRAGMA table_info(pomos)")}
    if "minutes" not in columns and "mins" in columns:
        conn.execute("ALTER TABLE pomos RENAME COLUMN mins TO minutes")
        columns.discard("mins")
        columns.add("minutes")

    conn.execute("UPDATE pomos SET tag = NULL WHERE tag IS NOT NULL AND LOWER(tag) = 'null'")
    conn.execute("UPDATE pomos SET mark = NULL WHERE mark IS NOT NULL AND LOWER(mark) = 'null'")

    state_columns = {row["name"] for row in conn.execute("PRAGMA table_info(states)")}
    if "since" not in state_columns and "at" in state_columns:
        conn.execute("ALTER TABLE states RENAME COLUMN at TO since")

    if "days_done" not in columns:
        conn.execute("ALTER TABLE pomos ADD COLUMN days_done INTEGER NOT NULL DEFAULT 0")
        cursor_at = get_meta(conn, "days_cursor_at")
        cursor_id = get_meta(conn, "days_cursor_id")
        if cursor_at and cursor_id:
            conn.execute(
                "UPDATE pomos SET days_done = 1 WHERE "
                "(at < ? OR (at = ? AND id <= ?))",
                (cursor_at, cursor_at, cursor_id),
            )
        elif conn.execute("SELECT 1 FROM days LIMIT 1").fetchone():
            conn.execute("UPDATE pomos SET days_done = 1")
        del_meta(conn, "days_cursor_at", "days_cursor_id")
        columns.add("days_done")

    if "flow" in columns:
        try:
            conn.execute("ALTER TABLE pomos DROP COLUMN flow")
        except sqlite3.OperationalError:
            conn.executescript(
                """
                CREATE TABLE pomos_new (
                    id        TEXT PRIMARY KEY,
                    at        TEXT NOT NULL,
                    minutes   REAL NOT NULL,
                    tag       TEXT,
                    mark      TEXT,
                    days_done INTEGER NOT NULL DEFAULT 0
                );
                INSERT INTO pomos_new(id, at, minutes, tag, mark, days_done)
                    SELECT id, at, minutes, tag, mark, days_done FROM pomos;
                DROP TABLE pomos;
                ALTER TABLE pomos_new RENAME TO pomos;
                """
            )

    if "done" in columns:
        # Discarded sessions are no longer stored at all.
        conn.execute("DELETE FROM pomos WHERE done = 0")
        conn.execute("DROP INDEX IF EXISTS idx_pomos_done_at")
        conn.execute("DROP INDEX IF EXISTS idx_pomos_days_done")
        try:
            conn.execute("ALTER TABLE pomos DROP COLUMN done")
        except sqlite3.OperationalError:
            conn.executescript(
                """
                CREATE TABLE pomos_new (
                    id        TEXT PRIMARY KEY,
                    at        TEXT NOT NULL,
                    minutes   REAL NOT NULL,
                    tag       TEXT,
                    mark      TEXT,
                    days_done INTEGER NOT NULL DEFAULT 0
                );
                INSERT INTO pomos_new(id, at, minutes, tag, mark, days_done)
                    SELECT id, at, minutes, tag, mark, days_done FROM pomos;
                DROP TABLE pomos;
                ALTER TABLE pomos_new RENAME TO pomos;
                """
            )

    conn.execute("CREATE INDEX IF NOT EXISTS idx_pomos_at ON pomos(at)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_pomos_days_done ON pomos(days_done)")
    _migrate_catalog(conn)
    sync_catalog(conn)
    _migrate_settings(conn)


def _migrate_catalog(conn: sqlite3.Connection) -> None:
    """Enforce NOT NULL on catalogue keys (SQLite allows NULL in TEXT PKs)."""
    for table, column in (("tags", "tag"), ("marks", "mark")):
        info = conn.execute(f"PRAGMA table_info({table})").fetchall()
        if not info:
            continue
        if next(row["notnull"] for row in info if row["name"] == column):
            continue
        temp = table + "_new"
        conn.executescript(
            f"""
            CREATE TABLE {temp} (
                {column}   TEXT NOT NULL PRIMARY KEY,
                aggregated INTEGER NOT NULL DEFAULT 0
            );
            INSERT INTO {temp}({column}, aggregated)
                SELECT {column}, aggregated FROM {table}
                WHERE {column} IS NOT NULL AND {column} <> ''
                  AND LOWER({column}) <> 'null';
            DROP TABLE {table};
            ALTER TABLE {temp} RENAME TO {table};
            """
        )


def _migrate_settings(conn: sqlite3.Connection) -> None:
    """Move tunables that older databases kept in ``runtime`` into ``settings``."""
    from . import config

    keys = list(config.DEFAULTS)
    marks = ",".join("?" * len(keys))
    conn.execute(
        "INSERT OR IGNORE INTO settings(key, value) "
        f"SELECT key, value FROM runtime WHERE key IN ({marks}) AND value IS NOT NULL",
        keys,
    )
    conn.execute(f"DELETE FROM runtime WHERE key IN ({marks})", keys)


# ------------------------------------------------------------- sync events

EVENT_SESSION_RECORDED = "session_recorded"
EVENT_SESSION_DELETED = "session_deleted"
EVENT_CATALOG_ADDED = "catalog_added"
EVENT_CATALOG_DELETED = "catalog_deleted"
EVENT_STATE_CHANGED = "state_changed"
EVENT_INITIAL_STATE_SET = "initial_state_set"


def _to_millis(dt: datetime) -> int:
    return int(round(dt.timestamp() * 1000))


def event_time(dt: datetime) -> str:
    """UTC ISO-8601 with milliseconds, matching the Swift event timestamp format."""
    millis = _to_millis(dt)
    seconds, ms = divmod(millis, 1000)
    base = datetime.fromtimestamp(seconds, tz=timezone.utc).strftime(TIME_FMT)
    return f"{base}.{ms:03d}Z"


def _now_millis() -> int:
    return int(round(time.time() * 1000))


def _format_hlc(millis: int, counter: int) -> str:
    return f"{max(0, int(millis)):013d}-{max(0, int(counter)):04d}"


def _parse_hlc(text: Optional[str]) -> Optional[tuple]:
    if not text:
        return None
    parts = str(text).split("-", 1)
    if len(parts) != 2:
        return None
    try:
        return int(parts[0]), int(parts[1])
    except ValueError:
        return None


def _tick_hlc(last, wall_millis: int) -> str:
    wall = max(0, int(wall_millis))
    if last is None:
        return _format_hlc(wall, 0)
    last_millis, last_counter = last
    if wall > last_millis:
        return _format_hlc(wall, 0)
    return _format_hlc(last_millis, last_counter + 1)


def _sync_get(conn: sqlite3.Connection, key: str) -> Optional[str]:
    row = conn.execute("SELECT value FROM sync_state WHERE key = ?", (key,)).fetchone()
    return row["value"] if row is not None else None


def _sync_set(conn: sqlite3.Connection, key: str, value: str) -> None:
    conn.execute(
        "INSERT INTO sync_state(key, value) VALUES(?, ?) "
        "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        (key, value),
    )


def sync_device_id(conn: sqlite3.Connection) -> str:
    """Persistent CLI device ID (or the POMO_DEVICE_ID override)."""
    env = os.environ.get("POMO_DEVICE_ID")
    if env:
        return env
    existing = _sync_get(conn, "cli_device_id")
    if existing:
        return existing
    generated = str(uuid.uuid4()).lower()
    _sync_set(conn, "cli_device_id", generated)
    return generated


def _insert_event_row(conn: sqlite3.Connection, event: dict, local: bool, exported: bool) -> None:
    payload = json.dumps(event, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    conn.execute(
        "INSERT OR IGNORE INTO applied_events("
        "event_id, hlc, device_id, type, event_json, local, exported, received_at"
        ") VALUES(?, ?, ?, ?, ?, ?, ?, ?)",
        (
            event["eventID"],
            event["hlc"],
            event["deviceID"],
            event["type"],
            payload,
            1 if local else 0,
            1 if exported else 0,
            event_time(datetime.now()),
        ),
    )


def append_event(conn: sqlite3.Connection, event_type: str, **fields) -> str:
    """Append a local immutable event to applied_events (caller commits)."""
    hlc = _tick_hlc(_parse_hlc(_sync_get(conn, "hlc")), _now_millis())
    event = {
        "eventID": str(uuid.uuid4()).lower(),
        "hlc": hlc,
        "deviceID": sync_device_id(conn),
        "type": event_type,
    }
    for key, value in fields.items():
        if value is not None:
            event[key] = value
    _insert_event_row(conn, event, local=True, exported=False)
    _sync_set(conn, "hlc", hlc)
    return event["eventID"]


def _legacy_event(event_id: str, millis: int, event_type: str, **fields) -> dict:
    event = {
        "eventID": event_id,
        "hlc": _format_hlc(max(1, int(millis)), 0),
        "deviceID": "legacy",
        "type": event_type,
    }
    for key, value in fields.items():
        if value is not None:
            event[key] = value
    return event


def _legacy_baseline_events(conn: sqlite3.Connection) -> list:
    events = []
    for row in conn.execute("SELECT tag FROM tags ORDER BY tag"):
        events.append(_legacy_event(
            f"legacy:tag:{row['tag']}", 1, EVENT_CATALOG_ADDED,
            kind="tag", name=row["tag"],
        ))
    for row in conn.execute("SELECT mark FROM marks ORDER BY mark"):
        events.append(_legacy_event(
            f"legacy:mark:{row['mark']}", 1, EVENT_CATALOG_ADDED,
            kind="mark", name=row["mark"],
        ))
    initial_row = conn.execute(
        "SELECT value FROM settings WHERE key = 'initial_state'"
    ).fetchone()
    if initial_row:
        raw = str(initial_row["value"]).strip().lower()
        normalized = "workday" if raw == "weekend" else raw
        if normalized in ("workday", "holiday", "vacation") and normalized != "vacation":
            events.append(_legacy_event(
                "legacy:initial_state", 1, EVENT_INITIAL_STATE_SET, state=normalized
            ))
    for row in conn.execute("SELECT since, state FROM states ORDER BY since"):
        dt = parse_iso(row["since"])
        raw = str(row["state"]).strip().lower()
        state = "workday" if raw == "weekend" else raw
        events.append(_legacy_event(
            f"legacy:state:{row['since']}", _to_millis(dt), EVENT_STATE_CHANGED,
            since=event_time(dt), state=state,
        ))
    for row in conn.execute(
        "SELECT id, at, minutes, tag, mark FROM pomos ORDER BY at, id"
    ):
        dt = parse_iso(row["at"])
        minutes = float(row["minutes"])
        events.append(_legacy_event(
            f"legacy:session:{row['id']}", _to_millis(dt), EVENT_SESSION_RECORDED,
            sessionID=row["id"], startedAt=event_time(dt),
            endedAt=event_time(dt + timedelta(minutes=minutes)),
            minutes=minutes, tag=row["tag"], mark=row["mark"], flow=False,
        ))
    return events


def init_sync_events(conn: sqlite3.Connection) -> None:
    """Seed deterministic baseline events for pre-event-sourcing data."""
    if _sync_get(conn, "legacy_baseline") != "1":
        events = _legacy_baseline_events(conn)
        for event in events:
            _insert_event_row(conn, event, local=True, exported=False)
        _sync_set(conn, "legacy_baseline", "1")
        max_legacy = max((_parse_hlc(e["hlc"])[0] for e in events), default=0)
        current = _parse_hlc(_sync_get(conn, "hlc"))
        if current is None or max_legacy >= current[0]:
            _sync_set(conn, "hlc", _format_hlc(max(_now_millis(), max_legacy + 1), 0))
    elif _parse_hlc(_sync_get(conn, "hlc")) is None:
        _sync_set(conn, "hlc", _format_hlc(_now_millis(), 0))


# ------------------------------------------------------------- runtime helpers


def get_meta(conn: sqlite3.Connection, key: str, default: Optional[str] = None) -> Optional[str]:
    row = conn.execute("SELECT value FROM runtime WHERE key = ?", (key,)).fetchone()
    return row["value"] if row is not None else default


def set_meta(conn: sqlite3.Connection, key: str, value: str) -> None:
    conn.execute(
        "INSERT INTO runtime(key, value) VALUES(?, ?) "
        "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        (key, value),
    )


def del_meta(conn: sqlite3.Connection, *keys: str) -> None:
    for key in keys:
        conn.execute("DELETE FROM runtime WHERE key = ?", (key,))


RUNNING_KEY = "running"


def get_running_session(conn: sqlite3.Connection) -> Optional[dict]:
    raw = get_meta(conn, RUNNING_KEY)
    if not raw:
        return None
    try:
        data = json.loads(raw)
    except (ValueError, TypeError):
        return None
    return data if isinstance(data, dict) and data.get("id") else None


def set_running_session(conn: sqlite3.Connection, info: dict) -> None:
    set_meta(conn, RUNNING_KEY, json.dumps(info, ensure_ascii=False))


def clear_running_session(conn: sqlite3.Connection) -> None:
    del_meta(conn, RUNNING_KEY)


# ------------------------------------------------------------ tag/mark helpers

PENDING_TAG = "pending_tag"
PENDING_MARK = "pending_mark"


def get_pending_tag(conn: sqlite3.Connection) -> Optional[str]:
    value = get_meta(conn, PENDING_TAG)
    return None if is_null_token(value) or not value else value


def get_pending_mark(conn: sqlite3.Connection) -> Optional[str]:
    value = get_meta(conn, PENDING_MARK)
    return None if is_null_token(value) or not value else value


def set_pending_tag(conn: sqlite3.Connection, tag: Optional[str]) -> None:
    if tag:
        ensure_tag(conn, tag)
        set_meta(conn, PENDING_TAG, tag)
    else:
        del_meta(conn, PENDING_TAG)


def set_pending_mark(conn: sqlite3.Connection, mark: Optional[str]) -> None:
    if mark:
        ensure_mark(conn, mark)
        set_meta(conn, PENDING_MARK, mark)
    else:
        del_meta(conn, PENDING_MARK)


def clear_pending(conn: sqlite3.Connection) -> None:
    del_meta(conn, PENDING_TAG, PENDING_MARK)
    conn.commit()


def ensure_tag(conn: sqlite3.Connection, tag: Optional[str]) -> None:
    """Register a tag with ``aggregated = 0`` without overwriting a known one."""
    if is_null_token(tag):
        raise ValueError("'null' is reserved for --delete; it is not a tag")
    if tag:
        exists = conn.execute(
            "SELECT 1 FROM tags WHERE tag = ?", (tag,)
        ).fetchone() is not None
        if exists:
            return
        conn.execute(
            "INSERT INTO tags(tag, aggregated) VALUES(?, 0) "
            "ON CONFLICT(tag) DO NOTHING",
            (tag,),
        )
        append_event(conn, EVENT_CATALOG_ADDED, kind="tag", name=tag)


def ensure_mark(conn: sqlite3.Connection, mark: Optional[str]) -> None:
    """Register a mark with ``aggregated = 0`` without overwriting a known one."""
    if is_null_token(mark):
        raise ValueError("'null' is reserved for --delete; it is not a mark")
    if mark:
        exists = conn.execute(
            "SELECT 1 FROM marks WHERE mark = ?", (mark,)
        ).fetchone() is not None
        if exists:
            return
        conn.execute(
            "INSERT INTO marks(mark, aggregated) VALUES(?, 0) "
            "ON CONFLICT(mark) DO NOTHING",
            (mark,),
        )
        append_event(conn, EVENT_CATALOG_ADDED, kind="mark", name=mark)


def sync_catalog(conn: sqlite3.Connection) -> None:
    """Fill the tag/mark catalog from ``pomos`` and set aggregation flags."""
    conn.execute(
        "INSERT INTO tags(tag, aggregated) "
        "SELECT DISTINCT tag, 0 FROM pomos "
        "WHERE tag IS NOT NULL AND tag <> '' AND LOWER(tag) <> 'null' "
        "ON CONFLICT(tag) DO NOTHING"
    )
    conn.execute(
        "INSERT INTO marks(mark, aggregated) "
        "SELECT DISTINCT mark, 0 FROM pomos "
        "WHERE mark IS NOT NULL AND mark <> '' AND LOWER(mark) <> 'null' "
        "ON CONFLICT(mark) DO NOTHING"
    )
    conn.execute(
        "UPDATE tags SET aggregated = 1 WHERE tag IN ("
        "SELECT DISTINCT tag FROM pomos "
        "WHERE days_done = 1 AND tag IS NOT NULL AND tag <> '' "
        "AND LOWER(tag) <> 'null')"
    )
    conn.execute(
        "UPDATE marks SET aggregated = 1 WHERE mark IN ("
        "SELECT DISTINCT mark FROM pomos "
        "WHERE days_done = 1 AND mark IS NOT NULL AND mark <> '' "
        "AND LOWER(mark) <> 'null')"
    )


def tag_rows(conn: sqlite3.Connection) -> list:
    return conn.execute("SELECT tag, aggregated FROM tags ORDER BY tag").fetchall()


def mark_rows(conn: sqlite3.Connection) -> list:
    return conn.execute("SELECT mark, aggregated FROM marks ORDER BY mark").fetchall()


def delete_tag(conn: sqlite3.Connection, tag: str) -> None:
    conn.execute("UPDATE pomos SET tag = NULL WHERE tag = ?", (tag,))
    conn.execute("DELETE FROM tags WHERE tag = ?", (tag,))
    append_event(conn, EVENT_CATALOG_DELETED, kind="tag", name=tag)


def delete_mark(conn: sqlite3.Connection, mark: str) -> None:
    conn.execute("UPDATE pomos SET mark = NULL WHERE mark = ?", (mark,))
    conn.execute("DELETE FROM marks WHERE mark = ?", (mark,))
    append_event(conn, EVENT_CATALOG_DELETED, kind="mark", name=mark)


# --------------------------------------------------------------- pomos helpers


def record_session(
    conn: sqlite3.Connection,
    pomo_id: str,
    at: datetime,
    minutes: float,
    tag: Optional[str] = None,
    mark: Optional[str] = None,
    flow: bool = False,
    target_minutes: Optional[float] = None,
) -> sqlite3.Row:
    """Insert a completed session into ``pomos`` and emit ``session_recorded``."""
    ensure_tag(conn, tag)
    ensure_mark(conn, mark)
    rounded = round(float(minutes), 2)
    conn.execute(
        "INSERT INTO pomos(id, at, minutes, tag, mark, days_done) "
        "VALUES(?, ?, ?, ?, ?, 0)",
        (pomo_id, iso(at), rounded, tag or None, mark or None),
    )
    append_event(
        conn,
        EVENT_SESSION_RECORDED,
        sessionID=pomo_id,
        startedAt=event_time(at),
        endedAt=event_time(at + timedelta(minutes=rounded)),
        minutes=rounded,
        tag=tag or None,
        mark=mark or None,
        flow=bool(flow),
        targetMinutes=(float(target_minutes) if target_minutes is not None else None),
    )
    conn.commit()
    return conn.execute("SELECT * FROM pomos WHERE id = ?", (pomo_id,)).fetchone()


def insert_pomo(
    conn: sqlite3.Connection,
    minutes: float,
    tag: Optional[str] = None,
    mark: Optional[str] = None,
    at: Optional[datetime] = None,
) -> sqlite3.Row:
    """Insert a completed session row (helper for tests / imports)."""
    return record_session(conn, str(uuid.uuid4()), at or now(), float(minutes), tag, mark)


def get_pomo(conn: sqlite3.Connection, pomo_id: str) -> Optional[sqlite3.Row]:
    return conn.execute("SELECT * FROM pomos WHERE id = ?", (pomo_id,)).fetchone()


def set_done(conn: sqlite3.Connection, pomo_id: str, done: bool = True) -> None:
    if not done:
        existed = conn.execute(
            "SELECT 1 FROM pomos WHERE id = ?", (pomo_id,)
        ).fetchone() is not None
        conn.execute("DELETE FROM pomos WHERE id = ?", (pomo_id,))
        if existed:
            append_event(conn, EVENT_SESSION_DELETED, sessionID=pomo_id)
        conn.commit()


UNSET = object()


def update_session_meta(
    conn: sqlite3.Connection,
    pomo_id: str,
    *,
    tag: object = UNSET,
    mark: object = UNSET,
) -> None:
    """Update tag/mark on the running session (or a stored row)."""
    running = get_running_session(conn)
    if running and running.get("id") == pomo_id:
        if tag is not UNSET:
            ensure_tag(conn, tag if isinstance(tag, str) else None)
            running["tag"] = tag or None
        if mark is not UNSET:
            ensure_mark(conn, mark if isinstance(mark, str) else None)
            running["mark"] = mark or None
        set_running_session(conn, running)
        conn.commit()
        return
    fields = []
    params: list = []
    if tag is not UNSET:
        ensure_tag(conn, tag if isinstance(tag, str) else None)
        fields.append("tag = ?")
        params.append(tag or None)
    if mark is not UNSET:
        ensure_mark(conn, mark if isinstance(mark, str) else None)
        fields.append("mark = ?")
        params.append(mark or None)
    if not fields:
        return
    params.append(pomo_id)
    row = conn.execute("SELECT * FROM pomos WHERE id = ?", (pomo_id,)).fetchone()
    conn.execute(f"UPDATE pomos SET {', '.join(fields)} WHERE id = ?", params)
    if row is not None:
        updated = conn.execute("SELECT * FROM pomos WHERE id = ?", (pomo_id,)).fetchone()
        if updated is not None:
            started = parse_iso(updated["at"])
            minutes = float(updated["minutes"])
            append_event(
                conn,
                EVENT_SESSION_RECORDED,
                sessionID=pomo_id,
                startedAt=event_time(started),
                endedAt=event_time(started + timedelta(minutes=minutes)),
                minutes=minutes,
                tag=updated["tag"],
                mark=updated["mark"],
                flow=False,
            )
    conn.commit()


def finish_session(
    conn: sqlite3.Connection,
    pomo_id: str,
    minutes: float,
    done: bool = True,
) -> None:
    """Compatibility helper: finalize a pre-inserted row, or drop it on discard."""
    row = conn.execute("SELECT * FROM pomos WHERE id = ?", (pomo_id,)).fetchone()
    if not done:
        if row is not None:
            conn.execute("DELETE FROM pomos WHERE id = ?", (pomo_id,))
            append_event(conn, EVENT_SESSION_DELETED, sessionID=pomo_id)
        conn.commit()
        return
    if row is None:
        return
    exact = max(0.0, round(float(minutes), 2))
    conn.execute(
        "UPDATE pomos SET minutes = ?, days_done = 0 WHERE id = ?",
        (exact, pomo_id),
    )
    if abs(float(row["minutes"]) - exact) > 1e-9:
        started = parse_iso(row["at"])
        append_event(
            conn,
            EVENT_SESSION_RECORDED,
            sessionID=pomo_id,
            startedAt=event_time(started),
            endedAt=event_time(started + timedelta(minutes=exact)),
            minutes=exact,
            tag=row["tag"],
            mark=row["mark"],
            flow=False,
        )
    conn.commit()


def delete_pomo(conn: sqlite3.Connection, pomo_id: str) -> None:
    existed = conn.execute(
        "SELECT 1 FROM pomos WHERE id = ?", (pomo_id,)
    ).fetchone() is not None
    conn.execute("DELETE FROM pomos WHERE id = ?", (pomo_id,))
    if existed:
        append_event(conn, EVENT_SESSION_DELETED, sessionID=pomo_id)
    conn.commit()


def delete_pomos(conn: sqlite3.Connection, pomo_ids: Iterable[str]) -> int:
    """Delete sessions by id; emit tombstones (caller commits and trims ``days``)."""
    ids = list(pomo_ids)
    if not ids:
        return 0
    placeholders = ",".join("?" * len(ids))
    existing = {
        row["id"]
        for row in conn.execute(
            f"SELECT id FROM pomos WHERE id IN ({placeholders})", ids
        )
    }
    conn.executemany("DELETE FROM pomos WHERE id = ?", [(pomo_id,) for pomo_id in ids])
    for pomo_id in ids:
        if pomo_id in existing:
            append_event(conn, EVENT_SESSION_DELETED, sessionID=pomo_id)
    return len(ids)


def rows_between(conn: sqlite3.Connection, start: datetime, end: Optional[datetime] = None) -> Iterable[sqlite3.Row]:
    end = end or now()
    return conn.execute(
        "SELECT * FROM pomos WHERE at >= ? AND at <= ? ORDER BY at",
        (iso(start), iso(end)),
    ).fetchall()


def add_day_minutes(conn: sqlite3.Connection, buckets: dict) -> None:
    """Upsert ``{(day, hour): minutes}`` into the days table."""
    conn.executemany(
        "INSERT INTO days(day, hour, minutes) VALUES(?, ?, ?) "
        "ON CONFLICT(day, hour) DO UPDATE SET minutes = minutes + excluded.minutes",
        [(day, hour, minutes) for (day, hour), minutes in buckets.items()],
    )


def subtract_day_minutes(conn: sqlite3.Connection, buckets: dict) -> None:
    """Remove ``{(day, hour): minutes}`` from the days table (floored at 0)."""
    conn.executemany(
        "UPDATE days SET minutes = MAX(0.0, minutes - ?) WHERE day = ? AND hour = ?",
        [(minutes, day, hour) for (day, hour), minutes in buckets.items()],
    )
    conn.execute("DELETE FROM days WHERE minutes <= 0.000001")
