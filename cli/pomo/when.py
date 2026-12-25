"""Lenient datetime parsing for ``--before`` / ``--after``.

Accepted forms (fields may be omitted from the right)::

    YYYY
    YYYY-MM
    YYYY-MM-DD
    YYYY-MM-DD HH
    YYYY-MM-DD HH:MM
    YYYY-MM-DD HH:MM:SS          (``T`` works instead of the space)

A missing tail is treated as a whole period: ``--after 2026-12`` starts at
``2026-12-01 00:00:00`` and ``--before 2026-12`` ends at
``2027-01-01 00:00:00`` (exclusive).  ``--before`` with seconds therefore
includes that very second.
"""

from __future__ import annotations

import re
from datetime import datetime, timedelta

_PATTERN = re.compile(
    r"^(?P<year>\d{4})"
    r"(?:-(?P<month>\d{1,2}))?"
    r"(?:-(?P<day>\d{1,2}))?"
    r"(?:(?:[ T])(?P<hour>\d{1,2})"
    r"(?::(?P<minute>\d{1,2}))?"
    r"(?::(?P<second>\d{1,2}))?)?$"
)


class MomentError(ValueError):
    """The text is not a datetime this parser understands."""


def _next_month(moment: datetime) -> datetime:
    if moment.month == 12:
        return moment.replace(year=moment.year + 1, month=1)
    return moment.replace(month=moment.month + 1)


def parse_moment(text: str, *, end: bool = False) -> datetime:
    """Parse a (possibly partial) datetime into its ``start`` or ``end`` boundary."""
    raw = text.strip()
    match = _PATTERN.match(raw)
    if not match:
        raise MomentError(raw)

    parts = match.groupdict()
    year = int(parts["year"])
    month = int(parts["month"] or 1)
    day = int(parts["day"] or 1)
    hour = int(parts["hour"] or 0)
    minute = int(parts["minute"] or 0)
    second = int(parts["second"] or 0)
    try:
        moment = datetime(year, month, day, hour, minute, second)
    except ValueError as exc:
        raise MomentError(raw) from exc

    if not end:
        return moment

    try:
        if parts["second"] is not None:
            return moment + timedelta(seconds=1)
        if parts["minute"] is not None:
            return moment + timedelta(minutes=1)
        if parts["hour"] is not None:
            return moment + timedelta(hours=1)
        if parts["day"] is not None:
            return moment + timedelta(days=1)
        if parts["month"] is not None:
            return _next_month(moment)
        return moment.replace(year=moment.year + 1)
    except (OverflowError, ValueError) as exc:
        raise MomentError(raw) from exc


def pretty(moment: datetime) -> str:
    """Format for prompts and pickers (``YYYY-MM-DD HH:MM:SS``)."""
    return moment.strftime("%Y-%m-%d %H:%M:%S")
