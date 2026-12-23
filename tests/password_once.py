"""password_once.py SCRIPT ARGS… : runs a script exactly as the app does, with a
sudo that forgets the way the real one does, and prints how often it asked."""
import os
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from hermitcrab import job  # noqa: E402

# Real sudo remembers the password per terminal or, without one, per parent
# process. That second rule is what made it ask again and again.
SUDO = r'''#!/usr/bin/env bash
ask=0; quiet=0
while :; do case "$1" in -A) ask=1; shift ;; -n) quiet=1; shift ;; *) break ;; esac; done
tty=$(ps -o tty= -p $$ | tr -d ' /'); [ "$tty" = "?" ] && tty="parent$PPID"
if [ ! -e "$HC_TICKETS/$tty" ]; then
    [ $quiet = 1 ] && exit 1
    [ $ask = 1 ] || { echo "sudo: a terminal is required" >&2; exit 1; }
    echo asked >> "$HC_TICKETS/asked"; : > "$HC_TICKETS/$tty"
fi
[ "$1" = -v ] && exit 0
exec "$HC_SUDO_NEXT" "$@"
'''

with tempfile.TemporaryDirectory(prefix="hc-once-") as t:
    d = Path(t)
    (d / "bin").mkdir(), (d / "tickets").mkdir(), (d / "run").mkdir()
    (d / "bin/sudo").write_text(SUDO)
    (d / "bin/sudo").chmod(stat.S_IRWXU)
    from shutil import which
    os.environ.update(HC_SUDO_NEXT=which("sudo") or "/usr/bin/sudo", HC_TICKETS=str(d / "tickets"),
                      PATH=f"{d}/bin:{os.environ['PATH']}")
    job.make_askpass = lambda rt: "/bin/false"
    term = job.Terminal()
    with open(term.path) as tty:
        r = subprocess.run(job.in_terminal(Path(sys.argv[1]), sys.argv[2:]), stdin=tty,
                           env=job._base_env(d / "run"), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    term.close()
    asked = d / "tickets/asked"
    print(f"exit {r.returncode}, asked {len(asked.read_text().split()) if asked.exists() else 0}")
