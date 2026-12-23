"""System tweaks viewer. Shows changes; has no way to apply them."""

from __future__ import annotations

import html
from pathlib import Path

from PySide6.QtCore import Qt, QUrl
from PySide6.QtGui import QColor, QDesktopServices, QFontDatabase, QGuiApplication, QIcon, QTextCharFormat, QTextCursor
from PySide6.QtWidgets import (QDialog, QHBoxLayout, QHeaderView, QLabel, QLineEdit,
                               QPlainTextEdit, QPushButton, QSplitter, QTreeWidget,
                               QTreeWidgetItem, QVBoxLayout, QWidget)

from .. import hcsystem
from ..hcsystem import Tweak

HERE = {"same": ("Already the same", "#2e8b57"), "different": ("Different", "#c08a00"),
        "missing": ("Not on this PC", "#3b7dd8")}


class TweaksDialog(QDialog):
    """folder=None: what this PC has now. folder=…: a report from another PC."""

    def __init__(self, tweaks: list[Tweak], folder: str | None = None, parent=None):
        super().__init__(parent)
        self.tweaks, self.folder = tweaks, folder
        self.setWindowTitle("System tweaks from the old PC" if folder else "System tweaks on this PC")
        self.resize(1080, 660)
        lay = QVBoxLayout(self)

        intro = QLabel(
            "<b>Nothing here was applied.</b> These are the system settings that were different on "
            "the old PC. Pick one to see the change. If you want it here too, copy the command "
            "and run it yourself." if folder else
            "System settings on this PC that differ from a fresh install: changed by you, by the "
            "installer, or by a tool. The backup writes them down. A restore only shows them.")
        intro.setWordWrap(True)
        lay.addWidget(intro)

        split = QSplitter(Qt.Horizontal)
        self.tree = QTreeWidget()
        self.tree.setHeaderLabels(["Change", "On this PC" if folder else "What"])
        self.tree.setAlternatingRowColors(True)
        self.tree.setTextElideMode(Qt.ElideLeft)      # the end of a path matters most
        self.tree.setIndentation(14)
        self.tree.header().setStretchLastSection(False)
        self.tree.header().setSectionResizeMode(0, QHeaderView.Stretch)
        self.tree.header().setSectionResizeMode(1, QHeaderView.ResizeToContents)
        self.tree.currentItemChanged.connect(lambda cur, _old: self._show(cur))
        split.addWidget(self.tree)

        right = QWidget()
        rl = QVBoxLayout(right)
        rl.setContentsMargins(0, 0, 0, 0)
        self.head = QLabel("")
        self.head.setWordWrap(True)
        self.head.setTextInteractionFlags(Qt.TextSelectableByMouse)
        rl.addWidget(self.head)
        self.text = QPlainTextEdit()
        self.text.setReadOnly(True)
        self.text.setFont(QFontDatabase.systemFont(QFontDatabase.FixedFont))
        self.text.setLineWrapMode(QPlainTextEdit.NoWrap)
        rl.addWidget(self.text, 1)
        self.cmd_label = QLabel("To add it yourself:")
        rl.addWidget(self.cmd_label)
        row = QHBoxLayout()
        self.cmd = QLineEdit()
        self.cmd.setReadOnly(True)
        self.cmd.setFont(QFontDatabase.systemFont(QFontDatabase.FixedFont))
        self.btn_cmd = QPushButton(QIcon.fromTheme("edit-copy"), "Copy command")
        self.btn_cmd.clicked.connect(lambda: self._copy(self.cmd.text(), self.btn_cmd))
        row.addWidget(self.cmd, 1)
        row.addWidget(self.btn_cmd)
        rl.addLayout(row)
        self.after = QLabel("")
        self.after.setWordWrap(True)
        self.after.setTextInteractionFlags(Qt.TextSelectableByMouse)
        rl.addWidget(self.after)
        split.addWidget(right)
        split.setSizes([540, 520])
        lay.addWidget(split, 1)

        bottom = QHBoxLayout()
        self.btn_text = QPushButton(QIcon.fromTheme("edit-copy"), "Copy text")
        self.btn_text.clicked.connect(lambda: self._copy(self.text.toPlainText(), self.btn_text))
        bottom.addWidget(self.btn_text)
        if folder:
            b = QPushButton(QIcon.fromTheme("folder-open"), "Open report folder")
            b.clicked.connect(lambda: QDesktopServices.openUrl(QUrl.fromLocalFile(str(folder))))
            bottom.addWidget(b)
            where = QLabel(f"Saved in {html.escape(str(folder).replace(str(Path.home()), '~', 1))}")
            bottom.addWidget(where)
        bottom.addStretch()
        close = QPushButton("Close")
        close.setDefault(True)
        close.clicked.connect(self.accept)
        bottom.addWidget(close)
        lay.addLayout(bottom)

        self._fill()

    def _fill(self) -> None:
        first = None
        groups: dict[str, QTreeWidgetItem] = {}
        for t in self.tweaks:
            g = groups.get(t.category)
            if g is None:
                g = groups[t.category] = QTreeWidgetItem(self.tree, [t.category])
                f = g.font(0)
                f.setBold(True)
                g.setFont(0, f)
                g.setFirstColumnSpanned(True)
                g.setExpanded(True)
            it = QTreeWidgetItem(g, [t.label, t.what if not self.folder else ""])
            it.setData(0, Qt.UserRole, t)
            it.setToolTip(0, t.label)
            if self.folder and t.here in HERE:
                words, colour = HERE[t.here]
                it.setText(1, words)
                it.setForeground(1, QColor(colour))
            first = first or it
        if first:
            self.tree.setCurrentItem(first)

    def _show(self, item: QTreeWidgetItem | None) -> None:
        t = item.data(0, Qt.UserRole) if item else None
        for w in (self.cmd_label, self.cmd, self.btn_cmd, self.after):
            w.hide()
        if t is None:
            self.head.setText(f"<b>{html.escape(item.text(0))}</b>" if item else "")
            self.text.clear()
            return
        sub = t.what
        if t.category in hcsystem.HARDWARE and self.folder:
            sub += (". " if sub else "") + ("Made for the old PC's hardware, so check that it fits "
                                             "this one first.")
        self.head.setText(f"<b>{html.escape(t.label)}</b>" + (f"<br>{html.escape(sub)}" if sub else ""))
        self.text.setPlainText(hcsystem.change_text(t, self.folder))
        self._colour_diff()
        if self.folder:
            cmd = hcsystem.add_command(t, self.folder)
            if cmd and t.here != "same":
                self.cmd.setText(cmd)
                self.cmd.setCursorPosition(0)
                self.cmd_label.setText("To add it yourself, open the file and put in only the "
                                       "lines you need:" if hcsystem.edit_only(t) else
                                       "To add it yourself:")
                for w in (self.cmd_label, self.cmd, self.btn_cmd):
                    w.show()
                if t.category in hcsystem.AFTER:
                    self.after.setText(f"Then run <code>{hcsystem.AFTER[t.category]}</code> "
                                       "and reboot.")
                    self.after.show()

    def _colour_diff(self) -> None:
        if not self.text.toPlainText().startswith("What changed"):
            return
        block = self.text.document().begin()
        while block.isValid():
            colour = {"+": "#2e8b57", "-": "#c0392b"}.get(block.text()[:1])
            if colour:
                cur = QTextCursor(block)
                cur.select(QTextCursor.LineUnderCursor)
                fmt = QTextCharFormat()
                fmt.setForeground(QColor(colour))
                cur.mergeCharFormat(fmt)
            block = block.next()

    @staticmethod
    def _copy(text: str, button: QPushButton) -> None:
        QGuiApplication.clipboard().setText(text)
        button.setText("Copied")
