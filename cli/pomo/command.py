"""fzf pickers for tags, marks, states and recorded timestamps.

All pickers in this module are interactive helpers for the CLI: single and
multi-select tag/mark catalogue lists, state selection, and recorded session
timestamps (single and multi-select).
"""

from __future__ import annotations

import shutil
import sqlite3
import subprocess
from datetime import datetime
from typing import Callable, List, Optional, Sequence

from . import db
from .i18n import tr

FZF_HEIGHT = "40%"

Runner = Callable[[Sequence[str]], Optional[str]]


class FzfMissing(RuntimeError):
    """fzf is not installed (or not on PATH)."""


class NoRecords(RuntimeError):
    """There is nothing to pick inside the configured window."""


def _single_line(value: object) -> str:
    """Replace line breaks so a tag/mark can never split a command or a row."""
    return str(value).replace("\r", " ").replace("\n", " ")


def _one_line(value: object) -> str:
    """Collapse whitespace so one record always occupies one fzf line."""
    return " ".join(_single_line(value).replace("\t", " ").split())


def _run_fzf(
    lines: Sequence[str],
    *,
    nth: Optional[str] = None,
    with_nth: str = "1",
    header: Optional[str] = None,
    prompt: str = "pomo > ",
    reverse: bool = True,
    multi: bool = False,
) -> Optional[str]:
    binary = shutil.which("fzf")
    if binary is None:
        raise FzfMissing(tr("command.fzf_missing"))
    args = [
        binary,
        "--height=" + FZF_HEIGHT,
        "--multi" if multi else "--no-multi",
        "--delimiter=\t",
        "--with-nth=" + with_nth,
    ]
    if reverse:
        args.append("--reverse")
    if nth:
        args.append("--nth=" + nth)
    args += [
        "--header=" + (header or tr("command.header")),
        "--prompt=" + prompt,
    ]
    try:
        proc = subprocess.run(
            args,
            input="\n".join(lines) + "\n",
            capture_output=True,
            text=True,
        )
    except OSError as exc:
        raise FzfMissing(tr("command.fzf_missing")) from exc
    if proc.returncode != 0:
        return None
    return proc.stdout.strip("\n") or None


# ------------------------------------------------------- tag / mark pickers


NEW_CHOICE = "new"


def _ask_new(kind: str) -> str:
    prompt = tr("picker.new_tag" if kind == "tag" else "picker.new_mark")
    try:
        value = input(prompt).strip()
    except EOFError:
        print()
        return ""
    return value


def pick_category(
    conn: sqlite3.Connection,
    kind: str,
    runner: Optional[Runner] = None,
    ask: Optional[Callable[[str], str]] = None,
    *,
    allow_new: bool = True,
) -> Optional[str]:
    """Pick an existing tag/mark, or ``(new)`` to type a brand new one.

    The list comes from the ``tags`` / ``marks`` catalogue.  ``(new)`` is the
    first input line: with fzf's default (non-reverse) layout it sits at the
    bottom, next to the prompt, and is the default selection.
    """
    table, column = ("tags", "tag") if kind == "tag" else ("marks", "mark")
    rows = conn.execute(f"SELECT {column} FROM {table} ORDER BY {column}").fetchall()
    values = [row[column] for row in rows if row[column]]

    lines: List[str] = []
    if allow_new:
        lines.append(f"{tr('picker.new')}\t{NEW_CHOICE}")
    lines.extend(f"{value}\t{index}" for index, value in enumerate(values))
    if not lines:
        raise NoRecords(tr("catalog.empty"))

    if runner is None:
        runner = lambda items: _run_fzf(  # noqa: E731 - tiny adapter
            items,
            nth="1",
            header=tr("picker.header_tag" if kind == "tag" else "picker.header_mark"),
            prompt=f"{kind} > ",
            reverse=False,
        )
    selected = runner(lines)
    if not selected:
        return None

    choice = selected.rsplit("\t", 1)[-1]
    if choice == NEW_CHOICE:
        value = (ask or _ask_new)(kind).strip()
        return value or None
    try:
        return values[int(choice)]
    except (ValueError, IndexError):
        return None


def _selection_lines(selected) -> List[str]:
    if not selected:
        return []
    if isinstance(selected, str):
        return [line for line in selected.splitlines() if line]
    return list(selected)


def pick_category_multi(
    conn: sqlite3.Connection,
    kind: str,
    runner=None,
) -> List[str]:
    """Pick one or more tags/marks from the catalogue (fzf multi-select)."""
    table, column = ("tags", "tag") if kind == "tag" else ("marks", "mark")
    rows = conn.execute(f"SELECT {column} FROM {table} ORDER BY {column}").fetchall()
    values = [row[column] for row in rows if row[column]]
    if not values:
        raise NoRecords(tr("catalog.empty"))
    lines = [f"{value}\t{index}" for index, value in enumerate(values)]

    if runner is None:
        runner = lambda items: _run_fzf(  # noqa: E731 - tiny adapter
            items,
            nth="1",
            header=tr(f"picker.header_{kind}_multi"),
            prompt=f"{kind} > ",
            multi=True,
        )
    selected = runner(lines)
    picks: List[str] = []
    for line in _selection_lines(selected):
        choice = line.rsplit("\t", 1)[-1]
        try:
            value = values[int(choice)]
        except (ValueError, IndexError):
            continue
        if value not in picks:
            picks.append(value)
    return picks


# ---------------------------------------------------------- state picker


def pick_state(runner: Optional[Runner] = None) -> Optional[str]:
    """Pick one of the valid states with fzf."""
    from .i18n import state_with_label
    from .stats import VALID_STATES

    lines = [f"{state_with_label(state)}\t{state}" for state in VALID_STATES]
    if runner is None:
        runner = lambda items: _run_fzf(  # noqa: E731 - tiny adapter
            items,
            nth="1",
            header=tr("picker.header_state"),
            prompt="state > ",
        )
    selected = runner(lines)
    if not selected:
        return None
    return selected.rsplit("\t", 1)[-1]


# ------------------------------------------------------- datetime picker


def moment_rows(conn: sqlite3.Connection) -> List[sqlite3.Row]:
    return conn.execute(
        "SELECT at, tag, mark FROM pomos ORDER BY at DESC, rowid DESC"
    ).fetchall()


def pick_moment_multi(conn: sqlite3.Connection, runner=None) -> List[datetime]:
    """Pick one or more recorded timestamps with fzf (multi-select)."""
    rows = moment_rows(conn)
    if not rows:
        raise NoRecords(tr("picker.no_moments"))
    lines = []
    for row in rows:
        extras = []
        if row["tag"]:
            extras.append(f"#{_one_line(row['tag'])}")
        if row["mark"]:
            extras.append(_one_line(row["mark"]))
        label = db.parse_iso(row["at"]).strftime("%Y-%m-%d %H:%M:%S")
        suffix = "  " + "  ".join(extras) if extras else ""
        lines.append(f"{label}{suffix}\t{row['at']}")

    if runner is None:
        runner = lambda items: _run_fzf(  # noqa: E731 - tiny adapter
            items,
            nth="1",
            header=tr("picker.header_moment_multi"),
            prompt="when > ",
            multi=True,
        )
    picked: List[datetime] = []
    for line in _selection_lines(runner(lines)):
        at = line.rsplit("\t", 1)[-1]
        try:
            moment = db.parse_iso(at)
        except ValueError:
            continue
        if moment not in picked:
            picked.append(moment)
    return picked


def pick_moment(conn: sqlite3.Connection, runner: Optional[Runner] = None) -> Optional[datetime]:
    """Pick one recorded session timestamp for ``--before`` / ``--after``."""
    rows = moment_rows(conn)
    if not rows:
        raise NoRecords(tr("picker.no_moments"))

    lines = []
    for row in rows:
        extras = []
        if row["tag"]:
            extras.append(f"#{_one_line(row['tag'])}")
        if row["mark"]:
            extras.append(_one_line(row["mark"]))
        label = db.parse_iso(row["at"]).strftime("%Y-%m-%d %H:%M:%S")
        suffix = "  " + "  ".join(extras) if extras else ""
        lines.append(f"{label}{suffix}\t{row['at']}")

    if runner is None:
        runner = lambda items: _run_fzf(  # noqa: E731 - tiny adapter
            items,
            nth="1",
            header=tr("picker.header_moment"),
            prompt="when > ",
        )
    selected = runner(lines)
    if not selected:
        return None
    return db.parse_iso(selected.rsplit("\t", 1)[-1])
