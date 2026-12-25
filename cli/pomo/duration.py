"""Duration parsing for the first positional argument."""

from __future__ import annotations

import re

from .i18n import tr

_TOKEN = re.compile(r"\s*(\d+(?:\.\d+)?)\s*([hHmM]?)")
_UNIT_MINUTES = {"": 1.0, "m": 1.0, "h": 60.0}


class DurationError(ValueError):
    pass


MAX_MINUTES = 24 * 60  # fallback; the live value is settings.max_duration_minutes


def parse_duration(text: str, max_minutes: float = MAX_MINUTES) -> float:
    """Parse ``25``, ``90m``, ``1.5h`` or a compound such as ``1h30m`` into minutes."""
    raw = (text or "").strip()
    if not raw:
        raise DurationError(tr("duration.empty"))

    total = 0.0
    matched = 0
    pos = 0
    while pos < len(raw):
        match = _TOKEN.match(raw, pos)
        if not match or match.end() == pos:
            raise DurationError(tr("duration.invalid", text=text))
        value = float(match.group(1))
        unit = match.group(2).lower()
        if unit == "" and matched > 0:
            # "1h30" -> 30 minutes, keeps compound input friendly
            unit = "m"
        total += value * _UNIT_MINUTES[unit]
        matched += 1
        pos = match.end()

    if total <= 0:
        raise DurationError(tr("duration.positive"))
    if total > max_minutes:
        raise DurationError(tr("duration.too_long", hours=max_minutes / 60.0))
    return round(total, 4)


def fmt_minutes(minutes: float) -> str:
    """Human friendly minute formatting: ``25`` -> ``25m``, ``1.5`` -> ``1.5m``."""
    if abs(minutes - round(minutes)) < 1e-9:
        return f"{int(round(minutes))}m"
    return f"{minutes:.1f}m"
