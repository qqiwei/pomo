"""Shell completion helpers.

These are plain ``(prefix, parsed_args, **kwargs) -> list[str]`` functions, the
signature argcomplete expects.  They are attached to the argparse actions in
``cli.build_parser``; if argcomplete is not installed the attributes are simply
ignored and pomo behaves exactly as before.
"""

from __future__ import annotations

from typing import List

from . import db
from .stats import VALID_STATES

#: suggestions for the duration option
DURATION_OPTIONS = ("25", "5", "10", "15", "30", "45", "50", "60", "90m", "1.5h", "1h30m")


def _filtered(options, prefix: str) -> List[str]:
    return [option for option in options if option.startswith(prefix)]


def complete_state(prefix, parsed_args=None, **kwargs) -> List[str]:
    return _filtered(VALID_STATES, prefix)


def complete_duration(prefix, parsed_args=None, **kwargs) -> List[str]:
    return _filtered(DURATION_OPTIONS, prefix)


def _query(sql: str, column: str) -> List[str]:
    try:
        conn = db.connect()
    except Exception:  # noqa: BLE001 - completion must never blow up
        return []
    try:
        return [row[column] for row in conn.execute(sql).fetchall() if row[column]]
    except Exception:  # noqa: BLE001 - old/partial databases
        return []
    finally:
        conn.close()


def complete_moment(prefix, parsed_args=None, **kwargs) -> List[str]:
    """Recorded session timestamps, handy for ``--before`` / ``--after``."""
    moments = _query(
        "SELECT at FROM pomos ORDER BY at DESC LIMIT 200",
        "at",
    )
    return _filtered([moment.replace("T", " ") for moment in moments], prefix)


def complete_tag(prefix, parsed_args=None, **kwargs) -> List[str]:
    """Tags from the catalogue, so ``-t`` can be reused instead of retyped."""
    tags = _query(
        "SELECT tag FROM tags WHERE tag <> '' ORDER BY tag",
        "tag",
    )
    return _filtered(tags, prefix)


def complete_mark(prefix, parsed_args=None, **kwargs) -> List[str]:
    """Marks from the catalogue, newest session first."""
    marks = _query(
        "SELECT m.mark FROM marks AS m LEFT JOIN ("
        "  SELECT mark, MAX(at) AS last_at FROM pomos "
        "  WHERE mark IS NOT NULL AND mark <> '' GROUP BY mark"
        ") AS p ON p.mark = m.mark "
        "ORDER BY p.last_at DESC, m.mark",
        "mark",
    )
    return _filtered(marks, prefix)
