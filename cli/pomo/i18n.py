"""User-visible English strings and small text helpers.

Everything user visible goes through :func:`tr`.  Unknown keys fall back to the
key itself so a missing message can never crash a command.
"""

from __future__ import annotations

import unicodedata
from typing import Mapping

MESSAGES: Mapping[str, str] = {
        # ---------------------------------------------------------- argparse
        "app.description": (
            "pomo - a command line pomodoro timer: background timing, "
            "click-to-dismiss popups, sqlite tracking and statistics."
        ),
        "app.epilog": """commands and options:
  start      start a session (flow when --duration is omitted)
               --duration DURATION   session length (25, 90m, 1.5h, 1h30m)
               --tag [TAG]           attach a tag; no value: fzf single-select (with (new))
               --mark [MARK]         attach a mark; no value: fzf single-select (with (new))
  stop       stop the running session
               --discard             keep the record but exclude it from statistics
  status     show version and running state (no options)
  tag        attach a tag to the running session, or manage the tag catalogue
               (no options)          fzf single-select (with (new)) and attach it
               --new [TAG]           set/create a tag; no value: fzf single-select
               --list                list the tag catalogue and aggregated flags
  mark       same as tag, for the mark catalogue
               (no options)          fzf single-select (with (new)) and attach it
               --new [MARK]          set/create a mark; no value: fzf single-select
               --list                list the mark catalogue and aggregated flags
  state      show or switch the state
               (no options)          print the raw current state value
               --set [STATE]         switch state; no value: fzf single-select
               --list                list recorded state switches (since, state)
  filepath   print the sqlite database path (no options)
  days       summary statistics (no options: default lookup_days window, by tag)
               --tag [TAG ...]       filter by tags; no values: fzf multi-select ('null' = untagged)
               --mark [MARK ...]     filter by marks; no values: fzf multi-select ('null' = unmarked)
               --at [DATETIME ...]   filter at datetimes; no values: fzf multi-select
               --at-range [DT ...]   filter in a range (two datetimes, or fzf multi-select min..max)
               --state               add a separate state breakdown using the states table
               --no-split-weekends   keep workday/weekend merged in the state breakdown
  list       list rows from the pomos table (no options: all rows, newest first)
               --tag [TAG ...]       filter by tags; no values: fzf multi-select ('null' = untagged)
               --mark [MARK ...]     filter by marks; no values: fzf multi-select ('null' = unmarked)
               --at [DATETIME ...]   filter at datetimes; no values: fzf multi-select
               --at-range [DT ...]   filter in a range (two datetimes, or fzf multi-select min..max)
               -days DAYS            only rows from the last DAYS days
  delete     delete sessions (at least one filter; different filters are AND-ed)
               --tag [TAG ...]       delete by tags and catalogue rows; no values: fzf multi-select ('null' = untagged)
               --mark [MARK ...]     delete by marks and catalogue rows; no values: fzf multi-select ('null' = unmarked)
               --at [DATETIME ...]   delete at datetimes; no values: fzf multi-select
               --at-range [DT ...]   delete in a range (two datetimes, or fzf multi-select min..max)
  help       show this help, or `pomo help <command>` for one command

The database lives at ~/Library/Application Support/pomo/pomo.db (macOS) or
$XDG_DATA_HOME/pomo/pomo.db; override it with POMO_DB. It is never committed.
Tunables (lookup_days, initial_state, ...) are rows of the
settings table; see the README for the full list.""",
        "help.start": "start a session (flow unless --duration is given)",
        "help.stop": "stop the running session as done",
        "help.stop_discard": "with stop: discard it from statistics",
        "help.status": "show the version and running state",
        "help.tag": "tag value; without a value pick with fzf",
        "help.mark": "mark value; without a value pick with fzf",
        "help.tag_cmd": "attach a tag to the running pomo, or manage the catalogue",
        "help.mark_cmd": "attach a mark to the running pomo, or manage the catalogue",
        "help.new": "set/create a new value; without a value pick with fzf",
        "help.list": "list the catalogue",
        "help.filepath": "print the sqlite database path and exit",
        "help.days_cmd": "summary stats filtered by tag/mark/time",
        "help.days_tag": "include only these tags (no values: fzf multi-select; 'null' = untagged)",
        "help.days_mark": "include only these marks (no values: fzf multi-select; 'null' = unmarked)",
        "help.days_at": "include only sessions at these datetimes (no values: fzf multi-select)",
        "help.days_at_range": "include sessions in this range (two datetimes, or fzf multi-select min..max)",
        "help.days_state": "also show a separate state breakdown using the states table",
        "help.days_no_split_weekends": "merge Saturday/Sunday into workday instead of splitting them out",
        "help.list_cmd": "list rows from the pomos table filtered by tag/mark/time or -days",
        "help.list_tag": "filter by tags; no values: fzf multi-select ('null' = untagged)",
        "help.list_mark": "filter by marks; no values: fzf multi-select ('null' = unmarked)",
        "help.list_at": "filter at datetimes; no values: fzf multi-select",
        "help.list_at_range": "filter in a range (two datetimes, or fzf multi-select min..max)",
        "help.list_days": "only rows from the last DAYS days (positive number)",
        "help.delete_cmd": "delete sessions by tag/mark/time (fzf multi-select)",
        "help.delete_tag": "delete sessions with these tags (no values: fzf multi-select; 'null' = untagged)",
        "help.delete_mark": "delete sessions with these marks (no values: fzf multi-select; 'null' = unmarked)",
        "help.delete_at": "delete sessions at these datetimes (no values: fzf multi-select)",
        "help.delete_at_range": "delete sessions in this range (two datetimes, or no values: fzf multi-select, min..max)",
        "help.help": "show help for pomo or a command (pomo help <command>)",
        "help.help_usage": "show help for pomo, or for one command: pomo help <command>",
        "help.duration": "pomo length, minutes by default, also 90m / 1.5h; omit for a flow",
        "help.lookup": "summary stats, e.g. 2w / 1m / 2,s / 2,s,f / 2w,p (s=group by state, f=list not counted, p=pick with fzf)",
        "help.state": "show the current state value",
        "help.state_set": "switch state: workday / holiday / vacation; without a value pick with fzf",
        "help.state_list": "list recorded state switches (since and state)",
        # ------------------------------------------------------------ errors
        "error.delete_needs_filter": "delete needs at least one of --tag / --mark / --at / --at-range",
        "error.at_range_pair": "--at-range needs exactly two datetimes or none (for fzf multi-select)",
        "list.empty": "no matching pomos rows",
        "error.reserved_null": "'null' is reserved for --delete --tag/--mark null; it cannot be a tag or mark",
        "error.category_too_long": "tag/mark cannot be longer than {max} characters",
        "error.db_open": "pomo: cannot open database {path}: {error}",
        "error.cancelled": "pomo: cancelled",
        "duration.empty": "a duration is required",
        "duration.invalid": "cannot parse duration {text!r} (examples: 25 / 90m / 1.5h / 1h30m)",
        "duration.positive": "the duration must be greater than 0",
        "duration.too_long": "the duration cannot exceed {hours:g} hours",
        "lookup.invalid": "cannot parse lookup token {token!r} (examples: 2 / 2w / 1m / 2,s / 2,s,f)",
        "lookup.range": "the lookup range must be greater than 0",
        "state.unknown": "unknown state {state!r}, choose from: {states}",
        # ------------------------------------------------------------ states
        "state.label.workday": "work day",
        "state.label.weekend": "weekend",
        "state.label.holiday": "public holiday",
        "state.label.vacation": "vacation",
        "state.line": "state  {state}{since}",
        "state.since": " (since {at})",
        "state.default": " (default)",
        "state.first_prompt": "First run: choose state [workday/holiday/vacation] (Enter = vacation): ",
        # ------------------------------------------------------------ status
        "status.no_running": "no pomo or flow is running. Start one with `pomo start --duration 25` or `pomo start`.",
        # ----------------------------------------------------------- running
        "running.header": "running pomo",
        "running.flow_header": "running flow",
        "running.target": "target",
        "running.elapsed": "elapsed",
        "running.remaining": "remaining",
        "running.started": "started",
        "running.progress": "progress",
        "running.target_value": "{short} ({exact:g} min)",
        "running.elapsed_value": "{value:.1f} min",
        # ------------------------------------------------------------- start
        "start.header": "✓ pomo started",
        "start.flow_header": "✓ flow started",
        "start.duplicate": "a pomo or flow is already running, nothing started:",
        "start.started": "started",
        "start.target": "target",
        "start.end": "ends at",
        "start.pid_hint": "(background timer; a Done/Discard popup appears when it finishes)",
        "start.flow_pid_hint": "(background flow; stop it with `pomo stop`)",
        "start.pid_value": "{pid} {hint}",
        # -------------------------------------------------------------- kill
        "kill.none": "no pomo or flow is running.",
        "update.done": "updated the running session",
        "update.none": "no session is running; add a duration to start one first.",
        "kill.confirm": "Stop this session? [y=done/n=discard/Enter=cancel]",
        "kill.cancelled": "cancelled, nothing was stopped.",
        "kill.done": "ended after {elapsed:.2f} min, recorded as done",
        "kill.discarded": "ended after {elapsed:.2f} min, discarded (not counted)",
        # ----------------------------------------------------------- command
        "command.header": "Enter: build a runnable pomo command | Esc: cancel",
        "command.header_pick": "Enter: build a command | type to fuzzy search tag/mark | Esc: cancel",
        "command.fzf_missing": "fzf not found; install fzf to use the pickers",
        "command.empty": "no pomo records in the last {days:g} days",
        "command.flow": "flow",
        "picker.new": "(new)",
        "picker.new_tag": "new tag: ",
        "picker.new_mark": "new mark: ",
        "picker.header_tag": "Enter: use this tag | (new): type a new one | Esc: cancel",
        "picker.header_mark": "Enter: use this mark | (new): type a new one | Esc: cancel",
        "picker.header_tag_multi": "Tab: select/deselect | Enter: delete all selected | Esc: cancel",
        "picker.header_mark_multi": "Tab: select/deselect | Enter: delete all selected | Esc: cancel",
        "picker.header_moment": "Enter: use this recorded time | Esc: cancel",
        "picker.header_moment_multi": "Tab: select/deselect | Enter: apply all selected | Esc: cancel",
        "picker.header_state": "Enter: use this state | Esc: cancel",
        "picker.no_moments": "no recorded time to choose from; type the datetime instead",
        "picker.moment_edit": "datetime (edit; Enter submits): ",
        "picker.at_create_note": "attach the selected value to the running pomo",
        "catalog.empty": "the catalogue is empty",
        "catalog.added": "{kind} '{value}' added to the catalogue (not aggregated yet)",
        "catalog.exists": "{kind} '{value}' is already in the catalogue",
        "catalog.pending": "{kind} '{value}' preset for the next session",
        "catalog.pending_cleared": "pending {kind} cleared",
        "delete.summary": "will delete {n} records from {first} to {last}",
        "delete.confirm": "delete? [y/N] ",
        "delete.cancelled": "nothing deleted",
        "delete.nothing": "nothing to delete",
        "delete.running_skipped": "the running session matches but is left alone; stop it first",
        "delete.done": "deleted {n} records; {mins} removed from the days table",
        "delete.invalid_moment": "invalid datetime: {value}",
        # ------------------------------------------------------------- state
        "state.blocked": "a pomo or flow is running, cannot switch state:",
        "state.history": "recent switches:",
        "state.history.none": "no state switches recorded yet.",
        "state.unchanged": "state unchanged: {state}{since}, nothing written",
        "state.switched": "state switched: {previous} -> {state} ({at})",
        # ------------------------------------------------------------ lookup
        "lookup.title": "pomo summary - last {days:g} days ({start} ~ {end})",
        "lookup.covered": "  (folded {n} newly finished records into the days table)",
        "lookup.by": "by {kind}",
        "summary.col.count": "count",
        "summary.col.total": "total",
        "summary.col.average": "avg",
        "summary.col.share": "share",
        "summary.col.bar": "bar",
        "summary.total": "TOTAL",
        "summary.none": "  no finished session in this window",
        "summary.no_tag": "(no tag)",
        "unfinished.title": "not counted sessions",
        "unfinished.none": "  no not counted sessions in this window",
        "unfinished.summary": (
            "not counted sessions ({n} records, {mins} recorded in total, "
            "excluded from the summary above)"
        ),
        "unfinished.summary_one": (
            "not counted session ({n} record, {mins} recorded, "
            "excluded from the summary above)"
        ),
        "unfinished.in_progress": "in progress {elapsed:.1f}/{target}",
        "unfinished.not_completed": "not counted",
        "unfinished.flow_in_progress": "flow in progress {elapsed:.1f}m",
        "unfinished.flow_not_stopped": "flow, not stopped",
        "unfinished.flow_label": "flow",
        "hist.none": "  no data in the days table for this window",
        "hist.title.hour": "  days distribution ({first} ~ {last}, by natural hour)",
        "hist.title.state": "  days distribution ({first} ~ {last}, by natural hour x state)",
        # ------------------------------------------------------------- timer
        "timer.started": "timer started id={id} minutes={mins} end={end}",
        "timer.flow_started": "flow started id={id}; stop it with pomo stop",
        "timer.missing": "pomo {id} not found, timer exits",
        "timer.recorded": "pomo {id} recorded (done={done})",
        "notify.title": "pomo finished - {mins}",
        "notify.head": "Your {mins} pomo has finished",
        "notify.no_meta": "(no tag / mark)",
        "notify.started": "started at {at}",
        "notify.hint": "Done counts the actual minutes; Discard skips this record.",
        "notify.button": "Done",
        "notify.discard": "Discard",
        "notify.unavailable": "notifier unavailable -> {problem}",
        "notify.result": "notification returned choice={choice} backend={backend}",
}


def tr(key: str, **kwargs) -> str:
    """Return the template for ``key`` and format it when arguments are given."""
    template = MESSAGES.get(key, key)
    return template.format(**kwargs) if kwargs else template


def state_label(state: str) -> str:
    return tr(f"state.label.{state}")


def state_with_label(state: str) -> str:
    """``workday (work day)``; the bracketed label is dropped when redundant."""
    label = state_label(state)
    return state if label == state else f"{state} ({label})"


# ------------------------------------------------------------- text helpers


def display_width(text: str) -> int:
    """Width in terminal columns (CJK characters take two)."""
    return sum(2 if unicodedata.east_asian_width(char) in "WF" else 1 for char in text)


def pad(text: str, width: int, right: bool = False) -> str:
    fill = " " * max(0, width - display_width(text))
    return fill + text if right else text + fill
