import contextlib
import io
import os
import sqlite3
import sys
import tempfile
import unittest
from datetime import datetime, timedelta
from unittest import mock
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from pomo import command, config, db, i18n, session, stats, when  # noqa: E402
from pomo.duration import DurationError, parse_duration  # noqa: E402


class DurationTest(unittest.TestCase):
    def test_plain_number_is_minutes(self):
        self.assertEqual(parse_duration("25"), 25)

    def test_units(self):
        self.assertEqual(parse_duration("90m"), 90)
        self.assertEqual(parse_duration("1.5h"), 90)
        self.assertEqual(parse_duration("1h30m"), 90)
        self.assertEqual(parse_duration("1h30"), 90)

    def test_rejects_garbage(self):
        for bad in ("", "abc", "0", "-5", "25x"):
            with self.assertRaises(DurationError):
                parse_duration(bad)

    def test_respects_a_configured_limit(self):
        self.assertEqual(parse_duration("30", max_minutes=30), 30)
        with self.assertRaises(DurationError):
            parse_duration("30.5", max_minutes=30)
        with self.assertRaises(DurationError):
            parse_duration("25h", max_minutes=120)


class CompletionTest(unittest.TestCase):
    def test_state_values(self):
        from pomo import completion

        self.assertEqual(completion.complete_state("wo"), ["workday"])
        self.assertEqual(completion.complete_state(""), list(stats.VALID_STATES))

    def test_duration_values(self):
        from pomo import completion

        self.assertIn("90m", completion.complete_duration("9"))

    def test_duration_prefix(self):
        from pomo import completion

        self.assertIn("25", completion.complete_duration("2"))

    def test_tags_and_marks_come_from_the_db(self):
        import os
        from unittest import mock

        from pomo import completion

        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "c.db")}):
                conn = db.connect()
                db.insert_pomo(conn, 25, tag="study", mark="read")
                db.insert_pomo(conn, 25, tag="study", mark="write")
                db.insert_pomo(conn, 25, tag="coding", mark="refactor")
                conn.close()

                self.assertEqual(completion.complete_tag("st"), ["study"])
                self.assertEqual(completion.complete_mark("re"), ["read", "refactor"])

    def test_parser_actions_carry_completers(self):
        import argparse

        from pomo import cli, completion

        parser = cli.build_parser()
        subs = next(
            action for action in parser._actions
            if isinstance(action, argparse._SubParsersAction)
        ).choices
        start = {action.dest: action for action in subs["start"]._actions}
        self.assertIs(start["duration"].completer, completion.complete_duration)
        self.assertIs(start["tag"].completer, completion.complete_tag)
        self.assertIs(start["mark"].completer, completion.complete_mark)
        select = {action.dest: action for action in subs["days"]._actions}
        self.assertIs(select["tag"].completer, completion.complete_tag)
        self.assertIs(select["at_range"].completer, completion.complete_moment)
        delete = {action.dest: action for action in subs["delete"]._actions}
        self.assertIs(delete["tag"].completer, completion.complete_tag)
        self.assertIs(delete["at"].completer, completion.complete_moment)
        state = {action.dest: action for action in subs["state"]._actions}
        self.assertIs(state["state_value"].completer, completion.complete_state)


class ConfigTest(unittest.TestCase):
    """Tunables live in ``settings``; ``meta`` holds runtime state only."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "config.db"
        self.conn = db.connect(self.path)
        self.addCleanup(self.conn.close)

    def test_defaults_are_seeded_into_settings(self):
        rows = {
            row["key"]: row["value"]
            for row in self.conn.execute("SELECT key, value FROM settings")
        }
        for key, default in config.DEFAULTS.items():
            self.assertEqual(rows.get(key), default)

    def test_meta_is_empty_while_nothing_runs(self):
        self.assertEqual(
            self.conn.execute("SELECT COUNT(*) AS n FROM runtime").fetchone()["n"], 0
        )

    def test_user_values_survive_reopening(self):
        config.set_value(self.conn, "label_width", "20")
        self.conn.commit()
        self.conn.close()

        reopened = db.connect(self.path)
        self.addCleanup(reopened.close)
        self.assertEqual(config.get_int(reopened, "label_width"), 20)

    def test_moves_old_meta_tunables_into_settings(self):
        # Simulate a database from before the split: no settings table,
        # tuning rows still in meta, plus a runtime row.
        from unittest import mock

        self.conn.execute("DROP TABLE settings")
        self.conn.execute("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)")
        self.conn.execute("INSERT INTO meta(key, value) VALUES('label_width', '20')")
        self.conn.execute("INSERT INTO meta(key, value) VALUES('running_id', 'abc')")
        self.conn.commit()
        self.conn.close()

        # Before any write, the read-only peek still sees the old location.
        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}):
            self.assertEqual(config.peek("label_width"), "20")

        reopened = db.connect(self.path)
        self.addCleanup(reopened.close)
        self.assertEqual(config.get_int(reopened, "label_width"), 20)
        stored = {row["key"] for row in reopened.execute("SELECT key FROM settings")}
        self.assertEqual(stored, set(config.DEFAULTS))
        # stale meta runtime rows are dropped, tuning keys move to settings
        self.assertIsNone(db.get_meta(reopened, "running_id"))
        self.assertIsNone(db.get_meta(reopened, "label_width"))

    def test_numbers_fall_back_to_the_default_and_clamp(self):
        for raw, expected in (("abc", 10), ("", 10), ("-1", 0), ("20", 20), ("999", 40)):
            config.set_value(self.conn, "label_width", raw)
            self.conn.commit()
            self.assertEqual(config.get_int(self.conn, "label_width"), expected, raw)

    def test_floats_and_choices_fall_back(self):
        config.set_value(self.conn, "lookup_days", "nope")
        config.set_value(self.conn, "poll_seconds", "0")
        config.set_value(self.conn, "initial_state", "nope")
        self.conn.commit()
        self.assertEqual(config.get_float(self.conn, "lookup_days"), 7.0)
        self.assertEqual(config.get_float(self.conn, "poll_seconds"), 0.1)
        self.assertEqual(
            config.get_choice(self.conn, "initial_state", stats.VALID_STATES),
            "vacation",
        )

    def test_state_config_is_used(self):
        config.set_value(self.conn, "initial_state", "holiday")
        self.conn.commit()
        self.assertEqual(stats.current_state(self.conn), ("holiday", None))

    def test_legacy_weekend_initial_state_is_workday(self):
        config.set_value(self.conn, "initial_state", "weekend")
        self.conn.commit()
        self.assertEqual(stats.current_state(self.conn), ("workday", None))

    def test_split_weekends_setting(self):
        self.assertTrue(config.get_bool(self.conn, "split_weekends"))
        config.set_value(self.conn, "split_weekends", "0")
        self.conn.commit()
        self.assertFalse(config.get_bool(self.conn, "split_weekends"))
        config.set_value(self.conn, "split_weekends", "nope")
        self.conn.commit()
        self.assertTrue(config.get_bool(self.conn, "split_weekends"))


class DaysTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.conn = db.connect(Path(self.tmp.name) / "test.db")

    def tearDown(self):
        self.conn.close()
        self.tmp.cleanup()

    def test_split_within_one_hour(self):
        start = datetime(2026, 3, 1, 10, 30)
        self.assertEqual(stats.split_minutes(start, 20), {("2026-03-01", 10): 20})

    def test_split_crossing_hours(self):
        start = datetime(2026, 3, 1, 10, 30)
        self.assertEqual(
            stats.split_minutes(start, 90),
            {("2026-03-01", 10): 30, ("2026-03-01", 11): 60},
        )

    def test_split_crossing_midnight(self):
        start = datetime(2026, 3, 1, 23, 30)
        self.assertEqual(
            stats.split_minutes(start, 60),
            {("2026-03-01", 23): 30, ("2026-03-02", 0): 30},
        )

    def test_update_days_is_incremental(self):
        db.insert_pomo(self.conn, 25, at=datetime.now().replace(hour=9, minute=0, second=0))
        row = self.conn.execute("SELECT id FROM pomos").fetchone()
        db.set_done(self.conn, row["id"])

        self.assertEqual(stats.update_days(self.conn), 1)
        self.assertEqual(stats.update_days(self.conn), 0)

        total = self.conn.execute("SELECT SUM(minutes) AS m FROM days").fetchone()["m"]
        self.assertEqual(total, 25)

    def test_completed_pomos_are_folded_incrementally(self):
        at = datetime.now().replace(hour=9, minute=0, second=0)
        db.insert_pomo(self.conn, 25, at=at)
        self.assertEqual(stats.update_days(self.conn), 1)

        db.insert_pomo(self.conn, 30, at=at + timedelta(minutes=30))
        self.assertEqual(stats.update_days(self.conn), 1)
        self.assertEqual(stats.update_days(self.conn), 0)

        total = self.conn.execute("SELECT SUM(minutes) AS m FROM days").fetchone()["m"]
        self.assertEqual(total, 55)

    def test_update_days_folds_a_flow_completed_after_later_pomos(self):
        at = datetime.now().replace(hour=9, minute=0, second=0)
        db.insert_pomo(self.conn, 25, at=at)
        self.assertEqual(stats.update_days(self.conn), 1)

        flow = db.insert_pomo(self.conn, 40.0, at=at - timedelta(hours=1))
        self.assertEqual(stats.update_days(self.conn), 1)
        self.assertEqual(stats.update_days(self.conn), 0)

        total = self.conn.execute("SELECT SUM(minutes) AS m FROM days").fetchone()["m"]
        self.assertEqual(total, 65)
        stored = db.get_pomo(self.conn, flow["id"])
        self.assertEqual(stored["minutes"], 40.0)
        self.assertEqual(stored["days_done"], 1)

    def test_migrates_away_the_flow_column(self):
        path = Path(self.tmp.name) / "old-flow.db"
        legacy = sqlite3.connect(path)
        legacy.executescript(
            """
            CREATE TABLE pomos (
                id TEXT PRIMARY KEY,
                at TEXT NOT NULL,
                mins REAL NOT NULL,
                tag TEXT,
                mark TEXT,
                done INTEGER NOT NULL DEFAULT 0,
                flow INTEGER NOT NULL DEFAULT 0,
                days_done INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE days (
                day TEXT NOT NULL,
                hour INTEGER NOT NULL,
                minutes REAL NOT NULL DEFAULT 0,
                PRIMARY KEY (day, hour)
            );
            CREATE TABLE states (at TEXT PRIMARY KEY, state TEXT NOT NULL);
            CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
            """
        )
        legacy.execute(
            "INSERT INTO pomos(id, at, mins, done, flow, days_done) "
            "VALUES('old', '2026-03-01T09:00:00', 20, 1, 1, 1)"
        )
        legacy.commit()
        legacy.close()

        conn = db.connect(path)
        columns = {info["name"] for info in conn.execute("PRAGMA table_info(pomos)")}
        self.assertNotIn("flow", columns)
        row = db.get_pomo(conn, "old")
        self.assertEqual(row["minutes"], 20)
        self.assertEqual(row["days_done"], 1)
        conn.close()

    def test_migrates_old_pomo_table_without_double_counting_days(self):
        path = Path(self.tmp.name) / "old.db"
        legacy = sqlite3.connect(path)
        legacy.executescript(
            """
            CREATE TABLE pomos (
                id TEXT PRIMARY KEY,
                at TEXT NOT NULL,
                mins REAL NOT NULL,
                tag TEXT,
                mark TEXT,
                done INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE days (
                day TEXT NOT NULL,
                hour INTEGER NOT NULL,
                minutes REAL NOT NULL DEFAULT 0,
                PRIMARY KEY (day, hour)
            );
            CREATE TABLE states (at TEXT PRIMARY KEY, state TEXT NOT NULL);
            CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
            """
        )
        legacy.execute(
            "INSERT INTO pomos(id, at, mins, done) "
            "VALUES('old', '2026-03-01T09:00:00', 25, 1)"
        )
        legacy.execute(
            "INSERT INTO days(day, hour, minutes) VALUES('2026-03-01', 9, 25)"
        )
        legacy.execute("INSERT INTO meta VALUES('days_cursor_at', '2026-03-01T09:00:00')")
        legacy.execute("INSERT INTO meta VALUES('days_cursor_id', 'old')")
        legacy.commit()
        legacy.close()

        conn = db.connect(path)
        row = db.get_pomo(conn, "old")
        columns = {info["name"] for info in conn.execute("PRAGMA table_info(pomos)")}
        self.assertNotIn("flow", columns)
        self.assertEqual(row["days_done"], 1)
        self.assertEqual(stats.update_days(conn), 0)
        total = conn.execute("SELECT SUM(minutes) AS m FROM days").fetchone()["m"]
        self.assertEqual(total, 25)
        self.assertIsNone(db.get_meta(conn, "days_cursor_at"))
        conn.close()

    def test_state_grouping(self):
        from unittest import mock

        friday = datetime(2026, 12, 18, 9, 0, 0)
        with mock.patch.object(db, "now", return_value=friday):
            _, _, stamp, _ = stats.set_state(self.conn, "workday")
        saturday = datetime(2026, 12, 19, 10, 0, 0)
        sunday = datetime(2026, 12, 20, 10, 0, 0)
        db.insert_pomo(self.conn, 25, tag="study", at=friday + timedelta(hours=1))
        db.insert_pomo(self.conn, 25, tag="study", at=saturday)
        db.insert_pomo(self.conn, 25, tag="study", at=sunday)

        states = stats.load_states(self.conn)
        self.assertEqual(stats.state_at(states, stamp - timedelta(minutes=1)), "vacation")
        self.assertEqual(
            stats.state_at(states, friday + timedelta(minutes=1)), "workday"
        )
        self.assertEqual(stats.state_at(states, saturday), "weekend")
        self.assertEqual(
            stats.state_at(states, saturday, split_weekends=False), "workday"
        )

        rows = stats._summary_rows(
            self.conn, ["at >= ?"], [db.iso(stamp)], True
        )
        self.assertEqual(
            sorted(rows), [("weekend", 2, 50.0), ("workday", 1, 25.0)]
        )
        merged = stats._summary_rows(
            self.conn, ["at >= ?"], [db.iso(stamp)], True, split_weekends=False
        )
        self.assertEqual(merged, [("workday", 3, 75.0)])

    def test_legacy_weekend_rows_load_as_workday(self):
        stamp = datetime(2026, 12, 18, 9, 0, 0)
        self.conn.execute(
            "INSERT INTO states(since, state) VALUES(?, ?)", (db.iso(stamp), "weekend")
        )
        self.conn.commit()
        self.assertEqual(stats.load_states(self.conn), [(stamp, "workday")])
        previous, state, since, recorded = stats.set_state(self.conn, "weekend")
        self.assertFalse(recorded)
        self.assertEqual(state, "workday")

    def test_invalid_state_rejected(self):
        with self.assertRaises(ValueError):
            stats.set_state(self.conn, "sleeping")

    def test_only_completed_pomos_live_in_the_table(self):
        at = datetime.now().replace(hour=9, minute=0, second=0)
        db.insert_pomo(self.conn, 25, tag="finished", at=at)
        start = at - timedelta(days=1)
        self.assertEqual(stats.unfinished_rows(self.conn, start), [])
        summary = stats._summary_rows(self.conn, ["at >= ?"], [db.iso(start)], False)
        self.assertEqual(summary, [("finished", 1, 25.0)])

    def test_setting_same_state_writes_nothing(self):
        previous, state, stamp, recorded = stats.set_state(self.conn, "workday")
        self.assertTrue(recorded)

        before = self.conn.execute("SELECT COUNT(*) AS c FROM states").fetchone()["c"]
        previous, state, since, recorded = stats.set_state(self.conn, "workday")
        after = self.conn.execute("SELECT COUNT(*) AS c FROM states").fetchone()["c"]

        self.assertFalse(recorded)
        self.assertEqual(previous, "workday")
        self.assertEqual(state, "workday")
        self.assertEqual(since, stamp)
        self.assertEqual(before, after)

    def test_switches_without_new_pomos_or_runtime_overwrite_the_last_row(self):
        _, _, stamp, _ = stats.set_state(self.conn, "workday")
        stats.set_state(self.conn, "holiday")
        stats.set_state(self.conn, "vacation")

        rows = self.conn.execute("SELECT since, state FROM states ORDER BY since").fetchall()
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["state"], "vacation")
        self.assertEqual(db.parse_iso(rows[0]["since"]), stamp)

    def test_new_pomo_or_runtime_keeps_previous_state_row(self):
        stats.set_state(self.conn, "workday")
        db.insert_pomo(self.conn, 25, at=db.now())
        stats.set_state(self.conn, "holiday")
        self.assertEqual(len(stats.load_states(self.conn)), 2)

        db.set_running_session(
            self.conn,
            {"id": "p1", "at": db.iso(db.now()), "minutes": 25, "tag": None, "mark": None, "pid": 1},
        )
        self.conn.commit()
        stats.set_state(self.conn, "vacation")
        self.assertEqual(len(stats.load_states(self.conn)), 3)

    def test_initialize_state_writes_first_row_only_once(self):
        state, stamp = stats.initialize_state(self.conn, "holiday")
        self.assertEqual(state, "holiday")
        self.assertIsNotNone(stamp)
        self.assertEqual(len(stats.load_states(self.conn)), 1)
        stats.initialize_state(self.conn, "workday")
        self.assertEqual(len(stats.load_states(self.conn)), 1)
        self.assertEqual(stats.current_state(self.conn)[0], "holiday")


class ElapsedMinutesTest(unittest.TestCase):
    def test_keeps_fractional_minutes(self):
        from datetime import timedelta
        from unittest import mock

        now = datetime(2026, 12, 18, 12, 0, 0)
        with mock.patch.object(db, "now", return_value=now):
            self.assertEqual(db.elapsed_minutes(now - timedelta(seconds=20)), 0.33)
            self.assertEqual(db.elapsed_minutes(now - timedelta(seconds=90)), 1.5)
            self.assertEqual(
                db.elapsed_minutes(now - timedelta(minutes=25, seconds=30)), 25.5
            )


class SessionTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.conn = db.connect(Path(self.tmp.name) / "test.db")

    def tearDown(self):
        self.conn.close()
        self.tmp.cleanup()

    def _set_running(self, minutes, tag=None, mark=None, at=None, pid=4242):
        data = {
            "id": "pomo-1",
            "at": db.iso(at or db.now()),
            "minutes": minutes,
            "tag": tag,
            "mark": mark,
            "pid": pid,
        }
        db.set_running_session(self.conn, data)
        self.conn.commit()
        return data

    def test_stale_running_state_is_cleared(self):
        self._set_running(25, pid=999999)
        self.assertIsNone(session.get_running(self.conn))
        self.assertIsNone(db.get_running_session(self.conn))

    def test_kill_without_running_pomo(self):
        self.assertIsNone(session.kill(self.conn))

    def test_start_flow_records_only_runtime_state(self):
        from unittest import mock

        fake = mock.Mock(pid=1234)
        with mock.patch.object(session, "_spawn_runner", return_value=fake):
            info = session.start(self.conn, 0.0, tag="deep", mark="notes", flow=True)

        self.assertIsNone(db.get_pomo(self.conn, info["id"]))
        running = db.get_running_session(self.conn)
        self.assertEqual(running["id"], info["id"])
        self.assertEqual(running["tag"], "deep")
        self.assertTrue(info["flow"])
        self.assertNotIn("end_at", info)

        rendered = session.format_running(info)
        self.assertIn(i18n.tr("running.flow_header"), rendered)
        self.assertNotIn(i18n.tr("running.remaining"), rendered)

    def test_skipping_a_flow_leaves_no_row(self):
        from unittest import mock

        self._set_running(0.0, at=db.now() - timedelta(minutes=8))
        with mock.patch.object(session, "pid_alive", return_value=True), \
                mock.patch.object(session, "_terminate"):
            killed = session.kill(self.conn, done=False)

        self.assertFalse(killed["flow"] and killed["done"])
        self.assertIsNone(db.get_pomo(self.conn, "pomo-1"))
        self.assertEqual(stats.update_days(self.conn), 0)
        self.assertIsNone(db.get_running_session(self.conn))

    def test_kill_flow_records_elapsed_minutes(self):
        from unittest import mock

        self._set_running(0.0, at=db.now() - timedelta(minutes=12))
        with mock.patch.object(session, "pid_alive", return_value=True), \
                mock.patch.object(session, "_terminate"):
            killed = session.kill(self.conn)

        self.assertTrue(killed["flow"])
        stored = db.get_pomo(self.conn, "pomo-1")
        self.assertAlmostEqual(stored["minutes"], 12.0, delta=0.5)
        self.assertEqual(stored["days_done"], 0)
        self.assertIsNone(db.get_running_session(self.conn))

    def test_kill_pomodoro_records_actual_minutes(self):
        from unittest import mock

        self._set_running(25, at=db.now() - timedelta(minutes=4))
        with mock.patch.object(session, "pid_alive", return_value=True), \
                mock.patch.object(session, "_terminate"):
            killed = session.kill(self.conn, done=True)

        stored = db.get_pomo(self.conn, "pomo-1")
        self.assertAlmostEqual(stored["minutes"], 4.0, delta=0.5)
        self.assertAlmostEqual(killed["elapsed"], 4.0, delta=0.5)

    def test_kill_pomodoro_discard_writes_no_row(self):
        from unittest import mock

        self._set_running(25, at=db.now() - timedelta(minutes=4))
        with mock.patch.object(session, "pid_alive", return_value=True), \
                mock.patch.object(session, "_terminate"):
            session.kill(self.conn, done=False)

        self.assertIsNone(db.get_pomo(self.conn, "pomo-1"))
        self.assertEqual(stats.update_days(self.conn), 0)


class NotifyTest(unittest.TestCase):
    def _dialog(self, stdout="", stderr="", returncode=0):
        from unittest import mock

        from pomo import notify

        proc = mock.Mock(stdout=stdout, stderr=stderr, returncode=returncode)
        with mock.patch.object(notify.sys, "platform", "darwin"), \
                mock.patch.object(notify.shutil, "which", return_value="/usr/bin/osascript"), \
                mock.patch.object(notify.subprocess, "run", return_value=proc):
            return notify._macos_dialog("title", "body")

    def test_macos_done_button(self):
        self.assertEqual(self._dialog(stdout="button returned:Done"), "done")

    def test_macos_discard_button(self):
        self.assertEqual(self._dialog(stdout="button returned:Discard"), "discard")

    def test_macos_cancel_counts_as_discard(self):
        self.assertEqual(
            self._dialog(stderr="execution error: User canceled. (-128)", returncode=1),
            "discard",
        )


class TimerTest(unittest.TestCase):
    """The background runner records the popup choice with actual minutes."""

    def _running(self, at, minutes, tag=None, mark=None, pid="12345"):
        return {
            "id": "pomo-1",
            "at": db.iso(at),
            "minutes": minutes,
            "tag": tag,
            "mark": mark,
            "pid": pid,
        }

    def test_completion_records_row_and_clears_running(self):
        import os
        from unittest import mock

        from pomo import timer

        with tempfile.TemporaryDirectory() as tmp:
            path = str(Path(tmp) / "test.db")
            with mock.patch.dict(os.environ, {"POMO_DB": path}):
                conn = db.connect()
                db.set_running_session(
                    conn, self._running(db.now() - timedelta(minutes=5), 1, tag="study")
                )
                conn.commit()
                conn.close()

                with mock.patch.object(
                    timer.notify, "notify_and_wait",
                    return_value=("done", "stub", []),
                ):
                    self.assertEqual(timer.run("pomo-1"), 0)

                conn = db.connect()
                stored = db.get_pomo(conn, "pomo-1")
                self.assertAlmostEqual(stored["minutes"], 5.0, delta=0.05)
                self.assertIsNone(db.get_running_session(conn))
                conn.close()

    def test_completion_discard_writes_no_row(self):
        import os
        from unittest import mock

        from pomo import timer

        with tempfile.TemporaryDirectory() as tmp:
            path = str(Path(tmp) / "test.db")
            with mock.patch.dict(os.environ, {"POMO_DB": path}):
                conn = db.connect()
                db.set_running_session(
                    conn, self._running(db.now() - timedelta(minutes=5), 1)
                )
                conn.commit()
                conn.close()

                with mock.patch.object(
                    timer.notify, "notify_and_wait",
                    return_value=("discard", "stub", []),
                ):
                    self.assertEqual(timer.run("pomo-1"), 0)

                conn = db.connect()
                self.assertIsNone(db.get_pomo(conn, "pomo-1"))
                self.assertIsNone(db.get_running_session(conn))
                conn.close()

    def test_flow_runner_waits_without_a_popup(self):
        import os
        from unittest import mock

        from pomo import timer

        with tempfile.TemporaryDirectory() as tmp:
            path = str(Path(tmp) / "test.db")
            with mock.patch.dict(os.environ, {"POMO_DB": path}):
                data = self._running(db.now(), 0.0)
                with mock.patch.object(
                    timer.db, "get_running_session", side_effect=[data, data, None]
                ), mock.patch.object(timer.time, "sleep"), mock.patch.object(
                    timer.notify, "notify_and_wait"
                ) as notify_mock:
                    self.assertEqual(timer.run("pomo-1"), 0)

                notify_mock.assert_not_called()

    def test_popup_uses_tag_updated_while_waiting(self):
        import os
        from unittest import mock

        from pomo import timer

        with tempfile.TemporaryDirectory() as tmp:
            path = str(Path(tmp) / "test.db")
            with mock.patch.dict(os.environ, {"POMO_DB": path}):
                conn = db.connect()
                db.set_running_session(
                    conn,
                    self._running(
                        db.now() - timedelta(minutes=5), 1, tag="old"
                    ),
                )
                conn.commit()
                conn.close()

                def change_tag(_target, _poll=None):
                    update = db.connect()
                    db.update_session_meta(update, "pomo-1", tag="new")
                    update.close()

                with mock.patch.object(timer, "sleep_until", side_effect=change_tag), \
                        mock.patch.object(
                            timer.notify, "notify_and_wait",
                            return_value=("done", "stub", []),
                        ) as notify_mock:
                    self.assertEqual(timer.run("pomo-1"), 0)

                _title, message = notify_mock.call_args.args
                self.assertIn("tag: new", message)


class CliTest(unittest.TestCase):
    def test_old_flags_and_removed_commands_are_gone(self):
        from pomo import cli

        for argv in (
            ["25"], ["-k"], ["-l"], ["--db-path"], ["-f", "25"], ["--delete"],
            ["-h"], ["--help"], ["-V"], ["--version"], ["--lang", "zh", "status"],
            ["command"], ["db", "--filepath"], ["status", "-h"],
        ):
            with contextlib.redirect_stderr(io.StringIO()), \
                    self.assertRaises(SystemExit) as caught:
                cli.main(argv)
            self.assertEqual(caught.exception.code, 2)

    def test_filepath(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.main(["filepath"]), 0)
        self.assertTrue(out.getvalue().strip().endswith("pomo.db"))

    def test_help_subcommand(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.main(["help"]), 0)
        self.assertIn("start", out.getvalue())
        self.assertIn("delete", out.getvalue())
        self.assertNotIn("\n    command", out.getvalue())
        self.assertNotIn("positional arguments:", out.getvalue())

        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.main(["help", "start"]), 0)
        self.assertIn("--duration", out.getvalue())

        with contextlib.redirect_stderr(io.StringIO()), \
                self.assertRaises(SystemExit) as caught:
            cli.main(["help", "nope"])
        self.assertEqual(caught.exception.code, 2)

    def _seed_select_db(self, tmp):
        conn = db.connect(Path(tmp) / "sel.db")
        stats.set_state(conn, "workday")
        for tag, mark in (("work", "deep"), ("life", "other")):
            row = db.insert_pomo(conn, 25, tag=tag, mark=mark, at=db.now())
            db.finish_session(conn, row["id"], 25, True)
        conn.close()

    def test_select_tag_filter(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            self._seed_select_db(tmp)
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "sel.db")}), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["days", "--tag", "work"]), 0)
        self.assertIn("work", out.getvalue())
        self.assertNotIn("life", out.getvalue())

    def test_select_state_joins_the_states_table(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            self._seed_select_db(tmp)
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "sel.db")}), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["days", "--state"]), 0)
        self.assertTrue(
            "workday" in out.getvalue() or "weekend" in out.getvalue()
        )

    def test_days_state_can_disable_weekend_split(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            self._seed_select_db(tmp)
            db_path = Path(tmp) / "sel.db"
            conn = db.connect(db_path)
            config.set_value(conn, "split_weekends", "0")
            conn.commit()
            conn.close()
            with mock.patch.dict(os.environ, {"POMO_DB": str(db_path)}), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["days", "--state", "--no-split-weekends"]), 0)
        self.assertIn("by state", out.getvalue())
        self.assertNotIn("weekend", out.getvalue())

    def test_select_bare_tag_uses_multi_picker(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            self._seed_select_db(tmp)
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "sel.db")}), \
                    mock.patch.object(
                        cli.command, "pick_category_multi", return_value=["work"]
                    ) as pick, contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["days", "--tag"]), 0)
        pick.assert_called_once()
        self.assertEqual(pick.call_args.args[1], "tag")
        self.assertIn("work", out.getvalue())

    def test_select_at_range_window(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            self._seed_select_db(tmp)
            start = (db.now() - timedelta(days=1)).strftime("%Y-%m-%d")
            end = db.now().strftime("%Y-%m-%d")
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "sel.db")}), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(
                    cli.main(["days", "--at-range", start, end]), 0
                )
        self.assertIn("pomo summary", out.getvalue())

    def test_start_uses_duration_and_flow_without_it(self):
        import os
        from unittest import mock

        from pomo import cli

        def info(flow=False):
            started = db.now()
            return {
                "id": "p", "at": started, "minutes": 0.0 if flow else 25.0,
                "tag": None, "mark": None, "pid": 1, "flow": flow,
                "elapsed": 0.0, "remaining": None, "progress": None,
                "end_at": started + timedelta(minutes=25),
            }

        with tempfile.TemporaryDirectory() as tmp:
            env = {"POMO_DB": str(Path(tmp) / "start.db")}
            with mock.patch.dict(os.environ, env), \
                    mock.patch.object(cli.session, "start", return_value=info()) as start, \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(cli.main(["start", "--duration", "25", "--tag", "dev"]), 0)
            self.assertEqual(start.call_args.args[1], 25.0)
            self.assertEqual(start.call_args.kwargs["tag"], "dev")
            self.assertFalse(start.call_args.kwargs["flow"])

            with mock.patch.dict(os.environ, env), \
                    mock.patch.object(cli.session, "start", return_value=info(True)) as start, \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(cli.main(["start"]), 0)
            self.assertEqual(start.call_args.args[1], 0.0)
            self.assertTrue(start.call_args.kwargs["flow"])

    def test_state_without_set_prints_the_raw_value(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "st.db")}), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["state"]), 0)
        self.assertEqual(out.getvalue().strip(), "vacation")

    def test_state_list_prints_recorded_switches(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            env = {"POMO_DB": str(Path(tmp) / "st.db")}
            with mock.patch.dict(os.environ, env), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["state", "--list"]), 0)
            self.assertIn("no state switches", out.getvalue())
            with mock.patch.dict(os.environ, env), \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(cli.main(["state", "--set", "workday"]), 0)
            with mock.patch.dict(os.environ, env), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["state", "--list"]), 0)
            self.assertIn("workday", out.getvalue())

    def test_state_set_without_value_uses_fzf(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "st.db")}), \
                    mock.patch.object(cli.command, "pick_state", return_value="holiday"), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["state", "--set"]), 0)
                self.assertEqual(cli.main(["state"]), 0)
        self.assertIn("holiday", out.getvalue().splitlines()[-1])

    def test_select_without_spec_uses_default_window(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "sel.db")}), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["days"]), 0)
        self.assertIn("last 7 days", out.getvalue())

    def test_status_prints_version_first(self):
        import os
        from unittest import mock

        from pomo import cli

        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.dict(os.environ, {"POMO_DB": str(Path(tmp) / "st.db")}), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(cli.main(["status"]), 0)
        first = out.getvalue().splitlines()[0]
        self.assertTrue(first.startswith("pomo "))


class I18nTest(unittest.TestCase):
    @staticmethod
    def _has_cjk(text: str) -> bool:
        return any("\u4e00" <= char <= "\u9fff" or "\u3000" <= char <= "\u303f" for char in text)

    def test_messages_are_english_only(self):
        for key, text in i18n.MESSAGES.items():
            self.assertFalse(self._has_cjk(text), f"{key} contains non-English text")

    def test_state_with_label_hides_redundant_english_labels(self):
        self.assertEqual(i18n.state_with_label("vacation"), "vacation")
        self.assertEqual(i18n.state_with_label("weekend"), "weekend")
        self.assertEqual(i18n.state_with_label("workday"), "workday (work day)")


class UpdateMetaTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "update.db"
        self.conn = db.connect(self.path)
        db.ensure_tag(self.conn, "old")
        db.ensure_mark(self.conn, "old note")
        db.set_running_session(
            self.conn,
            {
                "id": "pomo-1",
                "at": db.iso(db.now()),
                "minutes": 25,
                "tag": "old",
                "mark": "old note",
                "pid": os.getpid(),
            },
        )
        self.conn.commit()
        self.row_id = "pomo-1"
        patcher = mock.patch.object(session, "pid_alive", return_value=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def tearDown(self):
        self.conn.close()

    def args(self, tag=None, mark=None):
        from types import SimpleNamespace

        return SimpleNamespace(tag=tag, mark=mark)

    def test_updates_tag_only(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_update(self.conn, self.args(tag="new")), 0)
        row = db.get_running_session(self.conn)
        self.assertEqual(row["tag"], "new")
        self.assertEqual(row["mark"], "old note")

    def test_updates_mark_only(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_update(self.conn, self.args(mark="new note")), 0)
        row = db.get_running_session(self.conn)
        self.assertEqual(row["tag"], "old")
        self.assertEqual(row["mark"], "new note")

    def test_empty_string_clears_the_field(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(
                cli.cmd_update(self.conn, self.args(tag="", mark="")), 0
            )
        row = db.get_running_session(self.conn)
        self.assertIsNone(row["tag"])
        self.assertIsNone(row["mark"])

    def test_no_running_session_catalogues_the_tag(self):
        from pomo import cli

        with mock.patch.object(cli.session, "get_running", return_value=None), \
                mock.patch.object(cli.db, "update_session_meta") as update_mock, \
                contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_update(self.conn, self.args(tag="new")), 0)
        update_mock.assert_not_called()
        self.assertIn("new", [row["tag"] for row in db.tag_rows(self.conn)])
        self.assertIn(i18n.tr("catalog.added", kind="tag", value="new"), out.getvalue())

    def test_no_running_session_with_empty_meta_still_reports(self):
        from pomo import cli

        with mock.patch.object(cli.session, "get_running", return_value=None), \
                contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertEqual(cli.cmd_update(self.conn, self.args(tag="", mark="")), 1)
        self.assertIn(i18n.tr("update.none"), err.getvalue())

    def test_main_dispatches_tag_updates(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.main(["tag", "--new", "new"]), 0)
        row = db.get_running_session(self.conn)
        self.assertEqual(row["tag"], "new")

    def test_bare_tag_uses_the_picker(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch.object(cli.command, "pick_category", return_value="fresh"), \
                mock.patch.object(cli.session, "get_running", return_value=None), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.main(["tag", "--new"]), 0)
        self.assertIn("fresh", [row["tag"] for row in db.tag_rows(self.conn)])

    def test_bare_tag_attaches_to_the_running_session(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch.object(cli.command, "pick_category", return_value="fresh"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.main(["tag"]), 0)
        row = db.get_running_session(self.conn)
        self.assertEqual(row["tag"], "fresh")

    def test_bare_mark_without_a_running_session_sets_a_preset(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch.object(cli.command, "pick_category", return_value="note"), \
                mock.patch.object(cli.session, "get_running", return_value=None), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.main(["mark"]), 0)
        self.assertEqual(db.get_pending_mark(self.conn), "note")
        self.assertIn(i18n.tr("catalog.pending", kind="mark", value="note"), out.getvalue())

    def test_tag_list_shows_the_catalogue(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.main(["tag", "--list"]), 0)
        self.assertIn("old\tfalse", out.getvalue())

    def test_new_and_list_are_mutually_exclusive(self):
        from pomo import cli

        with contextlib.redirect_stderr(io.StringIO()), \
                self.assertRaises(SystemExit) as caught:
            cli.main(["tag", "--new", "x", "--list"])
        self.assertEqual(caught.exception.code, 2)


class PendingMetaTest(unittest.TestCase):
    """tag/mark can be preset while idle and are consumed by the next start."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "pending.db"
        self.conn = db.connect(self.path)
        self.addCleanup(self.conn.close)

    def _start(self, *extra):
        import os
        from unittest import mock

        from pomo import cli

        fake = mock.Mock(pid=1234)
        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch.object(cli.session, "_spawn_runner", return_value=fake), \
                contextlib.redirect_stdout(io.StringIO()):
            return cli.main(["start", "--duration", "25", *extra])

    def test_cli_presets_are_stored_in_meta(self):
        import os
        from unittest import mock

        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch.object(cli.session, "get_running", return_value=None), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.main(["tag", "--new", "work"]), 0)
            self.assertEqual(cli.main(["mark", "--new", "deep"]), 0)
        self.assertEqual(db.get_pending_tag(self.conn), "work")
        self.assertEqual(db.get_pending_mark(self.conn), "deep")

    def test_start_consumes_the_pending_values(self):
        db.set_pending_tag(self.conn, "work")
        db.set_pending_mark(self.conn, "deep")
        self.conn.commit()
        self.assertEqual(self._start(), 0)
        row = db.get_running_session(self.conn)
        self.assertEqual(row["tag"], "work")
        self.assertEqual(row["mark"], "deep")
        self.assertIsNone(db.get_pending_tag(self.conn))
        self.assertIsNone(db.get_pending_mark(self.conn))
        self.assertEqual(stats.current_state(self.conn)[0], "vacation")
        self.assertEqual(len(stats.load_states(self.conn)), 1)

    def test_explicit_option_overrides_only_that_field(self):
        db.set_pending_tag(self.conn, "work")
        db.set_pending_mark(self.conn, "deep")
        self.conn.commit()
        self.assertEqual(self._start("--tag", "life"), 0)
        row = db.get_running_session(self.conn)
        self.assertEqual(row["tag"], "life")
        self.assertEqual(row["mark"], "deep")

    def test_empty_new_clears_the_pending_value(self):
        import os
        from unittest import mock

        from pomo import cli

        db.set_pending_tag(self.conn, "work")
        self.conn.commit()
        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch.object(cli.session, "get_running", return_value=None), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.main(["tag", "--new", ""]), 0)
        self.assertIsNone(db.get_pending_tag(self.conn))


class StopTest(unittest.TestCase):
    """``pomo stop`` ends the running session without any prompt."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.conn = db.connect(Path(self.tmp.name) / "stop.db")
        self.addCleanup(self.conn.close)

    def _info(self):
        start = datetime.now() - timedelta(minutes=3)
        return {
            "id": "pomo-1",
            "at": start,
            "minutes": 25.0,
            "tag": "study",
            "mark": None,
            "pid": 4242,
            "elapsed": 3.0,
            "remaining": 22.0,
            "progress": 0.12,
        }

    def args(self, discard=False):
        from types import SimpleNamespace

        return SimpleNamespace(discard=discard)

    def test_stop_without_running_fails(self):
        from unittest import mock

        from pomo import cli

        with mock.patch.object(cli.session, "get_running", return_value=None), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_stop(self.conn, self.args()), 1)

    def test_stop_records_as_done_without_prompt(self):
        from unittest import mock

        from pomo import cli

        info = self._info()
        killed = dict(info, done=1, elapsed=3.5)
        with mock.patch.object(cli.session, "get_running", return_value=info), \
                mock.patch.object(cli.session, "kill", return_value=killed) as kill_mock, \
                mock.patch("builtins.input") as input_mock, \
                contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_stop(self.conn, self.args()), 0)
        input_mock.assert_not_called()
        kill_mock.assert_called_once_with(self.conn, done=True)
        self.assertIn(i18n.tr("kill.done", elapsed=3.5), out.getvalue())

    def test_stop_discard_skips_statistics(self):
        from unittest import mock

        from pomo import cli

        info = self._info()
        killed = dict(info, done=0, elapsed=5.0)
        with mock.patch.object(cli.session, "get_running", return_value=info), \
                mock.patch.object(cli.session, "kill", return_value=killed) as kill_mock, \
                contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_stop(self.conn, self.args(discard=True)), 0)
        kill_mock.assert_called_once_with(self.conn, done=False)
        self.assertIn(i18n.tr("kill.discarded", elapsed=5.0), out.getvalue())

    def test_kill_stores_end_minus_start_as_fractions(self):
        from unittest import mock

        started = db.now() - timedelta(seconds=90)
        db.set_running_session(
            self.conn,
            {
                "id": "pomo-1",
                "at": db.iso(started),
                "minutes": 25,
                "tag": "study",
                "mark": None,
                "pid": 4242,
            },
        )
        self.conn.commit()
        with mock.patch.object(session, "pid_alive", return_value=True), \
                mock.patch.object(session, "_terminate"), \
                mock.patch.object(db, "now", return_value=started + timedelta(seconds=90)):
            killed = session.kill(self.conn, done=True)
        self.assertIsNotNone(killed)
        stored = db.get_pomo(self.conn, "pomo-1")
        self.assertAlmostEqual(stored["minutes"], 1.5, delta=0.02)


class CatalogTest(unittest.TestCase):
    """The tag/mark catalogue is filled on use and aggregated with the days table."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.conn = db.connect(Path(self.tmp.name) / "catalog.db")
        self.addCleanup(self.conn.close)

    def _add(self, tag=None, mark=None, done=True, minutes=25):
        row = db.insert_pomo(self.conn, minutes, tag=tag, mark=mark, at=db.now())
        db.finish_session(self.conn, row["id"], minutes, done=done)
        return row

    def test_use_registers_rows_as_not_aggregated(self):
        self._add(tag="study", mark="read")
        self.assertEqual(
            [(row["tag"], row["aggregated"]) for row in db.tag_rows(self.conn)],
            [("study", 0)],
        )
        self.assertEqual(
            [(row["mark"], row["aggregated"]) for row in db.mark_rows(self.conn)],
            [("read", 0)],
        )

    def test_update_days_flips_aggregated(self):
        self._add(tag="study", mark="read")
        self.assertEqual(stats.update_days(self.conn), 1)
        self.assertEqual([row["aggregated"] for row in db.tag_rows(self.conn)], [1])
        self.assertEqual([row["aggregated"] for row in db.mark_rows(self.conn)], [1])

    def test_discarded_session_stays_pending(self):
        self._add(tag="study", done=False)
        self.assertEqual(stats.update_days(self.conn), 0)
        self.assertEqual([row["aggregated"] for row in db.tag_rows(self.conn)], [0])

    def test_null_is_reserved_and_keys_are_not_nullable(self):
        with self.assertRaises(ValueError):
            db.ensure_tag(self.conn, "null")
        with self.assertRaises(ValueError):
            db.ensure_mark(self.conn, "NULL")
        for table, column in (("tags", "tag"), ("marks", "mark")):
            info = self.conn.execute(f"PRAGMA table_info({table})").fetchall()
            self.assertEqual(
                next(row["notnull"] for row in info if row["name"] == column), 1
            )

    def test_sync_catalog_backfills_manual_inserts(self):
        self.conn.execute(
            "INSERT INTO pomos(id, at, minutes, tag, mark, days_done) "
            "VALUES('manual', ?, 25, 'raw', 'note', 1)",
            (db.iso(db.now()),),
        )
        self.conn.commit()
        db.sync_catalog(self.conn)
        self.assertEqual([row["tag"] for row in db.tag_rows(self.conn)], ["raw"])
        self.assertEqual([row["mark"] for row in db.mark_rows(self.conn)], ["note"])
        self.assertEqual([row["aggregated"] for row in db.tag_rows(self.conn)], [1])


class PickerTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.conn = db.connect(Path(self.tmp.name) / "picker.db")
        self.addCleanup(self.conn.close)
        db.ensure_tag(self.conn, "coding")
        db.ensure_tag(self.conn, "study")
        db.ensure_mark(self.conn, "read")
        self.conn.commit()

    def test_tag_picker_lists_new_first_and_selects_existing(self):
        def runner(lines):
            self.assertEqual(lines[0], "(new)\tnew")
            self.assertEqual(lines[1:], ["coding\t0", "study\t1"])
            return lines[2]

        self.assertEqual(command.pick_category(self.conn, "tag", runner=runner), "study")

    def test_new_choice_prompts_for_the_value(self):
        def runner(lines):
            return lines[0]

        self.assertEqual(
            command.pick_category(
                self.conn, "mark", runner=runner, ask=lambda kind: "fresh"
            ),
            "fresh",
        )

    def test_new_choice_hidden_when_not_allowed(self):
        def runner(lines):
            self.assertEqual(lines, ["read\t0"])
            return lines[0]

        self.assertEqual(
            command.pick_category(
                self.conn, "mark", runner=runner, allow_new=False
            ),
            "read",
        )

    def test_moment_picker_returns_a_recorded_time(self):
        row = db.insert_pomo(self.conn, 25, tag="study", at=db.now())
        db.finish_session(self.conn, row["id"], 25)
        at = db.parse_iso(row["at"])

        def runner(lines):
            self.assertIn("#study", lines[0])
            return lines[0]

        self.assertEqual(command.pick_moment(self.conn, runner=runner), at)


class MomentParseTest(unittest.TestCase):
    def test_year_range(self):
        self.assertEqual(when.parse_moment("2026"), datetime(2026, 1, 1))
        self.assertEqual(when.parse_moment("2026", end=True), datetime(2027, 1, 1))

    def test_month_range(self):
        self.assertEqual(when.parse_moment("2026-02"), datetime(2026, 2, 1))
        self.assertEqual(when.parse_moment("2026-02", end=True), datetime(2026, 3, 1))

    def test_second_precision(self):
        self.assertEqual(
            when.parse_moment("2026-12-17 10:30:05"),
            datetime(2026, 12, 17, 10, 30, 5),
        )
        self.assertEqual(
            when.parse_moment("2026-12-17 10:30:05", end=True),
            datetime(2026, 12, 17, 10, 30, 6),
        )

    def test_t_separator_and_minutes(self):
        self.assertEqual(
            when.parse_moment("2026-12-17T10:30", end=True),
            datetime(2026, 12, 17, 10, 31),
        )

    def test_invalid_values_are_rejected(self):
        for text in ("2026-13", "2026-02-30", "2026-12-17 25", "not a date"):
            with self.assertRaises(when.MomentError):
                when.parse_moment(text)

    def test_year_overflow_is_reported_as_invalid(self):
        with self.assertRaises(when.MomentError):
            when.parse_moment("9999", end=True)


class ListTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "list.db"
        self.conn = db.connect(self.path)
        self.addCleanup(self.conn.close)
        now = db.now()
        self.recent = self._add(now - timedelta(hours=1), 25, "work", "deep")
        self.old = self._add(now - timedelta(days=1), 50, "life", "other")
        self.oldest = self._add(now - timedelta(days=5), 10, None, "deep")

    def _add(self, at, minutes, tag, mark, done=True):
        row = db.insert_pomo(self.conn, minutes, tag=tag, mark=mark, at=at)
        db.finish_session(self.conn, row["id"], minutes, done=done)
        return row

    def args(self, tag=None, mark=None, at=None, at_range=None, days=None):
        from types import SimpleNamespace

        def as_list(value):
            if value is None or isinstance(value, list):
                return value
            return [value]

        return SimpleNamespace(
            tag=as_list(tag), mark=as_list(mark), at=as_list(at),
            at_range=as_list(at_range), days=days,
        )

    def test_list_all_rows_newest_first(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_list(self.conn, self.args()), 0)
        text = out.getvalue()
        self.assertIn("days_done", text.splitlines()[0])
        self.assertIn("deep", text)
        self.assertLess(text.index(self.recent["id"]), text.index(self.old["id"]))
        self.assertLess(text.index(self.old["id"]), text.index(self.oldest["id"]))

    def test_list_days_limits_the_window(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_list(self.conn, self.args(days=2)), 0)
        text = out.getvalue()
        self.assertIn(self.recent["id"], text)
        self.assertIn(self.old["id"], text)
        self.assertNotIn(self.oldest["id"], text)

    def test_list_tag_filter_and_null(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_list(self.conn, self.args(tag="work")), 0)
        self.assertIn(self.recent["id"], out.getvalue())
        self.assertNotIn(self.old["id"], out.getvalue())

        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_list(self.conn, self.args(tag="null")), 0)
        self.assertIn(self.oldest["id"], out.getvalue())
        self.assertNotIn(self.recent["id"], out.getvalue())

    def test_list_bare_tag_uses_multi_picker(self):
        from pomo import cli

        with mock.patch.object(
            cli.command, "pick_category_multi", return_value=["work"]
        ) as pick, contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_list(self.conn, self.args(tag=[])), 0)
        pick.assert_called_once()
        self.assertEqual(pick.call_args.args[1], "tag")
        self.assertIn(self.recent["id"], out.getvalue())

    def test_list_cli_days_option(self):
        import os

        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.main(["list", "-days", "2"]), 0)
        text = out.getvalue()
        self.assertIn(self.recent["id"], text)
        self.assertNotIn(self.oldest["id"], text)

        with contextlib.redirect_stderr(io.StringIO()), \
                self.assertRaises(SystemExit) as caught:
            cli.main(["list", "-days", "0"])
        self.assertEqual(caught.exception.code, 2)

    def test_list_empty_result(self):
        from pomo import cli

        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_list(self.conn, self.args(tag="ghost")), 0)
        self.assertIn("no matching pomos rows", out.getvalue())


class DeleteTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "delete.db"
        self.conn = db.connect(self.path)
        self.addCleanup(self.conn.close)
        self.now = db.now()
        self.first = self._add(1, 25, "work", "deep")
        self.second = self._add(2, 50, "work", "other")
        self.third = self._add(5, 25, "life", "deep")
        stats.update_days(self.conn)

    def _add(self, days_ago, minutes, tag, mark, done=True):
        at = self.now - timedelta(days=days_ago)
        row = db.insert_pomo(self.conn, minutes, tag=tag, mark=mark, at=at)
        db.finish_session(self.conn, row["id"], minutes, done=done)
        return row

    def _day_total(self):
        return sum(
            float(row["minutes"]) for row in stats.day_rows(
                self.conn, (self.now - timedelta(days=30)).date(), self.now.date()
            )
        )

    def args(self, tag=None, mark=None, at=None, at_range=None):
        from types import SimpleNamespace

        def as_list(value):
            if value is None or isinstance(value, list):
                return value
            return [value]

        return SimpleNamespace(
            tag=as_list(tag), mark=as_list(mark),
            at=as_list(at), at_range=as_list(at_range),
        )

    def test_delete_by_tag_removes_sessions_catalogue_and_days(self):
        from pomo import cli

        before = self._day_total()
        with mock.patch("builtins.input", return_value="y"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_delete(self.conn, self.args(tag="work")), 0)

        remaining = {row["tag"] for row in self.conn.execute("SELECT tag FROM pomos")}
        self.assertEqual(remaining, {"life"})
        self.assertEqual([row["tag"] for row in db.tag_rows(self.conn)], ["life"])
        self.assertAlmostEqual(self._day_total(), before - 75.0, places=3)

    def test_delete_by_range_uses_partial_datetimes(self):
        from pomo import cli

        start = (self.now - timedelta(days=3)).strftime("%Y-%m-%d")
        end = (self.now - timedelta(days=1)).strftime("%Y-%m-%d")
        before = self._day_total()
        with mock.patch("builtins.input", return_value="yes"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(
                cli.cmd_delete(self.conn, self.args(at_range=[start, end])), 0
            )

        rows = self.conn.execute("SELECT at FROM pomos ORDER BY at").fetchall()
        self.assertEqual(len(rows), 1)
        self.assertAlmostEqual(self._day_total(), before - 75.0, places=3)

    def test_delete_at_multi_select_deletes_every_selected_time(self):
        from pomo import cli

        first = db.parse_iso(self.first["at"])
        second = db.parse_iso(self.second["at"])
        with mock.patch.object(
            cli.command, "pick_moment_multi", return_value=[first, second]
        ) as pick, mock.patch("builtins.input", return_value="y"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_delete(self.conn, self.args(at=[])), 0)
        pick.assert_called_once_with(self.conn)
        ids = {row["id"] for row in self.conn.execute("SELECT id FROM pomos")}
        self.assertEqual(ids, {self.third["id"]})

    def test_delete_at_range_multi_select_uses_min_max(self):
        from pomo import cli

        first = db.parse_iso(self.first["at"])
        second = db.parse_iso(self.second["at"])
        with mock.patch.object(
            cli.command, "pick_moment_multi", return_value=[first, second]
        ), mock.patch("builtins.input", return_value="y"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_delete(self.conn, self.args(at_range=[])), 0)
        ids = {row["id"] for row in self.conn.execute("SELECT id FROM pomos")}
        self.assertEqual(ids, {self.third["id"]})

    def test_delete_at_explicit_value_deletes_that_record(self):
        from pomo import cli

        stamp = when.pretty(db.parse_iso(self.first["at"]))
        with mock.patch("builtins.input", return_value="y"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_delete(self.conn, self.args(at=stamp)), 0)
        ids = {row["id"] for row in self.conn.execute("SELECT id FROM pomos")}
        self.assertEqual(ids, {self.second["id"], self.third["id"]})

    def test_delete_null_tag_targets_rows_without_a_tag(self):
        from pomo import cli

        bare = self._add(0, 10, None, "deep")
        with mock.patch("builtins.input", return_value="y"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_delete(self.conn, self.args(tag="null")), 0)

        ids = {row["id"] for row in self.conn.execute("SELECT id FROM pomos")}
        self.assertNotIn(bare["id"], ids)
        self.assertEqual(len(ids), 3)
        self.assertEqual([row["tag"] for row in db.tag_rows(self.conn)], ["life", "work"])

    def test_picked_moment_is_editable_before_use(self):
        from pomo import cli

        with mock.patch.object(
            cli.command, "pick_moment", return_value=self.now
        ), mock.patch("builtins.input", return_value=""):
            kept = cli._resolve_moment(self.conn, cli.PICK, end=False)
        self.assertEqual(kept, self.now)

        with mock.patch.object(
            cli.command, "pick_moment", return_value=self.now
        ), mock.patch("builtins.input", return_value="2026-12-17"):
            edited = cli._resolve_moment(self.conn, cli.PICK, end=True)
        self.assertEqual(edited, datetime(2026, 12, 18))

    def test_reserved_null_is_rejected_as_a_tag(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch.object(cli.session, "get_running", return_value=None), \
                contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertEqual(cli.main(["tag", "--new", "null"]), 2)
        self.assertIn("null", err.getvalue())

    def test_overlong_tag_is_rejected(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertEqual(cli.main(["tag", "--new", "x" * 25]), 2)
        self.assertIn("24", err.getvalue())

    def test_nothing_to_delete_keeps_the_catalogue(self):
        from pomo import cli

        db.ensure_tag(self.conn, "ghost")
        self.conn.commit()
        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_delete(self.conn, self.args(tag="ghost")), 0)
        self.assertIn("ghost", [row["tag"] for row in db.tag_rows(self.conn)])
        self.assertIn(i18n.tr("delete.nothing"), out.getvalue())

    def test_cancel_keeps_everything(self):
        from pomo import cli

        with mock.patch("builtins.input", return_value="n"), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(cli.cmd_delete(self.conn, self.args(tag="work")), 0)

        self.assertEqual(
            self.conn.execute("SELECT COUNT(*) AS n FROM pomos").fetchone()["n"], 3
        )
        self.assertIn(i18n.tr("delete.cancelled"), out.getvalue())

    def test_invalid_datetime_is_reported(self):
        from pomo import cli

        with contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertEqual(
                cli.cmd_delete(self.conn, self.args(at="2026-02-30")), 2
            )
        self.assertIn("2026-02-30", err.getvalue())

    def test_at_range_with_one_value_is_rejected(self):
        from pomo import cli

        with contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertEqual(
                cli.cmd_delete(self.conn, self.args(at_range="2026-01-01")), 2
            )
        self.assertIn("--at-range", err.getvalue())

    def test_main_dispatches_delete_with_y(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch("builtins.input", return_value="y"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.main(["delete", "--tag", "work"]), 0)
        self.assertEqual(
            self.conn.execute("SELECT COUNT(*) AS n FROM pomos").fetchone()["n"], 1
        )

    def test_bare_delete_tag_uses_the_multi_picker(self):
        from pomo import cli

        with mock.patch.dict(os.environ, {"POMO_DB": str(self.path)}), \
                mock.patch.object(
                    cli.command, "pick_category_multi", return_value=["work"]
                ) as pick, mock.patch("builtins.input", return_value="y"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.main(["delete", "--tag"]), 0)
        pick.assert_called_once()
        self.assertEqual(pick.call_args.args[1], "tag")

    def test_multi_tag_selection_deletes_all_selected_tags(self):
        from pomo import cli

        with mock.patch.object(
            cli.command, "pick_category_multi", return_value=["work", "life"]
        ), mock.patch("builtins.input", return_value="y"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cli.cmd_delete(self.conn, self.args(tag=[])), 0)
        self.assertEqual(
            self.conn.execute("SELECT COUNT(*) AS n FROM pomos").fetchone()["n"], 0
        )
        self.assertEqual(db.tag_rows(self.conn), [])

    def test_delete_requires_a_filter(self):
        from pomo import cli

        with contextlib.redirect_stderr(io.StringIO()), \
                self.assertRaises(SystemExit) as caught:
            cli.main(["delete"])
        self.assertEqual(caught.exception.code, 2)


if __name__ == "__main__":
    unittest.main()
