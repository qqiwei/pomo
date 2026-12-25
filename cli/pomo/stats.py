"""Statistics, the per-hour ``days`` buckets and the state machine."""

from __future__ import annotations

import sqlite3
from bisect import bisect_right
from datetime import date, datetime, timedelta
from typing import Dict, List, Optional, Tuple

from . import config, db
from .duration import fmt_minutes
from .i18n import display_width, pad, state_label, tr

INITIAL_STATE = "vacation"  # fallback; the live value is settings.initial_state
# ``workday`` covers both weekdays and weekends; state breakdowns derive
# ``weekend`` from the calendar unless split_weekends is disabled.
VALID_STATES = ("workday", "holiday", "vacation")
STATE_ALIASES = {"weekend": "workday"}
DERIVED_STATES = ("workday", "weekend", "holiday", "vacation")


def normalize_state(state: str) -> str:
    """Map legacy or user-facing state names to the stored state value."""
    value = str(state).strip().lower()
    return STATE_ALIASES.get(value, value)


def is_weekend(moment: datetime) -> bool:
    return moment.weekday() >= 5

COLUMN_WIDTHS = {"count": 6, "total": 10, "average": 10, "share": 8}


# ------------------------------------------------------------------- states


def load_states(conn: sqlite3.Connection) -> List[Tuple[datetime, str]]:
    rows = conn.execute("SELECT since, state FROM states ORDER BY since").fetchall()
    return [
        (db.parse_iso(row["since"]), normalize_state(row["state"]))
        for row in rows
    ]


def initial_state(conn: sqlite3.Connection) -> str:
    """State assumed before the first recorded switch (settings ``initial_state``)."""
    value = normalize_state(config.get_str(conn, "initial_state"))
    if value in VALID_STATES:
        return value
    default = normalize_state(config.DEFAULTS.get("initial_state", INITIAL_STATE))
    return default if default in VALID_STATES else VALID_STATES[0]


def state_at(
    states: List[Tuple[datetime, str]],
    moment: datetime,
    initial: str = INITIAL_STATE,
    split_weekends: bool = True,
) -> str:
    raw = normalize_state(initial)
    if states:
        keys = [at for at, _ in states]
        index = bisect_right(keys, moment) - 1
        if index >= 0:
            raw = normalize_state(states[index][1])
    if raw == "workday" and split_weekends and is_weekend(moment):
        return "weekend"
    return raw


def current_state(conn: sqlite3.Connection) -> Tuple[str, Optional[datetime]]:
    states = load_states(conn)
    if not states:
        return initial_state(conn), None
    return states[-1][1], states[-1][0]


def set_state(conn: sqlite3.Connection, state: str) -> Tuple[str, str, Optional[datetime], bool]:
    """Switch to ``state``.

    Returns ``(previous, state, since, recorded)``.  Setting the state that is
    already active is a no-op: nothing is written to the database and
    ``recorded`` is False (``since`` is then the moment the current state
    began).
    """
    state = normalize_state(state)
    if state not in VALID_STATES:
        raise ValueError(tr("state.unknown", state=state, states=", ".join(VALID_STATES)))
    history = load_states(conn)
    previous = history[-1][1] if history else initial_state(conn)
    since = history[-1][0] if history else None
    if previous == state:
        return previous, state, since, False

    if history:
        last_since = history[-1][0]
        running = db.get_running_session(conn) is not None
        has_new_pomo = (
            conn.execute(
                "SELECT 1 FROM pomos WHERE at >= ? LIMIT 1", (db.iso(last_since),)
            ).fetchone()
            is not None
        )
        if not running and not has_new_pomo:
            conn.execute(
                "UPDATE states SET state = ? WHERE since = ?",
                (state, db.iso(last_since)),
            )
            db.append_event(
                conn,
                db.EVENT_STATE_CHANGED,
                since=db.event_time(last_since),
                state=state,
            )
            conn.commit()
            return previous, state, last_since, True

    stamp = db.now()
    # `since` is the primary key and has one-second resolution; two switches in
    # the same second must not collide, so walk forward until a slot is free.
    while conn.execute("SELECT 1 FROM states WHERE since = ?", (db.iso(stamp),)).fetchone():
        stamp += timedelta(seconds=1)
    conn.execute("INSERT INTO states(since, state) VALUES(?, ?)", (db.iso(stamp), state))
    db.append_event(
        conn, db.EVENT_STATE_CHANGED, since=db.event_time(stamp), state=state
    )
    conn.commit()
    return previous, state, stamp, True


def initialize_state(conn: sqlite3.Connection, state: str) -> Tuple[str, Optional[datetime]]:
    """Write the first ``states`` row when the table is still empty."""
    state = normalize_state(state)
    if state not in VALID_STATES:
        raise ValueError(tr("state.unknown", state=state, states=", ".join(VALID_STATES)))
    history = load_states(conn)
    if history:
        return history[-1][1], history[-1][0]
    stamp = db.now()
    while conn.execute("SELECT 1 FROM states WHERE since = ?", (db.iso(stamp),)).fetchone():
        stamp += timedelta(seconds=1)
    conn.execute("INSERT INTO states(since, state) VALUES(?, ?)", (db.iso(stamp), state))
    db.append_event(
        conn, db.EVENT_STATE_CHANGED, since=db.event_time(stamp), state=state
    )
    conn.commit()
    return state, stamp


def recent_states(conn: sqlite3.Connection, limit: int = 5) -> List[sqlite3.Row]:
    return conn.execute(
        "SELECT since, state FROM states ORDER BY since DESC LIMIT ?", (limit,)
    ).fetchall()


# --------------------------------------------------------------- days table


def split_minutes(start: datetime, minutes: float) -> Dict[Tuple[str, int], float]:
    """Distribute ``minutes`` linearly over the natural hours it covers."""
    buckets: Dict[Tuple[str, int], float] = {}
    remaining = float(minutes)
    cursor = start
    guard = 0
    while remaining > 1e-9 and guard < 10000:
        guard += 1
        hour_start = cursor.replace(minute=0, second=0, microsecond=0)
        hour_end = hour_start + timedelta(hours=1)
        available = (hour_end - cursor).total_seconds() / 60.0
        take = min(remaining, max(available, 0.0) or 60.0)
        key = (hour_start.date().isoformat(), hour_start.hour)
        buckets[key] = buckets.get(key, 0.0) + take
        remaining -= take
        cursor = cursor + timedelta(minutes=take)
    return buckets


def update_days(conn: sqlite3.Connection) -> int:
    """Fold completed sessions that are not in the days table yet.

    A per-row ``days_done`` flag is used instead of a chronological cursor:
    a flow can start before other pomos and finish much later, so completion
    order is not the same as start order.
    """
    rows = conn.execute(
        "SELECT id, at, minutes, tag, mark FROM pomos WHERE days_done = 0 "
        "ORDER BY at, id"
    ).fetchall()
    if not rows:
        # Keep the tag/mark catalogue in step even when there is nothing new
        # to fold (e.g. right after a deletion or after a manual DB edit).
        db.sync_catalog(conn)
        conn.commit()
        return 0

    buckets: Dict[Tuple[str, int], float] = {}
    for row in rows:
        for key, minutes in split_minutes(db.parse_iso(row["at"]), float(row["minutes"])).items():
            buckets[key] = buckets.get(key, 0.0) + minutes

    if buckets:
        db.add_day_minutes(conn, buckets)
    conn.executemany(
        "UPDATE pomos SET days_done = 1 WHERE id = ?",
        [(row["id"],) for row in rows],
    )
    # The sessions above now live in ``days``; flip their tag/mark catalogue
    # rows to aggregated, and pick up any category that was not catalogued yet.
    db.sync_catalog(conn)
    conn.commit()
    return len(rows)


def remove_from_days(conn: sqlite3.Connection, rows) -> None:
    """Subtract the ``days`` contribution of the sessions about to be deleted."""
    buckets: Dict[Tuple[str, int], float] = {}
    for row in rows:
        if not row["days_done"]:
            continue
        for key, minutes in split_minutes(
            db.parse_iso(row["at"]), float(row["minutes"])
        ).items():
            buckets[key] = buckets.get(key, 0.0) + minutes
    if buckets:
        db.subtract_day_minutes(conn, buckets)


def day_rows(conn: sqlite3.Connection, first_day: date, last_day: date) -> List[sqlite3.Row]:
    return conn.execute(
        "SELECT day, hour, minutes FROM days WHERE day >= ? AND day <= ? ORDER BY day, hour",
        (first_day.isoformat(), last_day.isoformat()),
    ).fetchall()


# ------------------------------------------------------------------ lookup


def _share_bar(ratio: float, width: int = 18) -> str:
    filled = int(round(max(0.0, min(1.0, ratio)) * width))
    return "█" * filled + "·" * (width - filled)


def _summary_rows(
    conn: sqlite3.Connection,
    where: List[str],
    params: List,
    by_state: bool,
    split_weekends: bool = True,
) -> List[Tuple[str, int, float]]:
    """Return ``[(key, count, minutes)]`` for the filtered sessions."""
    clause = "1 = 1"
    if where:
        clause += " AND " + " AND ".join(where)
    if not by_state:
        rows = conn.execute(
            "SELECT NULLIF(tag, '') AS key, COUNT(*) AS n, SUM(minutes) AS total "
            f"FROM pomos WHERE {clause} GROUP BY key ORDER BY total DESC",
            params,
        ).fetchall()
        return [(r["key"] or tr("summary.no_tag"), r["n"], float(r["total"] or 0)) for r in rows]

    states = load_states(conn)
    initial = initial_state(conn)
    buckets: Dict[str, List[float]] = {}
    rows = conn.execute(
        f"SELECT at, minutes FROM pomos WHERE {clause} ORDER BY at", params
    ).fetchall()
    for row in rows:
        key = state_at(states, db.parse_iso(row["at"]), initial, split_weekends)
        entry = buckets.setdefault(key, [0, 0.0])
        entry[0] += 1
        entry[1] += float(row["minutes"])
    return sorted(((key, int(value[0]), value[1]) for key, value in buckets.items()), key=lambda item: -item[2])


def _print_summary(
    rows: List[Tuple[str, int, float]],
    by_state: bool,
    bar_width: int = 18,
) -> None:
    if not rows:
        print(tr("summary.none"))
        return

    label = "state" if by_state else "tag"
    total_minutes = sum(row[2] for row in rows)
    total_count = sum(row[1] for row in rows)

    width = max([display_width(label)] + [display_width(row[0]) for row in rows]) + 2
    header = (
        "  " + pad(label, width)
        + pad(tr("summary.col.count"), COLUMN_WIDTHS["count"], right=True)
        + pad(tr("summary.col.total"), COLUMN_WIDTHS["total"], right=True)
        + pad(tr("summary.col.average"), COLUMN_WIDTHS["average"], right=True)
        + pad(tr("summary.col.share"), COLUMN_WIDTHS["share"], right=True)
        + "  " + tr("summary.col.bar")
    )
    print(header)
    for key, count, minutes in rows:
        share = minutes / total_minutes if total_minutes else 0.0
        print(
            "  " + pad(key, width)
            + pad(str(count), COLUMN_WIDTHS["count"], right=True)
            + pad(fmt_minutes(minutes), COLUMN_WIDTHS["total"], right=True)
            + pad(fmt_minutes(minutes / count), COLUMN_WIDTHS["average"], right=True)
            + pad(f"{share * 100:.1f}%", COLUMN_WIDTHS["share"], right=True)
            + "  " + _share_bar(share, bar_width)
        )
    print(
        "  " + pad(tr("summary.total"), width)
        + pad(str(total_count), COLUMN_WIDTHS["count"], right=True)
        + pad(fmt_minutes(total_minutes), COLUMN_WIDTHS["total"], right=True)
        + pad(
            fmt_minutes(total_minutes / total_count if total_count else 0),
            COLUMN_WIDTHS["average"],
            right=True,
        )
    )


def _print_histogram(
    conn: sqlite3.Connection,
    first_day: date,
    last_day: date,
    by_state: bool,
    split_weekends: bool = True,
) -> None:
    rows = day_rows(conn, first_day, last_day)
    if not rows:
        print(tr("hist.none"))
        return

    states = load_states(conn)
    if not by_state:
        totals: Dict[int, float] = {}
        for row in rows:
            totals[row["hour"]] = totals.get(row["hour"], 0.0) + float(row["minutes"])
        peak = max(totals.values()) if totals else 0.0
        print(tr("hist.title.hour", first=first_day, last=last_day))
        for hour in range(24):
            minutes = totals.get(hour, 0.0)
            width = int(round(minutes / peak * 40)) if peak else 0
            print(f"    {hour:02d}:00  {'▇' * width or '·':<40} {fmt_minutes(minutes):>8}")
        return

    grouped: Dict[int, Dict[str, float]] = {}
    initial = initial_state(conn)
    for row in rows:
        day = date.fromisoformat(row["day"])
        moment = datetime.combine(day, datetime.min.time()) + timedelta(hours=int(row["hour"]))
        state = state_at(states, moment, initial, split_weekends)
        slot = grouped.setdefault(int(row["hour"]), {})
        slot[state] = slot.get(state, 0.0) + float(row["minutes"])

    peak = max((sum(slot.values()) for slot in grouped.values()), default=0.0)
    print(tr("hist.title.state", first=first_day, last=last_day))
    legend_states = DERIVED_STATES if split_weekends else VALID_STATES
    legend = "  ".join(
        state if state_label(state) == state else f"{state}={state_label(state)}"
        for state in legend_states
    )
    print(f"    legend: {legend}")
    for hour in sorted(grouped):
        slot = grouped[hour]
        total = sum(slot.values())
        parts = []
        for state in sorted(slot, key=lambda name: -slot[name]):
            ratio = slot[state] / peak if peak else 0.0
            parts.append(f"{state} {'▇' * max(1, int(round(ratio * 30)))} {fmt_minutes(slot[state])}")
        print(f"    {hour:02d}:00  total {fmt_minutes(total):>8}  " + " | ".join(parts))


def unfinished_rows(conn: sqlite3.Connection, start: datetime) -> List[sqlite3.Row]:
    """Running/unfinished sessions no longer live in ``pomos``."""
    return []


def _print_unfinished(conn: sqlite3.Connection, start: datetime) -> None:
    rows = unfinished_rows(conn, start)
    if not rows:
        print(tr("unfinished.title"))
        print(tr("unfinished.none"))
        return

    running_id = db.get_meta(conn, "running_id")
    total = sum(float(row["minutes"]) for row in rows)
    key = "unfinished.summary_one" if len(rows) == 1 else "unfinished.summary"
    print(tr(key, n=len(rows), mins=fmt_minutes(total)))

    for row in rows:
        begin = db.parse_iso(row["at"])
        extras = []
        if row["tag"]:
            extras.append(f"#{row['tag']}")
        if row["mark"]:
            extras.append(str(row["mark"]))
        suffix = "  " + "  ".join(extras) if extras else ""

        if float(row["minutes"]) <= 0:
            if row["id"] == running_id:
                elapsed = max(0.0, (db.now() - begin).total_seconds() / 60.0)
                status = tr("unfinished.flow_in_progress", elapsed=elapsed)
                end_text = "..."
            else:
                status = tr("unfinished.flow_not_stopped")
                end_text = "?"
            print(
                f"  … {begin.strftime('%H:%M')}-{end_text}  "
                f"{tr('unfinished.flow_label')}{suffix}  [{status}]"
            )
            continue

        planned = begin + timedelta(minutes=float(row["minutes"]))
        if row["id"] == running_id:
            elapsed = min((db.now() - begin).total_seconds() / 60.0, float(row["minutes"]))
            status = tr(
                "unfinished.in_progress",
                elapsed=elapsed,
                target=fmt_minutes(float(row["minutes"])),
            )
        else:
            status = tr("unfinished.not_completed")
        print(
            f"  … {begin.strftime('%H:%M')}-{planned.strftime('%H:%M')}  "
            f"{fmt_minutes(float(row['minutes']))}{suffix}  [{status}]"
        )


def print_pomo_rows(conn: sqlite3.Connection, where: List[str], params: List) -> None:
    """Print rows of ``pomos`` matching the given filters (``pomo list``)."""
    clause = (" WHERE " + " AND ".join(where)) if where else ""
    rows = conn.execute(
        "SELECT id, at, minutes, tag, mark, days_done FROM pomos"
        f"{clause} ORDER BY at DESC, rowid DESC",
        params,
    ).fetchall()
    if not rows:
        print(tr("list.empty"))
        return
    headers = ["id", "at", "minutes", "tag", "mark", "days_done"]
    table = [
        [
            str(row["id"]),
            str(row["at"]).replace("T", " "),
            f"{float(row['minutes']):g}",
            str(row["tag"] or ""),
            str(row["mark"] or ""),
            str(row["days_done"]),
        ]
        for row in rows
    ]
    widths = [
        max([display_width(header)] + [display_width(line[i]) for line in table])
        for i, header in enumerate(headers)
    ]

    def render(cells: List[str]) -> str:
        return "  " + "  ".join(
            pad(cell, widths[i]) for i, cell in enumerate(cells)
        ).rstrip()

    print(render(headers))
    for cells in table:
        print(render(cells))


def print_days(
    conn: sqlite3.Connection,
    *,
    where: List[str],
    params: List,
    by_state: bool,
    start: datetime,
    end: datetime,
    span_days: float,
    split_weekends: Optional[bool] = None,
) -> None:
    """Entry point for ``pomo days``."""
    covered = update_days(conn)
    if split_weekends is None:
        split_weekends = config.get_bool(conn, "split_weekends")

    print(
        tr(
            "lookup.title",
            days=round(span_days, 2),
            start=start.strftime("%Y-%m-%d %H:%M"),
            end=end.strftime("%Y-%m-%d %H:%M"),
        )
    )
    if covered:
        print(tr("lookup.covered", n=covered))
    bar_width = config.get_int(conn, "share_bar_width")
    print(tr("lookup.by", kind="tag"))
    _print_summary(_summary_rows(conn, where, params, False), False, bar_width)
    if by_state:
        print()
        print(tr("lookup.by", kind="state"))
        _print_summary(
            _summary_rows(conn, where, params, True, split_weekends),
            True,
            bar_width,
        )

    if span_days >= config.get_float(conn, "histogram_min_days"):
        print()
        end_day = (end - timedelta(seconds=1)).date() if end > start else start.date()
        _print_histogram(conn, start.date(), end_day, by_state, split_weekends)
