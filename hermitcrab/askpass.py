"""SUDO_ASKPASS helper: shows a password dialog and prints the answer.

sudo runs this whenever a backend script needs root and there is no
terminal. The password goes to sudo's stdin and nowhere else.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path


def main(argv: list[str]) -> int:
    from PySide6.QtWidgets import QApplication, QInputDialog, QLineEdit

    from .ui import theme

    # sudo calls this again after a wrong password
    state = Path(os.environ.get("KP_SUDO") or "/nonexistent")
    tried = state / "tried"
    if (state / "ok").exists():
        text = "sudo on this PC is set up to ask for the password every time."
    elif tried.exists():
        text = "That password didn't work. Please try again."
    else:
        text = ("HermitCrab needs your password for the parts that belong to the system\n"
                "(Wi-Fi, login screen, packages). You are asked once for the whole run.")
    try:
        tried.touch()
    except OSError:
        pass

    app = QApplication.instance() or QApplication(sys.argv[:1])
    theme.apply(app)
    prompt = " ".join(argv).strip() or "Password:"
    answer, ok = QInputDialog.getText(
        None, "HermitCrab — administrator access",
        text + "\n\n" + prompt,
        QLineEdit.Password)
    if not ok:
        return 1
    sys.stdout.write(answer + "\n")
    sys.stdout.flush()
    return 0
