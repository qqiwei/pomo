# pomo

A command-line **pomodoro timer**: fixed-length sessions, background timing,
Done/Discard desktop popups, sqlite bookkeeping, and statistics by
tag / state / hour of day. Tag and mark names are limited to 24 characters.
`pomo start` without `--duration` is an open-ended
flow for Flowtime-style sessions.

- Python 3.11+; the only dependency is `argcomplete` (completion only — if it
  cannot be imported, completion silently turns off and everything else works)
- Data stays in a local sqlite file; it is never committed or uploaded

```
$ pomo start --duration 25 --tag study --mark "read chapter 3"
✓ pomo started
  target    25m
  ends at   2026-11-15 13:30:00
  tag       study
  mark      read chapter 3
  pid       22504 (background timer; a popup asks for a click when it finishes)
```

## Installation (users)

The **distribution name** on PyPI is `pomo-timer` (the name `pomo` is taken);
the **command** is still `pomo`:

```sh
pipx install --include-deps pomo-timer   # --include-deps also exposes argcomplete's completion helper
uv tool install --with-executables-from argcomplete pomo-timer
pip install --user pomo-timer    # or pip; console scripts go to ~/.local/bin
```

Once installed, `pomo` is on your `PATH` (pipx / pip put it in their bin
directory, usually `~/.local/bin`).

> Completion is **optional**: everything works without it. For TAB completion,
> register it once in your shell config — see
> [Shell completion](#shell-completion-optional-one-time-setup).
> **The installer cannot do this for you.**

```sh
pomo start --duration 25    # start a 25-minute pomo (row first, then a background timer)
pomo status                 # version + running pomo/flow
pomo days                 # lookup_days window (default: last week), grouped by tag
pomo days --state         # tag summary plus a state breakdown (weekend split by calendar)
pomo days --tag work      # filter the summary to one or more tags (multi-select with fzf)
pomo list -days 7          # list pomos rows from the last 7 days
pomo delete --tag work      # delete sessions/tags (multi-select with fzf)
pomo help                   # help (use `pomo help <command>` for one command)
```

Upgrade / uninstall (**your data is kept**):

```sh
pipx upgrade pomo-timer
pipx uninstall pomo-timer
```

## Configuration (users)

There is no config file: behavior comes from two environment variables and
from the `settings` table inside the sqlite database (every tunable, no CLI flags).
Put the variables in your shell rc, e.g. `~/.zshrc` / `~/.bashrc`:

| Variable | Default | Purpose |
| --- | --- | --- |
| `POMO_DB` | see below | full path of the sqlite file (highest priority) |
| `POMO_DATA_DIR` | see below | data directory for `pomo.db` and `pomo.log` |

Default database locations:

- macOS: `~/Library/Application Support/pomo/pomo.db`
- Linux: `$XDG_DATA_HOME/pomo/pomo.db` (usually `~/.local/share/pomo/pomo.db`)

```sh
export POMO_DB="$HOME/pomo/work.db"                  # separate databases, e.g. work/personal
pomo filepath                                        # which file is in use?
```

Popup dependencies: macOS uses the built-in `osascript` (nothing to install);
Linux needs a notification service (`notify-send` from libnotify) or `zenity`
as a fallback. If neither is available the pomo still runs and is recorded;
only the reminder degrades to a log line.

### Tunables in the `settings` table

Every knob is a row of the sqlite `settings` table. The defaults are inserted the
first time the database is opened (and restored if you delete a row), so the
settings are always visible and editable with plain sqlite3 — pomo does not
expose them as command line flags:

```sh
sqlite3 -header -column "$(pomo filepath)" "SELECT key, value FROM settings ORDER BY key"
sqlite3 "$(pomo filepath)" "UPDATE settings SET value = 14 WHERE key = 'lookup_days'"
```

| Key | Default / type / range | Meaning |
| --- | --- | --- |
| `initial_state` | `vacation` / choice: `workday` `holiday` `vacation` | State assumed before the first recorded `pomo state --set` switch. It is used by `pomo state` (without a value) and by the `pomo days --state` grouping for sessions that started before any switch; legacy `weekend` maps to `workday`, invalid values fall back to `vacation`. |
| `split_weekends` | `1` / bool (`1`/`0`) | When enabled (default), `pomo days --state` derives `weekend` from the calendar (Saturday/Sunday) for sessions whose state is `workday`. Set to `0` to keep weekends merged into `workday`; `pomo days --state --no-split-weekends` overrides it for one run. Shared with the apps. |
| `lookup_days` | `7` / float days / 0.1–3650 | Default window of `pomo days` when neither `--at` nor `--at-range` is given, in days (7 = one week). |
| `histogram_min_days` | `14` / float days / 0–3650 | Minimum `pomo days` window for also printing the hourly `days` histogram (14 = two weeks). Lower it to get the histogram for shorter windows; it is fed by the lazy `days` rollup, which `pomo days` refreshes before printing. |
| `max_duration_minutes` | `1440` / float minutes / 1–10080 | Longest accepted fixed-length session, in minutes (1440 = 24h; up to 10080 = one week). Longer input is rejected with an error naming the current limit. Flows have no target and are not limited by it. |
| `poll_seconds` | `5` / float seconds / 0.1–3600 | Background runner poll granularity. A running flow checks the database this often to notice `pomo stop`; a fixed pomo sleeps in chunks of at most this long so suspend/clock jumps are picked up, which also bounds how late the popup can fire. Smaller is more responsive but wakes more often. |
| `kill_grace_seconds` | `3` / float seconds / 0–60 | After `pomo stop` sends SIGTERM to the runner's process group, wait this long before SIGKILL. Larger gives the popup/notification more time to wind down; smaller returns faster. The recorded minutes are unaffected. |
| `label_width` | `10` / int terminal columns / 0–40 | Width of the label column in the running/started panels (`target`, `elapsed`, `remaining`, `tag`, ...); CJK counts as two columns. Too small makes values touch long labels (labels are never truncated). |
| `progress_bar_width` | `24` / int cells / 4–120 | Number of cells in the running pomo progress bar. Fixed-length pomos only (flows have no progress); the percentage next to it is unchanged. |
| `share_bar_width` | `18` / int cells / 4–120 | Number of cells in each row's share bar in the `pomo days` summary; purely visual, percentages and totals are unchanged. |

The `Default / type / range` column mirrors the validation in `pomo/config.py`:
a missing, empty or non-numeric value falls back to the default, and numbers
outside the range are clamped.
Runtime state lives separately in the `runtime` table (the running session as
JSON under `running`, plus `pending_tag` / `pending_mark`). When a session ends
the running key is cleared.

Example — make `pomo days` use a 14-day default window:

```sh
sqlite3 "$(pomo filepath)" "UPDATE settings SET value = 14 WHERE key = 'lookup_days'"
pomo days
```

## Shell completion (optional, one-time setup)

`argcomplete` is installed with the package, but **a Python installer cannot
change your shell configuration**: `pipx install` only puts `pomo` in `bin`,
while TAB completion must be registered when each interactive shell starts.
So, in addition to installing, every user does these three steps (once):

**1. Expose argcomplete's registration command at install time**

```sh
pipx install --include-deps pomo-timer                 # pipx
uv tool install --with-executables-from argcomplete pomo-timer
pip install --user pomo-timer                          # pip --user exposes it by default
```

(`register-python-argcomplete` is not pomo code; it ships with argcomplete. It
does not complete anything itself — it prints a shell function and registers
`pomo` with the completion system. pipx / uv expose only the main package's
executables by default, hence the flags above.)

**2. Make sure it is on `PATH`**

```sh
command -v register-python-argcomplete
```

If that prints nothing, symlink it into a directory on `PATH` (the script's
shebang points at the venv that has `pomo`, so completion uses the same Python
and the same argcomplete):

```sh
ln -sf "$HOME/Library/Application Support/pipx/venvs/pomo-timer/bin/register-python-argcomplete" \
       ~/.local/bin/register-python-argcomplete
```

**3. Register it in your shell startup file**

zsh (`~/.zshrc`; with oh-my-zsh put this after `source $ZSH/oh-my-zsh.sh` so
`compinit` has already run):

```zsh
if command -v register-python-argcomplete >/dev/null 2>&1; then
  eval "$(register-python-argcomplete --shell zsh pomo)"
fi
```

bash (`~/.bashrc`):

```sh
if command -v register-python-argcomplete >/dev/null 2>&1; then
  eval "$(register-python-argcomplete pomo)"
fi
```

fish (no rc edit needed; fish loads this directory automatically):

```sh
mkdir -p ~/.config/fish/completions
register-python-argcomplete --shell fish pomo > ~/.config/fish/completions/pomo.fish
```

Reopen your terminal (or `exec zsh` / `exec bash`) and verify:

```sh
pomo start --tag <TAB>        # tags from the catalogue
pomo state --set <TAB>        # workday / holiday / vacation
```

Note: completion requires `pomo` to be an installed executable; running
`./bin/pomo` straight from the source tree is not seen by the shell as the
`pomo` command, so it has no completion.

What can be completed:

| Input | Suggestions |
| --- | --- |
| `pomo <TAB>` | subcommands `start / stop / status / tag / mark / state / filepath / days / list / delete / help` |
| `pomo start --duration <TAB>` | common durations `25 / 50 / 90m / 1.5h / 1h30m ...` |
| `pomo start --tag <TAB>` | tags from the `tags` catalogue |
| `pomo start --mark <TAB>` | marks from the `marks` catalogue |
| `pomo state --set <TAB>` | `workday / holiday / vacation` |
| `pomo days --tag <TAB>` / `--mark <TAB>` | catalogue tags / marks |
| `pomo days --at <TAB>` / `--at-range <TAB>` | recorded session timestamps (`pomos.at`) |
| `pomo list --tag <TAB>` / `--mark <TAB>` | catalogue tags / marks |
| `pomo list --at <TAB>` / `--at-range <TAB>` | recorded session timestamps (`pomos.at`) |
| `pomo delete --tag <TAB>` / `--mark <TAB>` | catalogue tags / marks |
| `pomo delete --at <TAB>` / `--at-range <TAB>` | recorded session timestamps (`pomos.at`) |

## Usage

Top-level subcommands:

| Command | Description |
| --- | --- |
| `pomo start` | start a session; without `--duration` it is an open-ended flow |
| `pomo stop` | append the running session to `pomos` with fractional `minutes = end - start` |
| `pomo status` | print `pomo <version>` first, then the current state and the running pomo or flow |
| `pomo tag` | without options fzf-pick a tag (catalogue + `(new)`) and attach it to the running pomo; `--new NEW` set/create, `--list` list |
| `pomo mark` | same as `tag`, for marks |
| `pomo state` | without options print the raw current state value; `--set` picks one with fzf |
| `pomo filepath` | print the sqlite database path |
| `pomo days ...` | summary stats filtered by tag/mark/at/at-range; `--state` groups by state (auto-splits weekends; `--no-split-weekends` merges) |
| `pomo list ...` | list rows from the `pomos` table with the same filters as `delete`, plus `-days DAYS` |
| `pomo delete ...` | delete sessions by tag/mark/at/at-range (replaces the old `--delete`); see below |
| `pomo help [COMMAND]` | show top-level help or the help of one command (there is no `-h` flag) |

`start` options:

| Command | Description |
| --- | --- |
| `pomo start --duration 25` | start a 25-minute pomo; minutes by default |
| `pomo start --duration 90m` / `1.5h` / `1h30m` | durations accept `h` / `m` right after the number |
| `pomo start` | no `--duration`: start an open-ended flow |
| `pomo start --tag study --mark "read chapter 3"` | attach a tag and a mark |
| `pomo start --tag` / `--mark` | without a value fzf-pick from the catalogue; **`(new)` sits at the bottom and is selected by default** |
| `pomo start --tag study` | use `study` directly; a new value is added to the `tags` catalogue waiting for aggregation |

`stop` options:

| Command | Description |
| --- | --- |
| `pomo stop` | finish normally; `minutes = end - start` (fractional minutes kept) |
| `pomo stop --discard` | clear the running runtime state; nothing is written to `pomos` |

`tag` / `mark` options:

| Command | Description |
| --- | --- |
| `pomo tag` | pick a tag with fzf (supports `(new)`): updates the running pomo, or presets it in `runtime.pending_tag` when idle |
| `pomo mark` | same for marks (`runtime.pending_mark`) |
| `pomo tag --new study` | update the running session's tag, or preset `study` for the next session when idle |
| `pomo tag --new ""` | clear the pending tag (or the running session's tag when running) |
| `pomo tag --new` | without a value open fzf (catalogue + `(new)`) |
| `pomo tag --list` | list the catalogue with its `aggregated` flag |
| `pomo mark --new "read chapter 3"` / `--list` | same for marks |

Pending tag/mark are stored in the `runtime` table as `pending_tag` / `pending_mark`
so the CLI, macOS app and iPhone app share the same preset. The next
`pomo start` uses them (an explicit `--tag` / `--mark` overrides only that
field), and clears both pending keys once the session has started.

`state`:

| Command | Description |
| --- | --- |
| `pomo state` | print only the current state value (e.g. `vacation`) |
| `pomo state --set` | fzf-pick `workday / holiday / vacation` and switch |
| `pomo state --set workday` | switch directly |
| `pomo state --list` | list recorded state switches (`since` and `state`) |

If `states` is empty when the first pomo starts, `pomo start` prompts for
the initial state (Enter defaults to `vacation`) and writes the first row.
Switching state while no new `pomos` row has landed since the last switch and
no `runtime.running` task exists overwrites the previous states row in place
instead of adding a new row. States are `workday / holiday / vacation`;
`workday` covers both weekdays and weekends, and `weekend` is derived from the
calendar in `pomo days --state` unless `--no-split-weekends` (or setting
`split_weekends=0`) is used. Legacy `weekend` values/aliases normalize to
`workday`.

`days` (same filters as `delete`, plus `--state`; fzf multi-select when a filter has no values):

| Command | Description |
| --- | --- |
| `pomo days` | last `lookup_days` (default: one week), grouped by tag |
| `pomo days --tag [TAG ...]` | filter by tags; no values: fzf multi-select; `null` = untagged |
| `pomo days --mark [MARK ...]` | filter by marks; no values: fzf multi-select; `null` = unmarked |
| `pomo days --at [DATETIME ...]` | filter at datetimes; no values: fzf multi-select recorded times |
| `pomo days --at-range START END` | filter in a datetime range (partial dates allowed) |
| `pomo days --at-range` | fzf multi-select recorded times; minimum and maximum form the range |
| `pomo days --state` | keep the tag summary and add a separate state breakdown section using `states`; Saturdays/Sundays with `workday` are shown as `weekend` by default |
| `pomo days --state --no-split-weekends` | keep `workday`/`weekend` merged in the state breakdown |
| `pomo days --state --at-range 2026-12-01 2026-12-17` | tag summary plus state breakdown for that range |

Ranges >= `histogram_min_days` (default 14 days) also print the `days` hourly
histogram; with `--state` it becomes "hour x state".

`list` (same filters as `delete`, no filter means all rows, newest first):

| Command | Description |
| --- | --- |
| `pomo list` | list every row of `pomos` |
| `pomo list --tag [TAG ...]` | filter by tags; no values: fzf multi-select; `null` = untagged |
| `pomo list --mark [MARK ...]` | filter by marks; no values: fzf multi-select; `null` = unmarked |
| `pomo list --at [DATETIME ...]` | filter at datetimes; no values: fzf multi-select recorded times |
| `pomo list --at-range START END` | filter in a datetime range (partial dates allowed) |
| `pomo list --at-range` | fzf multi-select recorded times; minimum and maximum form the range |
| `pomo list -days 7` / `--days 7` | only rows from the last 7 days (combines with the other filters) |

Columns printed: `id`, `at`, `minutes`, `tag`, `mark`, `days_done`.

`delete` (fzf multi-select: Tab toggles, Enter confirms the selection):

| Command | Description |
| --- | --- |
| `pomo delete --tag work` | delete every `work` session, its `tags` catalogue row, and subtract it from `days`; asks for `y` first |
| `pomo delete --tag` | open fzf multi-select over the `tags` catalogue; every selected tag is deleted |
| `pomo delete --mark` | same for marks |
| `pomo delete --at "2026-12-17 09:30:00"` | delete sessions at those datetimes (repeat values or bare `--at` for fzf multi-select) |
| `pomo delete --at` | fzf multi-select recorded session times; every selected time is deleted |
| `pomo delete --at-range 2026-12-01 2026-12-17` | delete sessions in the range (two datetimes, partial dates allowed) |
| `pomo delete --at-range` | fzf multi-select recorded times; the minimum and maximum form the range to delete |
| `pomo delete --tag null` / `--mark null` | `null` is reserved: delete sessions whose tag/mark is SQL `NULL` (no value) |
| `pomo delete --tag work --mark deep` | different filter types combine with **AND**; multiple selected values of one type are OR-ed |

> The old forms `pomo 25`, `pomo -t study`, `pomo -k`, `pomo -l`, `pomo -c`,
> `pomo -s`, `pomo command`, `pomo db`, `pomo -h`, `pomo -V`, `pomo --lang`,
> `pomo --delete` and `pomo --db-path` have been removed.

### Timer behavior

* The database row is written **before** the timer starts; then a detached
  background process is forked, so you can close the terminal. A pomodoro
  starts with its target duration; an open-ended `pomo start` session starts
  with `minutes = 0`. Once a session ends, `minutes` is the **actual** time
  spent, kept as fractional minutes.
* When a pomodoro reaches its target it shows a **modal** notification with
  `Done` / `Discard`: macOS uses `osascript display dialog`, Linux uses
  `notify-send --wait --action=...` (the send-notify protocol), and zenity is
  the fallback. `Done` records the **wall-clock time from the start through the
  dismissal** (so waiting before clicking counts) as fractional minutes and
  inserts the row into `pomos`; `Discard` writes no row and just clears
  `runtime.running`.
* `pomo start` without `--duration` starts an **open-ended flow**: there is no
  target, no countdown and no popup. The running session lives only in
  `runtime.running`; `pomo stop` appends it to `pomos` with
  `end - start` in fractional minutes. A crash/restart invalidates the running
  entry (stale pid), equivalent to discard.
* Only one pomodoro or flow may run system-wide. Starting another prints the
  running one's mode, elapsed time, tag and mark (the same renderer is used by
  `pomo status` and `pomo stop`).
* While a session is running, `pomo tag` / `pomo mark` fzf-pick a tag/mark
  (with `(new)`) and attach it to that row; `pomo tag --new TAG` /
  `pomo mark --new MARK` also update the running session in `runtime`, so the
  popup sees the new tag/mark. Use `--new ""` to clear a field.
* `pomo stop` never asks: it writes the completed session to `pomos` by default;
  add `--discard` to clear the running state without writing any row. The stored
  `minutes` is exactly end minus start (two decimal places at most).
* The background log sits next to the database (`pomo.log`); useful when
  debugging popups.

## Data

The database is **not part of the repository** (`.gitignore` ignores `*.db`).

* macOS: `~/Library/Application Support/pomo/pomo.db`
* Linux: `$XDG_DATA_HOME/pomo/pomo.db` (usually `~/.local/share/pomo/pomo.db`)
* Override: `POMO_DB=/some/where/pomo.db pomo start --duration 25`

Schema:

```sql
-- one row per session (written before timing starts)
CREATE TABLE pomos (
  id        TEXT PRIMARY KEY,   -- uuid, easy to look up / delete
  at        TEXT NOT NULL,      -- start time
  minutes   REAL NOT NULL,      -- actual minutes once the session ends (may be fractional); target while it runs
  tag       TEXT,
  mark      TEXT,
  days_done INTEGER NOT NULL DEFAULT 0    -- 1 once folded into the days table
);

-- per-day activity: minutes inside each natural hour, 0-24
CREATE TABLE days (
  day     TEXT NOT NULL,   -- YYYY-MM-DD (local time)
  hour    INTEGER NOT NULL,
  minutes REAL NOT NULL DEFAULT 0,
  PRIMARY KEY (day, hour)
);

-- tag / mark catalogue: one row per category; aggregated=1 once a session
-- using it has been folded into days
CREATE TABLE tags (
  tag        TEXT NOT NULL PRIMARY KEY,
  aggregated INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE marks (
  mark       TEXT NOT NULL PRIMARY KEY,
  aggregated INTEGER NOT NULL DEFAULT 0
);

-- state switches: since this time the state is `state`
CREATE TABLE states (
  since TEXT PRIMARY KEY,
  state TEXT NOT NULL      -- workday / holiday / vacation (weekend is derived)
);

-- user tunables (defaults are seeded on open; see the settings table above)
CREATE TABLE settings (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

-- transient state: running session JSON + pending tag/mark
CREATE TABLE runtime (key TEXT PRIMARY KEY, value TEXT);
```

### How the `days` table is built

`days` is a **derived cache** for the histogram, not the source of truth.
Only `pomo days` updates it, so a fresh database (or one that was never
opened with `pomo days`) can legitimately have an empty or stale `days`
table.

Every `pomo days` folds each completed record with `days_done = 0` into `days`:
the minutes are **split linearly across natural hours** (crossing an hour
boundary or midnight splits into adjacent buckets), then the row is marked
`days_done = 1`. The per-row flag guarantees each record is counted once.

This flag matters for sessions that finish out of start order (for example an
open-ended flow started earlier and stopped later). Old databases are migrated
automatically: the previous cursor becomes the flag, the retired `flow` column
is dropped, and the old `mins` column is renamed to `minutes`.

Discarded sessions are never inserted into `pomos`: only completed sessions are
stored, so every row participates in statistics and the `days` rollup. An
unfinished session exists only in `runtime.running` and is lost on restart.

The `tags` / `marks` catalogue is maintained by the same pass: any new
tag/mark used by a session is inserted with `aggregated = 0`, and becomes `1`
once its session is folded into `days`. `pomo tag --new` / `pomo mark --new`
also add a category to the catalogue right away.

An older database (from before these two tables existed) is **backfilled** on
first open: every non-empty tag/mark in `pomos` that is not the reserved word
`null` is deduplicated into the catalogue. Categories that already had a
session folded into `days` start with `aggregated = 1`; the rest start at `0`.
Nothing is deleted — the historical categories simply become selectable with
fzf.

### Delete records (`pomo delete`)

`pomo delete` requires at least one of the following filters; different filters
combine with **AND**, while multiple values of one filter are OR-ed:

* `--tag [TAG ...]`: delete sessions with any of these tags and drop the
  selected rows from the `tags` catalogue. Without values it opens fzf
  multi-select (Tab toggles); every selected tag is deleted. `null` means
  sessions whose tag is SQL `NULL` and leaves the catalogue alone.
* `--mark [MARK ...]`: same for marks.
* `--at [DATETIME ...]`: delete sessions at these datetimes. Without values it
  opens fzf multi-select over recorded `pomos.at` times; every selected time
  is deleted. With values each datetime may be partial (the whole unit is
  matched).
* `--at-range [DATETIME ...]`: delete sessions inside a range. With two values
  they are the start and end datetimes; without values fzf multi-selects
  recorded times and takes their minimum and maximum as the range.

For `DATETIME`, the date part may be shortened from the right (`YYYY`,
`YYYY-MM`, `YYYY-MM-DD`); the time can only be appended to a **complete date**
and may itself be shortened from the right: ` HH`, ` HH:MM`, ` HH:MM:SS`
(`T` works instead of the space). So `2026-12-17`, `2026-12-17 09`,
`2026-12-17 09:30` and `2026-12-17 09:30:15` are valid, while a bare `09:30`
is not. A missing tail extends to the whole period.

A tag/mark can be neither SQL `NULL` nor the literal word `null`; `null` is
reserved for the `--tag`/`--mark` filter above.

Before deleting, the count and time span are printed and `y` must be typed.
A running session is skipped even when it matches (stop it with `pomo stop`
first). Only minutes already folded into `days` are subtracted; records that
were never aggregated were never in `days`.

### Inspecting / editing the database directly

```sh
# database path (macOS default ~/Library/Application Support/pomo/pomo.db)
pomo filepath

# interactive shell
sqlite3 "$(pomo filepath)"

# one-shot query
sqlite3 -header -column "$(pomo filepath)" "SELECT * FROM pomos ORDER BY at DESC LIMIT 10;"
```

Useful: `.tables`, `.schema pomos`, `.headers on`, `.mode column`, `.quit`.

Settings are rows of `settings`: `SELECT key, value FROM settings` lists them
(see [Tunables in the `settings` table](#tunables-in-the-settings-table)).
`runtime` holds the running session JSON and pending tag/mark only.

Deleting records (back up first: `cp "$(pomo filepath)" ~/pomo-backup.db`):

```sql
-- delete one row (find the id in the pomos table)
DELETE FROM pomos WHERE id = '550e8400-e29b-41d4-a716-446655440000';
```

Note: `days` is an incremental rollup; deleting from `pomos` does not subtract
from it. Rebuild it after such edits:

```sql
DELETE FROM days;
UPDATE pomos SET days_done = 0;
```

The next `pomo days` re-splits every completed record into `days`. When editing
`states` by hand, keep time order (`since` is the primary key).

### What the statistics count

* Every row in `pomos` is a completed session and contributes its actual minutes
  (fractional; popup wait included). Discarded sessions are not stored at all.
* `pomo status` shows the running session from `runtime.running` (if any).
* `pomo days` includes all completed rows, filtered with the same
  `--tag` / `--mark` / `--at` / `--at-range` options as `pomo delete`.
* The initial state is `vacation` (settings `initial_state`); `pomo state --set`
  is blocked while a pomo or flow is running. Switching to the state that is
  already active is a no-op and writes nothing to `states`.
* `pomo days` always shows the tag summary; `--state` adds a separate
  breakdown grouped by the state active at each record's start time (based on
  `states.since`); `workday` sessions on Saturday/Sunday are split out as
  `weekend` unless `--no-split-weekends`/`split_weekends=0`. Completed flows
  are included like any other session; they
  just have no fixed target.
* Ranges >= `histogram_min_days` (default 2 weeks) also print the `days`
  histogram: hourly by default, or "hour x state" with `--state`.

## Development from source

```sh
git clone git@github.com:qqiwei/pomo.git
cd pomo/cli

# editable install (live edits, completion works too)
pipx install --include-deps --editable .
# or a plain venv:
# python3 -m venv .venv && . .venv/bin/activate && pip install -e ".[dev]"

python3 -m unittest discover -s tests -v
```

No install needed either: `./bin/pomo start --duration 25` adds the repo root to `PYTHONPATH`;
it just has no shell completion.

Layout:

```
pomo/
  cli.py        argument parsing and command flows
  completion.py shell completion (argcomplete)
  i18n.py       English message table and text helpers
  when.py       lenient datetime parsing for delete --at/--at-range
  duration.py   duration parsing (25 / 90m / 1.5h / 1h30m)
  session.py    single-instance check, background control, flow stop, rendering
  timer.py      background runner (_run): pomodoro popup or flow wait
  notify.py     cross-platform blocking notifications
  stats.py      lookup stats, incremental days table, state machine
  config.py     settings tunables: defaults, ranges and typed readers
  command.py    fzf pickers (catalogue, states, times)
  db.py         sqlite schema, paths, runtime metadata and settings seeding
```

The version lives in `pyproject.toml` (`version = "0.3.0"`); at runtime
`pomo/__init__.py` reads it via `importlib.metadata.version("pomo-timer")` and
falls back to the same literal when running from a source checkout.

## Releasing (maintainers)

The PyPI distribution is `pomo-timer`; the command is `pomo`. PyPI shows the
project URLs and version from the newest uploaded distribution, so metadata
changes require a new version upload (they cannot be edited on an old release).

```sh
# 0. bump the version (pyproject.toml and the fallback in pomo/__init__.py)
# 1. build and check
python3 -m pip install build twine
cd cli
rm -rf dist/
python3 -m build
python3 -m twine check dist/*

# 2. optional: verify on TestPyPI first
python3 -m twine upload --repository testpypi dist/*
pipx install --index-url https://test.pypi.org/simple/ pomo-timer

# 3. configure PyPI trusted publishing for the new repo, then publish
gh workflow run publish.yml -R qqiwei/pomo
# or push a PyPI-specific tag: git tag cli-pypi-v0.3.0 && git push origin cli-pypi-v0.3.0
```

PyPI trusted publishing (project `pomo-timer` → *Publishing* → add a publisher):

* Owner: `qqiwei`
* Repository: `pomo`
* Workflow name: `publish.yml`
* Environment name: `pypi`

The workflow `.github/workflows/publish.yml` runs tests, builds the wheel and
sdist, runs `twine check`, smoke-tests the wheel, and publishes with
`pypa/gh-action-pypi-publish` (OIDC, no token secret). App releases use tags
`cli-v0.3.0`, `mac-v0.3.0`, `ios-v0.3.0`; the PyPI publish workflow is triggered
manually or by `cli-pypi-v*` tags so creating a GitHub release does not fail
before trusted publishing is configured.

Manual upload without GitHub Actions: `python3 -m twine upload dist/*` with an
API token in `~/.pypirc` or `TWINE_USERNAME=__token__ TWINE_PASSWORD=pypi-...`.
