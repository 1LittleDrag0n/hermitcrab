#!/usr/bin/env bash
# Builds a home folder with a bit of everything HermitCrab claims to carry.
#   make-home.sh HOME
set -euo pipefail
H="$1"; mkdir -p "$H"; cd "$H"
w() { mkdir -p "$(dirname "$1")"; printf '%s\n' "${2:-content of $1}" > "$1"; }

# Plasma
for f in plasmarc kwinrc kdeglobals kcminputrc kglobalshortcutsrc dolphinrc konsolerc kwalletrc mimeapps.list; do w ".config/$f" "[General]
key=$f"; done
w .config/plasma-org.kde.plasma.desktop-appletsrc "[Containments][1][Wallpaper][org.kde.image][General]
Image=file://$H/Downloads/my wall.png"
w "Downloads/my wall.png"
w .config/autostart/tool.desktop "[Desktop Entry]
Exec=$H/.local/bin/tool.sh"
w .config/kdeconnect/privateKey.pem "device identity"
w .local/share/kwalletd/kdewallet.kwl "wallet"; w .local/share/kwalletd/kdewallet.salt "salt"
w .local/share/konsole/My.profile; w .local/share/kxmlgui5/dolphin/dolphinui.rc
# themes, icons (with the symlinks real icon themes are full of), fonts, widgets
w .local/share/plasma/look-and-feel/mylnf/metadata.json '{}'
w .local/share/plasma/desktoptheme/mydt/metadata.json '{}'
w .local/share/plasma/plasmoids/org.my.widget/metadata.json '{}'
w .local/share/plasma/plasmoids/org.my.widget/contents/ui/main.qml "import QtQuick"
w .local/share/plasma/shells/myshell/metadata.json '{}'
w .local/share/color-schemes/My.colors; w .local/share/aurorae/themes/myaur/a.svg
w .local/share/icons/MyIcons/index.theme; w .local/share/icons/MyIcons/apps/real.svg
ln -s real.svg .local/share/icons/MyIcons/apps/link.svg
w .icons/MyCursor/cursors/left_ptr; w .themes/MyGtk/gtk-3.0/gtk.css; w .local/share/themes/Other/index.theme
w .config/gtk-3.0/settings.ini; w .gtkrc-2.0; w .local/share/fonts/My.ttf; w .fonts/Old.ttf
w Pictures/Wallpapers/one.png; w .local/share/wallpapers/set/contents/images/1.png
# shell, scripts, plain dotfiles nobody has a rule for
w .bashrc "export EDITOR=nano"; w .zshrc; w .gitconfig; w .p10k.zsh; w .nanorc; w .npmrc
w .local/bin/tool.sh "#!/bin/sh"; chmod 755 .local/bin/tool.sh
# apps: odd names, symlinks, empty folders, executables, a socket, a private file
w ".config/My App (beta)/set[1].conf"; w ".config/My App (beta)/set1.conf"; w ".config/My App (beta)/täst ünï.txt"
w .config/myapp/conf "path=$H/data"; w .config/myapp/Cache/big; mkdir -p .config/myapp/empty-folder
ln -s /etc/hostname .config/myapp/abs-link; ln -s missing .config/myapp/broken-link
w .config/myapp/private; chmod 600 .config/myapp/private
python3 - <<'PY'
import socket; s = socket.socket(socket.AF_UNIX); s.bind(".config/myapp/sock")
PY
w .local/share/myapp/data.db; w .local/state/myapp/state; w .dotapp/conf; w .pki/nssdb/cert9.db
w .local/share/applications/mine.desktop "[Desktop Entry]
Name=Mine
Exec=$H/.local/bin/tool.sh"
w .config/systemd/user/my.service; w .config/environment.d/my.conf "A=1"; w .config/user-dirs.dirs 'XDG_MUSIC_DIR="$HOME/Tunes"'
# browsers
w .mozilla/firefox/profiles.ini "[Profile0]
Path=ab.default"; w .mozilla/firefox/ab.default/prefs.js; w .mozilla/firefox/ab.default/places.sqlite; w .mozilla/firefox/ab.default/logins.json
w .librewolf/profiles.ini "[Profile0]
Path=cd.default"; w .librewolf/cd.default/prefs.js
w ".config/BraveSoftware/Brave-Browser/Local State"; w .config/BraveSoftware/Brave-Browser/Default/Bookmarks
# keys
w .ssh/id_test "private"; w .ssh/config "Host x"; chmod 700 .ssh; chmod 600 .ssh/*
w Documents/thesis.odt; w Projects/code/main.c
