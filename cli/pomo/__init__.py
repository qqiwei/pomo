"""pomo - a command-line pomodoro timer."""

from importlib.metadata import PackageNotFoundError, version as _dist_version

try:
    __version__ = _dist_version("pomo-timer")
except PackageNotFoundError:  # source checkout without an installation
    __version__ = "0.3.0"
