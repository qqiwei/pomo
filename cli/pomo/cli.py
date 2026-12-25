"""Command line entry point for pomo."""

from __future__ import annotations

import argparse
import os
import sqlite3
import sys
from datetime import timedelta
from types import SimpleNamespace
from typing import Optional, Tuple

from . import __version__, command, completion, config, db, i18n, session, stats, when
from .duration import DurationError, fmt_minutes, parse_duration
from .i18n import tr

#: ``argparse`` marker for "--tag / --mark / --before / --after without a value":
#: the option is present, the value must be chosen with fzf.
PICK = object()

#: ``--delete --tag/--mark null``: match sessions whose column is SQL ``NULL``.
NULL_FILTER = object()


def _positive_days(text: str) -> float:
    try:
        value = float(text)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"invalid number: {text!r}") from exc
    if value <= 0:
        raise argparse.ArgumentTypeError("DAYS must be greater than 0")
    return value


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="pomo",
        usage="pomo <command> [options]",
        description=tr("app.description"),
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=tr("app.epilog"),
        add_help=False,
    )
    sub = parser.add_subparsers(dest="action", metavar="COMMAND")

    p_start = sub.add_parser("start", add_help=False)
    p_start.add_argument(
        "--duration", metavar="DURATION", help=tr("help.duration")
    ).completer = completion.complete_duration
    p_start.add_argument(
        "--tag", nargs="?", const=PICK, metavar="TAG", help=tr("help.tag")
    ).completer = completion.complete_tag
    p_start.add_argument(
        "--mark", nargs="?", const=PICK, metavar="MARK", help=tr("help.mark")
    ).completer = completion.complete_mark

    p_stop = sub.add_parser("stop", add_help=False)
    p_stop.add_argument("--discard", action="store_true", help=tr("help.stop_discard"))

    sub.add_parser("status", add_help=False)

    for name in ("tag", "mark"):
        p_meta = sub.add_parser(name, add_help=False)
        group = p_meta.add_mutually_exclusive_group()
        group.add_argument(
            "--new", nargs="?", const=PICK, metavar=name.upper(), help=tr("help.new")
        )
        group.add_argument("--list", action="store_true", help=tr("help.list"))

    p_state = sub.add_parser("state", add_help=False)
    state_group = p_state.add_mutually_exclusive_group()
    state_group.add_argument(
        "--set", nargs="?", const=PICK, metavar="STATE", dest="state_value",
        help=tr("help.state_set"),
    ).completer = completion.complete_state
    state_group.add_argument("--list", action="store_true", help=tr("help.state_list"))

    sub.add_parser("filepath", add_help=False)

    p_days = sub.add_parser("days", add_help=False)
    p_days.add_argument(
        "--tag", nargs="*", default=None, metavar="TAG", help=tr("help.days_tag")
    ).completer = completion.complete_tag
    p_days.add_argument(
        "--mark", nargs="*", default=None, metavar="MARK", help=tr("help.days_mark")
    ).completer = completion.complete_mark
    p_days.add_argument(
        "--at", nargs="*", default=None, metavar="DATETIME", help=tr("help.days_at")
    ).completer = completion.complete_moment
    p_days.add_argument(
        "--at-range", nargs="*", default=None, metavar="DATETIME",
        help=tr("help.days_at_range"),
    ).completer = completion.complete_moment
    p_days.add_argument("--state", action="store_true", help=tr("help.days_state"))
    p_days.add_argument(
        "--no-split-weekends", dest="split_weekends", action="store_false", default=None,
        help=tr("help.days_no_split_weekends"),
    )

    p_list = sub.add_parser("list", add_help=False)
    p_list.add_argument(
        "--tag", nargs="*", default=None, metavar="TAG", help=tr("help.list_tag")
    ).completer = completion.complete_tag
    p_list.add_argument(
        "--mark", nargs="*", default=None, metavar="MARK", help=tr("help.list_mark")
    ).completer = completion.complete_mark
    p_list.add_argument(
        "--at", nargs="*", default=None, metavar="DATETIME", help=tr("help.list_at")
    ).completer = completion.complete_moment
    p_list.add_argument(
        "--at-range", nargs="*", default=None, metavar="DATETIME",
        help=tr("help.list_at_range"),
    ).completer = completion.complete_moment
    p_list.add_argument(
        "-days", "--days", dest="days", type=_positive_days, metavar="DAYS",
        help=tr("help.list_days"),
    )

    p_delete = sub.add_parser("delete", add_help=False)
    p_delete.add_argument(
        "--tag", nargs="*", default=None, metavar="TAG", help=tr("help.delete_tag")
    ).completer = completion.complete_tag
    p_delete.add_argument(
        "--mark", nargs="*", default=None, metavar="MARK", help=tr("help.delete_mark")
    ).completer = completion.complete_mark
    p_delete.add_argument(
        "--at", nargs="*", default=None, metavar="DATETIME", help=tr("help.delete_at")
    ).completer = completion.complete_moment
    p_delete.add_argument(
        "--at-range", nargs="*", default=None, metavar="DATETIME", help=tr("help.delete_at_range")
    ).completer = completion.complete_moment

    p_help = sub.add_parser(
        "help", add_help=False, description=tr("help.help_usage")
    )
    p_help.add_argument("topic", nargs="?", help=argparse.SUPPRESS)
    parser._pomo_parsers = sub.choices
    # The command list already appears in the epilog, so drop argparse's
    # generated "positional arguments: COMMAND" block entirely.
    parser._action_groups.remove(parser._subparsers)
    return parser


def _state_line(state: str, changed) -> str:
    since = tr("state.since", at=changed.strftime("%Y-%m-%d %H:%M")) if changed else tr("state.default")
    return tr("state.line", state=state, label=i18n.state_label(state), since=since)


def _running_text(conn: sqlite3.Connection, info: dict) -> str:
    """Render a running session with the widths configured in settings."""
    return session.format_running(
        info,
        label_width=config.get_int(conn, "label_width"),
        progress_width=config.get_int(conn, "progress_bar_width"),
    )


def cmd_status(conn: sqlite3.Connection) -> int:
    print(f"pomo {__version__}")
    state, changed = stats.current_state(conn)
    print(_state_line(state, changed))
    print()

    running = session.get_running(conn)
    if running:
        print(_running_text(conn, running))
    else:
        print(tr("status.no_running"))
    return 0


class PickCanceled(Exception):
    """The user pressed Esc (or cleared the new tag/mark prompt)."""


class ReservedValue(Exception):
    """A tag/mark used a reserved word such as ``null``."""


class CategoryTooLong(Exception):
    """A tag/mark exceeded the shared 24-character limit."""


def _resolve_category(
    conn: sqlite3.Connection,
    value,
    kind: str,
    *,
    allow_new: bool = True,
    allow_null: bool = False,
):
    """Turn ``PICK`` into a tag/mark chosen with fzf; plain values pass through."""
    if value is PICK:
        value = command.pick_category(conn, kind, allow_new=allow_new)
        if value is None:
            raise PickCanceled
    if db.is_null_token(value):
        if allow_null:
            return NULL_FILTER
        raise ReservedValue(tr("error.reserved_null"))
    if isinstance(value, str) and len(value) > 24:
        raise CategoryTooLong(tr("error.category_too_long", max=24))
    return value


def _edit_line(prompt: str, initial: str) -> Optional[str]:
    """Read one line with ``initial`` already on it (cursor at the end).

    Interactive terminals get a small raw-mode line editor: the selected
    datetime is pre-filled text that can be edited in place, and Enter submits
    it (unchanged or not).  Non-interactive runs fall back to ``input`` with
    the value shown in brackets, where an empty answer keeps it.
    """
    if not sys.stdin.isatty():
        try:
            answer = input(f"{prompt}[{initial}] ")
        except EOFError:
            print()
            return None
        return answer.strip() or initial

    import select
    import termios
    import tty

    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    buffer = initial
    cursor = len(buffer)

    def draw() -> None:
        sys.stdout.write("\r\x1b[K" + prompt + buffer)
        back = len(buffer) - cursor
        if back:
            sys.stdout.write(f"\x1b[{back}D")
        sys.stdout.flush()

    def read_escape() -> bytes:
        sequence = b""
        for _ in range(5):
            if not select.select([fd], [], [], 0.05)[0]:
                break
            chunk = os.read(fd, 1)
            if not chunk:
                break
            sequence += chunk
            if chunk == b"~" or (len(sequence) > 1 and chunk.isalpha()):
                break
        return sequence

    try:
        tty.setcbreak(fd)
        draw()
        while True:
            key = os.read(fd, 1)
            if not key:
                return None
            if key in (b"\r", b"\n"):
                break
            if key == b"\x04":
                return None
            if key == b"\x03":
                raise KeyboardInterrupt
            if key in (b"\x7f", b"\x08"):
                if cursor:
                    buffer = buffer[: cursor - 1] + buffer[cursor:]
                    cursor -= 1
            elif key == b"\x15":  # Ctrl-U
                buffer, cursor = "", 0
            elif key == b"\x01":  # Ctrl-A
                cursor = 0
            elif key == b"\x05":  # Ctrl-E
                cursor = len(buffer)
            elif key == b"\x1b":
                sequence = read_escape()
                if sequence in (b"[D", b"OD"):
                    cursor = max(0, cursor - 1)
                elif sequence in (b"[C", b"OC"):
                    cursor = min(len(buffer), cursor + 1)
                elif sequence in (b"[H", b"OH", b"[1~", b"[7~"):
                    cursor = 0
                elif sequence in (b"[F", b"OF", b"[4~", b"[8~"):
                    cursor = len(buffer)
                elif sequence == b"[3~" and cursor < len(buffer):
                    buffer = buffer[:cursor] + buffer[cursor + 1 :]
                elif not sequence:
                    return None
            elif 32 <= ord(key) <= 126:
                buffer = buffer[:cursor] + key.decode() + buffer[cursor:]
                cursor += 1
            draw()
        sys.stdout.write("\n")
        return buffer
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)


def _resolve_moment(conn: sqlite3.Connection, value, *, end: bool):
    if value is PICK:
        picked = command.pick_moment(conn)
        if picked is None:
            raise PickCanceled
        original = when.pretty(picked)
        edited = _edit_line(tr("picker.moment_edit"), original)
        if edited is None:
            raise PickCanceled
        return when.parse_moment(edited.strip() and edited or original, end=end)
    return when.parse_moment(str(value), end=end)


def _attach_meta(conn: sqlite3.Connection, kind: str, value: str) -> int:
    """Attach a tag/mark to the running session (bare ``pomo tag|mark``)."""
    running = session.get_running(conn)
    if not running:
        print(tr("update.none"), file=sys.stderr)
        return 1
    kwargs = {kind: value}
    db.update_session_meta(conn, running["id"], **kwargs)
    running[kind] = value or None
    print(tr("update.done"))
    print(_running_text(conn, running))
    return 0


def cmd_update(conn: sqlite3.Connection, args) -> int:
    """Update tag/mark on the running session, or catalogue them when idle."""
    tag = _resolve_category(conn, args.tag, "tag")
    mark = _resolve_category(conn, args.mark, "mark")

    running = session.get_running(conn)
    if not running:
        added = []
        if tag:
            existed = conn.execute(
                "SELECT 1 FROM tags WHERE tag = ?", (tag,)
            ).fetchone() is not None
            db.ensure_tag(conn, tag)
            added.append(("tag", tag, existed))
        if mark:
            existed = conn.execute(
                "SELECT 1 FROM marks WHERE mark = ?", (mark,)
            ).fetchone() is not None
            db.ensure_mark(conn, mark)
            added.append(("mark", mark, existed))
        conn.commit()
        if not added:
            print(tr("update.none"), file=sys.stderr)
            return 1
        for kind, value, existed in added:
            key = "catalog.exists" if existed else "catalog.added"
            print(tr(key, kind=kind, value=value))
        return 0

    tag_set = tag is not None
    mark_set = mark is not None
    db.update_session_meta(
        conn,
        running["id"],
        tag=tag if tag_set else db.UNSET,
        mark=mark if mark_set else db.UNSET,
    )
    if tag_set:
        running["tag"] = tag or None
    if mark_set:
        running["mark"] = mark or None

    print(tr("update.done"))
    print(_running_text(conn, running))
    return 0


def cmd_start(conn: sqlite3.Connection, args) -> int:
    flow = args.duration is None
    if flow:
        minutes = 0.0
    else:
        try:
            minutes = parse_duration(
                args.duration,
                max_minutes=config.get_float(conn, "max_duration_minutes"),
            )
        except DurationError as exc:
            print(f"pomo: {exc}", file=sys.stderr)
            return 2
    tag = _resolve_category(conn, args.tag, "tag")
    mark = _resolve_category(conn, args.mark, "mark")
    if tag is None:
        tag = db.get_pending_tag(conn)
    if mark is None:
        mark = db.get_pending_mark(conn)
    needs_first_state = not stats.load_states(conn)
    first_state = "vacation"
    if needs_first_state and sys.stdin.isatty() and sys.stdout.isatty():
        try:
            answer = stats.normalize_state(input(tr("state.first_prompt")).strip())
        except EOFError:
            print()
            answer = ""
        if answer in stats.VALID_STATES:
            first_state = answer

    try:
        info = session.start(
            conn,
            minutes,
            tag=tag,
            mark=mark,
            flow=flow,
        )
    except session.AlreadyRunning as exc:
        print(tr("start.duplicate"), file=sys.stderr)
        print(_running_text(conn, exc.info), file=sys.stderr)
        return 1
    if needs_first_state:
        stats.initialize_state(conn, first_state)
    db.clear_pending(conn)
    print(session.format_started(info, config.get_int(conn, "label_width")))
    return 0


def cmd_stop(conn: sqlite3.Connection, args) -> int:
    """Stop the running session: normal by default, ``--discard`` to skip stats."""
    running = session.get_running(conn)
    if not running:
        print(tr("kill.none"))
        return 1
    print(_running_text(conn, running))
    done = not args.discard
    killed = session.kill(conn, done=done)
    if not killed:
        print(tr("kill.none"))
        return 1
    if done:
        print("■ " + tr("kill.done", elapsed=killed.get("elapsed", 0.0)))
    else:
        print("■ " + tr("kill.discarded", elapsed=killed.get("elapsed", 0.0)))
    return 0


def cmd_catalog(conn: sqlite3.Connection, args, kind: str) -> int:
    """``pomo tag|mark``: manage the catalogue or attach one to the running pomo."""
    if args.list:
        rows = db.tag_rows(conn) if kind == "tag" else db.mark_rows(conn)
        if not rows:
            print(tr("catalog.empty"))
            return 0
        for row in rows:
            flag = "true" if row["aggregated"] else "false"
            print(f"{row[kind]}\t{flag}")
        return 0

    value = _resolve_category(conn, args.new if args.new is not None else PICK, kind)
    if session.get_running(conn):
        return _attach_meta(conn, kind, value)

    if kind == "tag":
        db.set_pending_tag(conn, value)
    else:
        db.set_pending_mark(conn, value)
    conn.commit()
    if value:
        print(tr("catalog.pending", kind=kind, value=value))
    else:
        print(tr("catalog.pending_cleared", kind=kind))
    return 0


def _delete_catalog(conn: sqlite3.Connection, tags, marks) -> None:
    for tag in tags or []:
        if tag is not NULL_FILTER:
            db.delete_tag(conn, tag)
    for mark in marks or []:
        if mark is not NULL_FILTER:
            db.delete_mark(conn, mark)


def _resolve_multi_category(conn: sqlite3.Connection, values, kind: str):
    """Resolve a ``delete --tag/--mark`` filter (explicit values or fzf multi)."""
    if values is None:
        return None
    if len(values) == 0:
        picked = command.pick_category_multi(conn, kind)
        if not picked:
            raise PickCanceled
        return picked
    out = []
    for value in values:
        if db.is_null_token(value):
            out.append(NULL_FILTER)
        else:
            out.append(value)
    return out


def _resolve_at_values(conn: sqlite3.Connection, values):
    if values is None:
        return None
    if len(values) == 0:
        picked = command.pick_moment_multi(conn)
        if not picked:
            raise PickCanceled
        return [(moment, moment + timedelta(seconds=1)) for moment in picked]
    return [
        (when.parse_moment(value, end=False), when.parse_moment(value, end=True))
        for value in values
    ]


def _resolve_at_range(conn: sqlite3.Connection, values):
    if values is None:
        return None
    if len(values) == 0:
        picked = command.pick_moment_multi(conn)
        if not picked:
            raise PickCanceled
        low, high = min(picked), max(picked)
        return (low, high + timedelta(seconds=1))
    if len(values) != 2:
        raise ValueError(tr("error.at_range_pair"))
    return (
        when.parse_moment(values[0], end=False),
        when.parse_moment(values[1], end=True),
    )


def _interval_clause(intervals):
    clauses = []
    params: list = []
    for start, end in intervals:
        clauses.append("(at >= ? AND at < ?)")
        params.extend([db.iso(start), db.iso(end)])
    return "(" + " OR ".join(clauses) + ")", params


def _resolve_filters(conn: sqlite3.Connection, args):
    tags = _resolve_multi_category(conn, args.tag, "tag")
    marks = _resolve_multi_category(conn, args.mark, "mark")
    at_intervals = _resolve_at_values(conn, args.at)
    at_range = _resolve_at_range(conn, args.at_range)
    return tags, marks, at_intervals, at_range


def _filters_where(tags, marks, at_intervals, at_range):
    where = []
    params: list = []
    if tags is not None:
        clauses = []
        sub: list = []
        names = [tag for tag in tags if tag is not NULL_FILTER]
        if names:
            clauses.append(f"tag IN ({','.join('?' * len(names))})")
            sub.extend(names)
        if any(tag is NULL_FILTER for tag in tags):
            clauses.append("tag IS NULL")
        where.append("(" + " OR ".join(clauses) + ")")
        params.extend(sub)
    if marks is not None:
        clauses = []
        sub = []
        names = [mark for mark in marks if mark is not NULL_FILTER]
        if names:
            clauses.append(f"mark IN ({','.join('?' * len(names))})")
            sub.extend(names)
        if any(mark is NULL_FILTER for mark in marks):
            clauses.append("mark IS NULL")
        where.append("(" + " OR ".join(clauses) + ")")
        params.extend(sub)
    if at_intervals is not None:
        clause, sub = _interval_clause(at_intervals)
        where.append(clause)
        params.extend(sub)
    if at_range is not None:
        clause, sub = _interval_clause([at_range])
        where.append(clause)
        params.extend(sub)
    return where, params


def cmd_days(conn: sqlite3.Connection, args) -> int:
    """``pomo days``: summary filtered like delete, optionally grouped by state."""
    try:
        tags, marks, at_intervals, at_range = _resolve_filters(conn, args)
    except ValueError as exc:
        print(f"pomo: {exc}", file=sys.stderr)
        return 2
    except when.MomentError as exc:
        print(tr("delete.invalid_moment", value=exc), file=sys.stderr)
        return 2

    where, params = _filters_where(tags, marks, at_intervals, at_range)
    has_time = at_intervals is not None or at_range is not None
    now = db.now()
    if has_time:
        intervals = list(at_intervals or [])
        if at_range is not None:
            intervals.append(at_range)
        start = min(item[0] for item in intervals)
        end = max(item[1] for item in intervals)
        span_days = max(0.0, (end - start).total_seconds() / 86400.0)
    else:
        span_days = config.get_float(conn, "lookup_days")
        end = now
        start = end - timedelta(days=span_days)
        where.append("at >= ?")
        params.append(db.iso(start))

    stats.print_days(
        conn,
        where=where,
        params=params,
        by_state=bool(args.state),
        start=start,
        end=end,
        span_days=span_days,
        split_weekends=args.split_weekends,
    )
    return 0


def cmd_list(conn: sqlite3.Connection, args) -> int:
    """``pomo list``: select rows from ``pomos`` with delete-like filters."""
    try:
        tags, marks, at_intervals, at_range = _resolve_filters(conn, args)
    except ValueError as exc:
        print(f"pomo: {exc}", file=sys.stderr)
        return 2
    except when.MomentError as exc:
        print(tr("delete.invalid_moment", value=exc), file=sys.stderr)
        return 2

    where, params = _filters_where(tags, marks, at_intervals, at_range)
    if args.days is not None:
        start = db.now() - timedelta(days=args.days)
        where.append("at >= ?")
        params.append(db.iso(start))
    stats.print_pomo_rows(conn, where, params)
    return 0


def cmd_delete(conn: sqlite3.Connection, args) -> int:
    """``pomo delete``: remove sessions by tag/mark/at/at-range."""
    try:
        tags, marks, at_intervals, at_range = _resolve_filters(conn, args)
    except ValueError as exc:
        print(f"pomo: {exc}", file=sys.stderr)
        return 2
    except when.MomentError as exc:
        print(tr("delete.invalid_moment", value=exc), file=sys.stderr)
        return 2

    where, params = _filters_where(tags, marks, at_intervals, at_range)

    rows = conn.execute(
        f"SELECT * FROM pomos WHERE {' AND '.join(where)} ORDER BY at, rowid",
        params,
    ).fetchall()

    running = session.get_running(conn)
    running_id = running["id"] if running else None
    deletable = [row for row in rows if row["id"] != running_id]
    skipped = len(rows) - len(deletable)

    if not deletable:
        if skipped:
            print(tr("delete.running_skipped"))
        print(tr("delete.nothing"))
        return 0

    first = db.parse_iso(deletable[0]["at"])
    last = db.parse_iso(deletable[-1]["at"])
    print(
        tr(
            "delete.summary",
            n=len(deletable),
            first=when.pretty(first),
            last=when.pretty(last),
        )
    )
    if skipped:
        print(tr("delete.running_skipped"))
    try:
        answer = input(tr("delete.confirm")).strip().lower()
    except EOFError:
        print()
        print(tr("delete.cancelled"))
        return 0
    if answer not in {"y", "yes"}:
        print(tr("delete.cancelled"))
        return 0

    stats.remove_from_days(conn, deletable)
    db.delete_pomos(conn, [row["id"] for row in deletable])
    _delete_catalog(conn, tags, marks)
    conn.commit()
    counted = sum(
        float(row["minutes"]) for row in deletable if row["days_done"]
    )
    print(tr("delete.done", n=len(deletable), mins=fmt_minutes(counted)))
    return 0


def cmd_state(conn: sqlite3.Connection, value, list_states: bool = False) -> int:
    if list_states:
        rows = conn.execute("SELECT since, state FROM states ORDER BY since").fetchall()
        if not rows:
            print(tr("state.history.none"))
            return 0
        for row in rows:
            state = stats.normalize_state(row["state"])
            print(f"{row['since'].replace('T', ' ')}  {state}")
        return 0
    if value is None:
        state, _ = stats.current_state(conn)
        print(state)
        return 0
    if value is PICK:
        value = command.pick_state()
        if value is None:
            raise PickCanceled

    running = session.get_running(conn)
    if running:
        print(tr("state.blocked"), file=sys.stderr)
        print(_running_text(conn, running), file=sys.stderr)
        return 1

    try:
        previous, state, stamp, recorded = stats.set_state(conn, value)
    except ValueError as exc:
        print(f"pomo: {exc}", file=sys.stderr)
        return 2

    if not recorded:
        since = (
            tr("state.since", at=stamp.strftime("%Y-%m-%d %H:%M")) if stamp else tr("state.default")
        )
        print(
            tr(
                "state.unchanged",
                state=state,
                label=i18n.state_label(state),
                since=since,
            )
        )
    else:
        print(
            tr(
                "state.switched",
                previous=previous,
                state=state,
                at=stamp.strftime("%Y-%m-%d %H:%M"),
            )
        )
    return 0


def _enable_completion(parser: argparse.ArgumentParser) -> None:
    """Hook argcomplete into the parser when it is importable.

    Completion is best effort: if argcomplete cannot be imported, every
    command still works, so it is imported here (never at module import time).
    """
    try:
        import argcomplete
    except ImportError:
        return
    argcomplete.autocomplete(parser)


def main(argv: Optional[list] = None) -> int:
    from_shell = argv is None
    argv = list(sys.argv[1:] if from_shell else argv)

    # hidden entry point used by the detached background timer
    if argv and argv[0] == "_run":
        from .timer import run as run_timer

        return run_timer(argv[1]) if len(argv) > 1 else 2

    parser = build_parser()
    if from_shell:
        _enable_completion(parser)
    args = parser.parse_args(argv)

    if args.action == "help":
        topic = args.topic
        if topic is None:
            parser.print_help()
            return 0
        target = parser._pomo_parsers.get(topic)
        if target is None:
            parser.error(f"unknown command: {topic}")
        target.print_help()
        return 0

    if args.action == "delete":
        if not any(
            value is not None
            for value in (args.tag, args.mark, args.at, args.at_range)
        ):
            parser.error(tr("error.delete_needs_filter"))

    if args.action == "filepath":
        print(db.db_path())
        return 0

    try:
        conn = db.connect()
    except sqlite3.Error as exc:
        print(tr("error.db_open", path=db.db_path(), error=exc), file=sys.stderr)
        return 1

    try:
        if args.action in (None, "status"):
            return cmd_status(conn)
        if args.action == "start":
            return cmd_start(conn, args)
        if args.action == "stop":
            return cmd_stop(conn, args)
        if args.action in ("tag", "mark"):
            return cmd_catalog(conn, args, args.action)
        if args.action == "state":
            return cmd_state(conn, args.state_value, args.list)
        if args.action == "days":
            return cmd_days(conn, args)
        if args.action == "list":
            return cmd_list(conn, args)
        if args.action == "delete":
            return cmd_delete(conn, args)
        return cmd_status(conn)
    except (command.FzfMissing, command.NoRecords) as exc:
        print(f"pomo: {exc}", file=sys.stderr)
        return 1
    except PickCanceled:
        return 1
    except (ReservedValue, CategoryTooLong) as exc:
        print(f"pomo: {exc}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("\n" + tr("error.cancelled"), file=sys.stderr)
        return 130
    finally:
        conn.close()
