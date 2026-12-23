"""Python side of scripts/hc-system.sh: system tweaks and AppImages.

The detection rules live in that one script, so the app and the command line
always agree. System tweaks are only ever shown, never applied.
"""

from __future__ import annotations

import os
import subprocess
from dataclasses import dataclass
from pathlib import Path

from .sysinfo import system_env

BROWSER_PROCS = {"brave": "Brave", "firefox": "Firefox", "zen": "Zen", "zen-bin": "Zen",
                 "librewolf": "LibreWolf"}


def open_browsers() -> list[str]:
    """Browsers that are running right now (their files change while copying)."""
    from . import sysinfo
    names = set(sysinfo.run(["ps", "-u", str(os.getuid()), "-o", "comm="]).split())
    return sorted({label for proc, label in BROWSER_PROCS.items() if proc in names})


LABELS = {
    "@boot": "Boot loader settings",
    "@cmdline": "Kernel options in use",
    "@services": "Services you switched on or off",
    "@groups": "Groups your user is in",
}
TOKEN = "@tweak:"          # prefix of a tweak's entry in the exclude list

# Same wording as hct_after / hct_hardware in the script
AFTER = {
    "Drivers & kernel modules": "sudo mkinitcpio -P",
    "Memory, swap & kernel tuning": "sudo sysctl --system",
    "Devices (udev)": "sudo udevadm control --reload",
    "Services": "sudo systemctl daemon-reload",
}
HARDWARE = {"Drivers & kernel modules", "Boot & disks", "Display",
            "Memory, swap & kernel tuning"}


@dataclass
class Tweak:
    category: str
    path: str
    state: str               # modified | added | disabled | root | info
    package: str = "-"
    secret: bool = False
    perm: str = "-"          # the rest is only filled in from a saved report
    stored: str = "-"
    view: str = ""
    here: str = ""           # same | different | missing | unknown

    @property
    def label(self) -> str:
        home = str(Path.home())
        return LABELS.get(self.path) or (
            "~" + self.path[len(home):] if self.path.startswith(home + "/") else self.path)

    @property
    def what(self) -> str:
        if self.secret:
            return "password or key, not copied"
        return {"modified": f"changed, from {self.package}", "added": "added",
                "disabled": "switched off", "root": "read during the backup",
                "info": "for reference"}.get(self.state, "")


@dataclass
class AppImage:
    path: str
    name: str
    origin: str              # shelly | installer | -
    launchers: list[str]


def _script(*args: str, timeout: int = 180) -> str:
    from .job import scripts_dir
    try:
        r = subprocess.run(["bash", str(scripts_dir() / "hc-system.sh"), *args],
                           capture_output=True, timeout=timeout, stdin=subprocess.DEVNULL,
                           env=system_env())
        return r.stdout.decode("utf-8", "replace")
    except (OSError, subprocess.SubprocessError):
        return ""


def list_tweaks() -> list[Tweak]:
    out = []
    for line in _script("--list-tweaks").splitlines():
        c = line.split("\t")
        if len(c) == 5:
            out.append(Tweak(c[0], c[1], c[2], c[3], c[4] == "1"))
    return out


def list_appimages() -> list[AppImage]:
    out = []
    for line in _script("--list-appimages").splitlines():
        c = line.split("\t")
        if len(c) >= 3:
            out.append(AppImage(c[0], c[1], c[2], c[3:]))
    return out


def load_report(folder: str | Path, compare: bool = False) -> list[Tweak]:
    """Read the report a backup wrote (system-tweaks/tweaks.tsv)."""
    out = []
    try:
        text = (Path(folder) / "tweaks.tsv").read_text(errors="replace")
    except OSError:
        return out
    for line in text.splitlines():
        c = line.split("\t")
        if len(c) == 8:
            out.append(Tweak(c[0], c[1], c[2], c[3], c[4] == "1", c[5], c[6], c[7]))
    if compare and out:
        here = dict(l.split("\t", 1) for l in _script("--compare", str(folder)).splitlines()
                    if "\t" in l)
        for t in out:
            t.here = here.get(t.path, "unknown")
    return out


def change_text(t: Tweak, folder: str | Path | None = None) -> str:
    """The change in readable form: from a saved report, or live."""
    if folder:
        try:
            return (Path(folder) / t.view).read_text(errors="replace")
        except OSError:
            return ""
    return _script("--show", t.path, t.state, t.package, timeout=60)


def edit_only(t: Tweak) -> bool:
    return (t.category == "Boot & disks" or t.path.startswith("/etc/sudoers")
            or (t.state == "modified" and t.here != "missing"))


def add_command(t: Tweak, folder: str | Path) -> str:
    """The command to add this by hand (works in fish and bash).

    Boot files name the old PC's disks and changed package files hold defaults
    that belong to this PC, so those are opened for editing, never replaced.
    """
    src = Path(folder) / t.stored
    if t.stored == "-" or not src.exists() or t.path.startswith(("@", "/home/")):
        return ""
    q = lambda s: "'" + str(s).replace("\\", "\\\\").replace("'", "\\'") + "'" \
        if "'" in str(s) else f"'{s}'"
    if edit_only(t):
        return (f"sudo visudo -f {q(t.path)}" if t.path.startswith("/etc/sudoers")
                else f"sudo nano {q(t.path)}")
    if src.is_dir():
        return f"sudo cp -r {q(os.path.abspath(src))} {q(os.path.dirname(t.path) + '/')}"
    perm = t.perm if t.perm.isdigit() else "644"
    return f"sudo install -Dm{perm} {q(os.path.abspath(src))} {q(t.path)}"
