"""Background runner: sleeps until a pomo is due, or waits until an open session stops."""

from __future__ import annotations

import sys
import time
from datetime import timedelta

from . import config, db, notify
from .duration import fmt_minutes
from .i18n import tr

POLL_SECONDS = 5.0  # fallback; the live value is settings.poll_seconds


def log(message: str) -> None:
    stamp = db.now().strftime("%Y-%m-%d %H:%M:%S")
    print(f"[{stamp}] {message}", file=sys.stderr, flush=True)


def sleep_until(target, poll: float = POLL_SECONDS) -> None:
    """Sleep in short chunks so clock jumps / suspend are picked up."""
    while True:
        remaining = (target - db.now()).total_seconds()
        if remaining <= 0:
            return
        time.sleep(min(remaining, poll))


def build_message(data: dict) -> tuple:
    """Return ``(title, body)`` for the popup of a finished pomo."""
    started = db.parse_iso(data["at"])
    minutes = fmt_minutes(float(data.get("minutes") or 0))
    extras = []
    if data.get("tag"):
        extras.append(f"tag: {data['tag']}")
    if data.get("mark"):
        extras.append(f"mark: {data['mark']}")
    detail = "  |  ".join(extras) if extras else tr("notify.no_meta")

    body = "\n".join(
        [
            tr("notify.head", mins=minutes),
            detail,
            tr("notify.started", at=started.strftime("%Y-%m-%d %H:%M:%S")),
            tr("notify.hint"),
        ]
    )
    return tr("notify.title", mins=minutes), body


def run(pomo_id: str) -> int:
    conn = db.connect()
    poll = config.get_float(conn, "poll_seconds")
    data = db.get_running_session(conn)
    if not data or data.get("id") != pomo_id:
        log(tr("timer.missing", id=pomo_id))
        return 1

    if float(data.get("minutes") or 0) <= 0:
        log(tr("timer.flow_started", id=pomo_id))
        while True:
            time.sleep(poll)
            current = db.get_running_session(conn)
            if not current or current.get("id") != pomo_id:
                return 0

    started = db.parse_iso(data["at"])
    minutes = float(data.get("minutes") or 0)
    target = started + timedelta(minutes=minutes)
    log(
        tr(
            "timer.started",
            id=pomo_id,
            mins=fmt_minutes(minutes),
            end=db.iso(target),
        )
    )

    sleep_until(target, poll)

    current = db.get_running_session(conn)
    if not current or current.get("id") != pomo_id:
        return 0
    data = current
    title, message = build_message(data)
    choice, backend, problems = notify.notify_and_wait(title, message)
    for problem in problems:
        log(tr("notify.unavailable", problem=problem))
    log(tr("notify.result", choice=choice, backend=backend))

    # Discard leaves no row at all. Done records the session in pomos with the
    # whole wall-clock time from start through popup dismissal.
    done = choice != "discard"
    elapsed = db.elapsed_minutes(db.parse_iso(data["at"]))
    if done:
        db.record_session(
            conn,
            pomo_id,
            db.parse_iso(data["at"]),
            elapsed,
            data.get("tag"),
            data.get("mark"),
            target_minutes=float(data.get("minutes") or 0),
        )
    current = db.get_running_session(conn)
    if current and current.get("id") == pomo_id:
        db.clear_running_session(conn)
        conn.commit()
    log(tr("timer.recorded", id=pomo_id, done=done))
    return 0
