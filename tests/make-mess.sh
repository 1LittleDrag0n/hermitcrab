#!/usr/bin/env bash
# Adds what real, lived-in home folders have and tidy test folders don't.
#   make-mess.sh HOME      (as root it adds files that belong to someone else)
set -uo pipefail
H="$1"; cd "$H" || exit 1
w() { mkdir -p "$(dirname "$1")"; printf '%s\n' "${2:-content}" > "$1"; }

# read-only folders: Go's module cache, some app stores. rm -rf fails on these.
w .local/share/goapp/mod/pkg@v1/file.go; chmod 444 .local/share/goapp/mod/pkg@v1/file.go; chmod 555 .local/share/goapp/mod/pkg@v1 .local/share/goapp/mod
# names
d=.config/names; mkdir -p "$d"
for n in ' leading' 'trailing ' '-rf' '--help' 'back\slash' "quo'te\"s" 'per%20cent' '*star*' '[b]racket' '$HOME' '`id`' 'a:b' $'tab\there' $'new\nline' $'bad\xff\xfebytes' '🦀 日本語' "$(printf 'n%.0s' {1..250})"; do
    printf 'x\n' > "$d/$n"; done
mkdir -p "$d/dir with [x] * and \$" && w "$d/dir with [x] * and \$/f"
# links: in circles, into nowhere, to another drive, a linked settings folder
ln -s loop2 .config/loop1; ln -s loop1 .config/loop2; ln -s . .config/names/self
ln -s /run/media/nobody/gone .local/share/OldDrive
mkdir -p dotfiles/myeditor; w dotfiles/myeditor/rc; ln -s ../dotfiles/myeditor .config/myeditor
# not ordinary files
mkfifo .config/names/fifo; truncate -s 3G .local/share/sparse.img
w .config/hard/one; ln .config/hard/one .config/hard/two
# thousands of small files, a deep tree
python3 - <<'PY'
import os
for i in range(6000):
    d=f".local/share/many/{i%60}"; os.makedirs(d,exist_ok=True); open(f"{d}/{i}","w").write(str(i))
p=".local/share/deep/"+"/".join(["level%02d"%i for i in range(60)]); os.makedirs(p); open(p+"/end","w").write("x")
PY
# a GnuPG setup from years ago: unknown options, no loopback
mkdir -p -m 700 .gnupg; printf 'keyserver-options no-such-option\nthis-option-is-gone\n' > .gnupg/gpg.conf
printf 'no-allow-loopback-pinentry\npinentry-program /usr/bin/gone\n' > .gnupg/gpg-agent.conf
# settings files that are empty, huge lines, or not what they claim
: > .config/kwinrulesrc; printf 'not an ini \xff\xfe\n' > .config/kxkbrc; mkdir -p .config/spectaclerc
w .local/share/applications/broken.desktop "Exec"; ln -s /gone.desktop .local/share/applications/gone.desktop
w .config/shelly/config.json '{ broken'; w .config/shelly/appimage-metadata-v2.db 'not json "path":"/gone.AppImage"'
if [ "$(id -u)" = 0 ]; then
    w .config/rootapp/secret; w .config/mixed/mine; w .config/mixed/theirs; w .local/share/containers/storage/overlay/x/diff/f
    chown -R 100100:100100 .local/share/containers/storage/overlay/x; chmod 700 .local/share/containers/storage/overlay/x
fi
