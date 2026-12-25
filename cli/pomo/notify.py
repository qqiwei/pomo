"""Desktop notification that blocks until the user chooses an outcome.

macOS   : ``osascript`` ``display dialog`` with Done / Discard buttons
Linux   : ``notify-send --wait`` with Done / Discard actions, falling back to
          ``zenity --question``
Other   : no blocking notifier available; the session defaults to done
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from typing import List, Tuple

from .i18n import tr


class NotifierUnavailable(Exception):
    pass


def _apple_string(text: str) -> str:
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _macos_dialog(title: str, message: str) -> str:
    if sys.platform != "darwin":
        raise NotifierUnavailable("not macOS")
    if shutil.which("osascript") is None:
        raise NotifierUnavailable("osascript not found")

    done_label = tr("notify.button")
    done = _apple_string(done_label)
    discard = _apple_string(tr("notify.discard"))
    lines = message.splitlines() or [""]
    script = ["set msg to " + _apple_string(lines[0])]
    for line in lines[1:]:
        script.append("set msg to msg & (ASCII character 10) & " + _apple_string(line))
    script.append(
        "display dialog msg with title " + _apple_string(title) + " "
        "buttons {" + discard + ", " + done + "} default button " + done + " "
        "cancel button " + discard + " with icon note"
    )

    cmd: List[str] = ["osascript"]
    for line in script:
        cmd.extend(["-e", line])
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        if "User canceled" in proc.stderr:
            return "discard"
        raise RuntimeError(proc.stderr.strip() or "osascript failed")
    return "done" if done_label in proc.stdout else "discard"


def _linux_notify_send(title: str, message: str) -> str:
    if shutil.which("notify-send") is None:
        raise NotifierUnavailable("notify-send not found")
    proc = subprocess.run(
        [
            "notify-send",
            "--app-name=pomo",
            "--urgency=critical",
            "--icon=appointment-soon",
            "--wait",
            f"--action=done={tr('notify.button')}",
            f"--action=discard={tr('notify.discard')}",
            title,
            message,
        ],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "notify-send failed")
    return "discard" if proc.stdout.strip() == "discard" else "done"


def _zenity(title: str, message: str) -> str:
    if shutil.which("zenity") is None:
        raise NotifierUnavailable("zenity not found")
    proc = subprocess.run(
        [
            "zenity",
            "--question",
            f"--title={title}",
            f"--text={message}",
            f"--ok-label={tr('notify.button')}",
            f"--cancel-label={tr('notify.discard')}",
            "--width=360",
        ],
        capture_output=True,
        text=True,
    )
    if proc.returncode == 0:
        return "done"
    if proc.returncode == 1:
        return "discard"
    raise RuntimeError(proc.stderr.strip() or "zenity failed")


def notify_and_wait(title: str, message: str) -> Tuple[str, str, List[str]]:
    """Show a blocking notification and return ``(choice, backend, problems)``.

    ``choice`` is ``"done"`` or ``"discard"``.  When no backend is available
    the session defaults to ``"done"`` so a finished pomo is never lost.
    """
    problems: List[str] = []
    for backend in (_macos_dialog, _linux_notify_send, _zenity):
        name = backend.__name__.lstrip("_")
        try:
            return backend(title, message), name, problems
        except NotifierUnavailable as exc:
            problems.append(f"{name}: {exc}")
        except Exception as exc:  # noqa: BLE001 - never lose a finished pomo
            problems.append(f"{name}: {exc}")
    return "done", "none", problems
