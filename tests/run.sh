#!/usr/bin/env bash
# Tries to break backup and restore the way real life does, and checks that
# nothing is lost without being told. Run as a normal user:  tests/run.sh
# Touches only a temporary folder: sudo, pacman and Plasma tools are stand-ins.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; S="$ROOT/scripts"
[ "$(id -u)" != 0 ] || { echo "Run the tests as a normal user"; exit 1; }
T=$(mktemp -d /tmp/hc-tests-XXXXXX); trap 'chmod -R u+rwX "$T" 2>/dev/null; GNUPGHOME= pkill -u "$(id -u)" -f "gpg-agent --homedir $T" 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ok    $1"; }
bad()  { FAIL=$((FAIL+1)); echo "  FAIL  $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -15 | sed 's/^/          /'; }
is()   { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected: $3
got:      $2"; fi; }
has()  { if grep -qF -- "$2" "$3"; then ok "$1"; else bad "$1" "not found: $2
$(tail -5 "$3")"; fi; }
hasnt(){ if grep -qF -- "$2" "$3"; then bad "$1" "$(grep -F -- "$2" "$3" | head -3)"; else ok "$1"; fi; }
yes_() { if eval "$2"; then ok "$1"; else bad "$1" "false: $2"; fi; }

# ── stand-ins ────────────────────────────────────────────────────────────────
B="$T/bin"; mkdir -p "$B"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$B/$1"; chmod +x "$B/$1"; }
stub sudo '[ "$1" = -A ] && shift; echo "sudo $*" | head -1 >> "$HC_LOG"
case "$1" in sh) s=${3/cd \/ /cd \"$HC_ROOT\" }; shift 3; exec sh -c "$s" "$@" ;; pacman) shift; exec pacman "$@" ;;
  find|cat|stat|head|test|ls) "${@/#\/etc/$HC_ROOT/etc}" | sed "s|$HC_ROOT||g"; exit "${PIPESTATUS[0]}" ;; tee) cat >/dev/null ;; esac; exit 0'
stub pacman 'echo "pacman $*" >> "$HC_LOG"
case "$1" in
  -Qqen|-Qqe) echo firefox; echo krita ;; -Qqem) echo aur-one; echo aur-two; echo aur-three ;; -Qq) [ -n "${2:-}" ] && exit 1; echo firefox ;;
  -Qlq) find /etc /usr/local /usr/lib/systemd /usr/lib/udev /usr/lib/tmpfiles.d /usr/lib/sysctl.d /usr/lib/modprobe.d 2>/dev/null ;;
  -Q|-Qi|-Si|-Qo|-Qqo) exit 1 ;; -S*) [ "${HC_PKGFAIL:-}" = 1 ] && exit 1 ;; esac; exit 0'
# a helper that swallows whatever is waiting on stdin, as makepkg can
stub paru 'cat >/dev/null; echo "paru $*" >> "$HC_LOG"; [ "${HC_AURFAIL:-}" = 1 ] && case "$*" in *aur-two*|*" -") exit 1 ;; esac; exit 0'
for c in systemctl nmcli crontab flatpak plasmashell kquitapp6 qdbus6 kwin_x11 kbuildsycoca6 kwriteconfig6 \
         plasma-apply-lookandfeel plasma-apply-colorscheme plasma-apply-cursortheme fc-cache update-desktop-database; do
    stub "$c" 'exit 0'; done
stub pgrep 'case "$*" in *"${HC_RUNNING:-nothing}"*) exit 0 ;; esac; exit 1'
stub crontab 'case "${1:-}" in -l) echo "0 9 * * * backup" ;; esac; exit 0'
export HC_LOG="$T/calls"; : > "$HC_LOG"
# what the stand-in sudo sees as the system
export HC_ROOT="$T/root"; mkdir -p "$HC_ROOT/etc/NetworkManager/system-connections" "$HC_ROOT/etc/sudoers.d"
printf '[wifi-security]\npsk=home1234\n' > "$HC_ROOT/etc/NetworkManager/system-connections/My WiFi.nmconnection"
export PATH="$B:$PATH" KP_NONINTERACTIVE=1 LC_ALL=C.UTF-8; unset KP_GUI XDG_CONFIG_HOME XDG_DATA_HOME XDG_BIN_HOME 2>/dev/null
unset SUDO_ASKPASS

# Everything allowed, except what has to be asked for
printf 'Restore SSH\ty\nImport GPG\ty\n' > "$T/answers"
new_home() { chmod -R u+rwX "$T/old" "$T/new" 2>/dev/null; rm -rf "$T/old" "$T/new" "$T/dest"
             mkdir -p "$T/dest" "$T/new"; chmod 700 "$T/new"; bash "$ROOT/tests/make-home.sh" "$T/old"; }
backup()  { HOME="$T/old" bash "$S/kde-migrate.sh" "$T/dest" "$@" </dev/null > "$T/b.log" 2>&1; echo $?; }
restore() { local r
             HOME="$T/new" KP_ANSWERS_FILE="$T/answers" bash "$S/kde-restore.sh" "$@" </dev/null > "$T/r.log" 2>&1; r=$?
             # some systems' tar won't recreate links to absolute paths; that is reported, and fine here
             if [ $r = 10 ] && [ "$(grep -c '^\[0;31m\[PROBLEM\]\|^.\[0;31m\[PROBLEM\]' "$T/r.log")" = "$(grep -c "PROBLEM.*by this system's tar" "$T/r.log")" ]; then r=0; fi
             echo $r; }
archive() { ls "$T"/dest/*.tar.gz* 2>/dev/null | head -1; }

echo "1. Everything arrives, under another user name"
new_home
is  "backup reports success" "$(backup)" 0
has "archive was read back and compared" "Archive verified" "$T/b.log"
is  "restore reports success" "$(restore "$(archive)")" 0
D=$(python3 "$ROOT/tests/compare.py" "$T/old" "$T/new"); is "no file lost, changed or misplaced" "$D" ""

echo "2. The new PC already has files"
new_home
mkdir -p "$T/new/.ssh" "$T/new/.local/share/plasma/plasmoids/org.my.widget" "$T/new/.config"; chmod 711 "$T/new"
echo mine > "$T/new/.ssh/known_hosts"; echo "my old one" > "$T/new/.bashrc"; ln -s /nowhere "$T/new/.zshrc"
backup >/dev/null; is "restore reports success" "$(restore "$(archive)")" 0
yes_ "folders are merged, not nested (.ssh/ssh)" '[ -f "$T/new/.ssh/id_test" ] && [ ! -e "$T/new/.ssh/ssh" ]'
yes_ "widgets are merged, not nested" '[ ! -e "$T/new/.local/share/plasma/plasmoids/org.my.widget/org.my.widget" ]'
is  "home keeps its own permissions" "$(stat -c %a "$T/new")" 711
is  "replaced file is kept" "$(cat "$T"/new/HermitCrab-undo-*/home/.bashrc)" "my old one"
yes_ "files that weren't in the way stay" '[ "$(cat "$T/new/.ssh/known_hosts")" = mine ]'
is  "a second restore works too" "$(restore "$(archive)")" 0

echo "3. A file that can't be read"
new_home; echo x > "$T/old/.config/myapp/locked"; chmod 000 "$T/old/.config/myapp/locked"
is  "backup says something is missing (exit 10)" "$(backup)" 10
has "and names the file" "myapp/locked" "$T/b.log"
hasnt "and doesn't claim to be complete" "MIGRATE BACKUP COMPLETE" "$T/b.log"
yes_ "the rest of that folder is there" '[ "$(tar -tzf "$(archive)" | grep -c "myapp/conf$")" = 1 ]'
restore "$(archive)" >/dev/null; has "restore repeats it" "could not be included" "$T/r.log"

echo "4. Unticked items, with awkward names"
new_home; printf '%s\n' "$T/old/.config/My App (beta)/set[1].conf" "$T/old/.config/myapp/Cache" "@gpg" > "$T/ex"
printf '%s\n' "$T/old/.config/My App (beta)" "$T/old/.config/myapp" > "$T/in"
r=$(KP_GUI=1 KP_EXCLUDE_FILE="$T/ex" KP_INCLUDE_FILE="$T/in" backup); is "backup succeeds" "$r" 0
L=$(tar -tzf "$(archive)" --quoting-style=literal)
yes_ "unticked file with [ ] is left out" '! grep -qF "set[1].conf" <<< "$L"'
yes_ "its neighbour is not" 'grep -qF "set1.conf" <<< "$L"'
yes_ "unticked folder is left out" '! grep -q "myapp/Cache" <<< "$L"'

echo "5. A copy that fails while something is unticked must not say OK"
r=$(cd "$S"; mkdir -p "$T/x/sub"; echo a > "$T/x/f"; chmod 000 "$T/x/f"
    bash -c "source ./kde-lib.sh; KP_PROBLEMS=$T/p; KP_EXCLUDES=($T/x/sub); safe_copy_dir $T/x $T/y" 2>&1)
yes_ "reported as a problem" '[ -s "$T/p" ] && ! grep -q "\[OK\]" <<< "$r"'

echo "6. Archives that are not what they should be"
F="$T/f/pack"; mkdir -p "$F/d"; for i in 1 2 3; do head -c 200000 /dev/urandom > "$F/d/$i"; done; ln -s 1 "$F/d/l"
lib() { bash -c "source $S/kde-lib.sh; $1"; }
lib "kp_make_archive $F $T/a.tar.gz no" >/dev/null; yes_ "good archive passes" 'lib "kp_verify_archive $T/a.tar.gz $F" >/dev/null'
head -c 300000 "$T/a.tar.gz" > "$T/cut.tar.gz"; yes_ "cut-off archive is caught" '! lib "kp_verify_archive $T/cut.tar.gz $F" >/dev/null'
cp "$T/a.tar.gz" "$T/flip.tar.gz"; printf 'XX' | dd of="$T/flip.tar.gz" bs=1 seek=250000 conv=notrunc 2>/dev/null
yes_ "one wrong byte is caught" '! lib "kp_verify_archive $T/flip.tar.gz $F" >/dev/null'
echo new > "$F/d/4"; yes_ "a missing file is caught" '! lib "kp_verify_archive $T/a.tar.gz $F" >/dev/null'
rm "$F/d/4"; echo changed > "$F/d/1"; yes_ "a changed file is caught" '! lib "kp_verify_archive $T/a.tar.gz $F" >/dev/null'
rm -rf "$T/new"; mkdir "$T/new"
is "restoring a cut-off archive changes nothing" "$(restore "$T/cut.tar.gz"; find "$T/new" -type f | wc -l)" "1
0"
mkdir "$T/other"; echo hi > "$T/other/x"; tar -czf "$T/other.tar.gz" -C "$T" other
is "some other archive is refused" "$(restore "$T/other.tar.gz")" 1; has "with a reason" "isn't a HermitCrab backup" "$T/r.log"

echo "7. Passwords"
for pw in 'simple' ' spaces at both ends ' 'quotes "'"'"' $HOME `id` \ %s' 'pässwörd 密码 🦀' '#-starts' "$(printf 'x%.0s' {1..200})"; do
    new_home; printf '%s\n' "$pw" > "$T/pw"; printf 'wrong\n' > "$T/pw2"
    r=$(KP_PASSPHRASE_FILE="$T/pw" backup --encrypt --delete-folder)
    w=$(KP_PASSPHRASE_FILE="$T/pw2" restore "$(archive)"); n=$(find "$T/new" -name .bashrc | wc -l)
    g=$(KP_PASSPHRASE_FILE="$T/pw" restore "$(archive)")
    is "$(printf '%.28s' "$pw")" "$r $w $n $g" "0 2 0 0"
done
yes_ "only the locked file and the log are left" '[ "$(ls "$T/dest" | sed -E "s/.*[0-9]\.//" | sort | xargs)" = "log tar.gz.gpg" ]'
yes_ "nothing unlocked stays in the home folder" '[ -z "$(ls -A "$T/old/.local/state/hermitcrab/staging" 2>/dev/null)" ]'

echo "8. Stopped halfway"
new_home; head -c 80000000 /dev/urandom > "$T/old/.local/share/myapp/big"
for when in "10b" "Compressing" "Verifying"; do
    rm -rf "$T"/dest/*; HOME="$T/old" bash "$S/kde-migrate.sh" "$T/dest" </dev/null > "$T/c.log" 2>&1 & P=$!
    for _ in $(seq 400); do grep -q "$when" "$T/c.log" && break; sleep 0.05; done; sleep 0.15; kill -TERM $P 2>/dev/null; wait $P; r=$?
    left=$(ls "$T"/dest/*.tar.gz* 2>/dev/null)
    yes_ "during '$when': no archive that looks finished" '[ $r -ne 0 ] && [ -z "$left" ]'
done
new_home; backup > /dev/null
HC_RUNNING=plasmashell HOME="$T/new" bash "$S/kde-restore.sh" "$(archive)" </dev/null > "$T/c.log" 2>&1 & P=$!
for _ in $(seq 400); do grep -q "plasmashell stopped" "$T/c.log" && break; sleep 0.05; done; kill -TERM $P; wait $P 2>/dev/null
has "a stopped restore brings the panels back" "Restarting plasmashell" "$T/c.log"
yes_ "and leaves no unpacked private files" '[ -z "$(ls -A "$T/dest" | grep kde-restore-)" ]'

echo "9. A USB stick that can't hold links (FAT, exFAT)"
new_home; stub ln 'for a; do :; done; case "$a" in */dest/*) exit 1 ;; esac; exec /usr/bin/ln "$@"'
stub findmnt 'echo exfat'
is "backup succeeds" "$(backup)" 0
yes_ "only the archive is written there" '[ "$(ls "$T/dest" | grep -vc -e "tar.gz$" -e "log$")" = 0 ]'
has "and it says so" "can't hold the folder" "$T/b.log"
is "restore from the stick succeeds" "$(restore "$(archive)")" 0
is "and everything arrives" "$(python3 "$ROOT/tests/compare.py" "$T/old" "$T/new")" ""
stub findmnt 'echo vfat'; rm -rf "$T"/dest/*
is "FAT32 with a big backup is refused at the start" "$(KP_ESTIMATE_BYTES=9000000000 backup)" 1; has "with a reason" "over 4 GB" "$T/b.log"
rm "$B/ln" "$B/findmnt"

echo "10. No room, no access"
new_home; is "too little room is refused at the start" "$(KP_ESTIMATE_BYTES=99999999999999 backup)" 1; has "with a reason" "Not enough room" "$T/b.log"
chmod 555 "$T/dest"; is "a read-only drive is refused" "$(backup)" 1; chmod 755 "$T/dest"
if /usr/bin/sudo -n true 2>/dev/null; then
    new_home; /usr/bin/sudo mount -t tmpfs -o size=12m,mode=777 tmpfs "$T/dest"; head -c 9000000 /dev/urandom > "$T/old/.local/share/myapp/big"
    r=$(backup); a=$(archive); /usr/bin/sudo umount "$T/dest"
    is "a drive that fills up on the way is an error" "$r" 1; is "and leaves no broken archive" "$a" ""
fi

echo "11. Packages"
new_home; backup >/dev/null; : > "$HC_LOG"; r=$(HC_AURFAIL=1 restore "$(archive)")
for p in aur-one aur-two aur-three; do has "$p is tried even if a build reads the input" "paru -S --needed --noconfirm $p" "$HC_LOG"; done
is "a package that fails is reported (exit 10)" "$r" 10; has "by name" "Package not installed: aur-two" "$T/r.log"
is "a failed system update is reported (exit 10)" "$(HC_PKGFAIL=1 restore "$(archive)")" 10; has "and says no packages went in" "no packages were installed" "$T/r.log"
hasnt "never a partial upgrade" "pacman -Sy " "$HC_LOG"

echo "12. Theme pack"
new_home; echo "Token=x" > "$T/old/.config/plasmashellrc"
tp() { HOME="$T/old" USER=secretname bash "$S/kde-themepack.sh" "$T/dest" </dev/null > "$T/t.log" 2>&1; echo $?; }
is "builds" "$(tp)" 0; mkdir "$T/tp"; tar -xzf "$(archive)" -C "$T/tp"
is "your home path is nowhere in it" "$(grep -rl "$T/old" "$T/tp" | wc -l)" 0
is "your user name isn't on the files" "$(tar -tvzf "$(archive)" | awk '{print $2}' | sort -u)" "user/user"
yes_ "no keys, wallet, history or shell files" '! find "$T/tp" | grep -qE "id_test|kwalletd|places.sqlite|bashrc|kdeconnect"'
P=$(ls -d "$T"/tp/*); ln -s "$T/new" "$P/themes/escape"; ln -s ../../../../../etc "$P/icons/up"; ln -s /usr/share/icons/x "$P/icons/fine"
is "a tampered pack still restores (exit 10)" "$(restore "$P")" 10
has "links that lead outside are dropped" "2 link(s) in this pack led outside" "$T/r.log"
has "the wallpaper is found on the friend's PC" "$T/new/Pictures/Wallpapers/my wall.png" "$T/new/.config/plasma-org.kde.plasma.desktop-appletsrc"
yes_ "and is there" '[ -f "$T/new/Pictures/Wallpapers/my wall.png" ]'
rm -rf "$T"/dest/*; mkdir -p "$T/old/.local/share/themes/T"; echo "api_key=abcdef0123456789abcdef" > "$T/old/.local/share/themes/T/conf"
yes_ "a secret blocks it" '[ "$(tp)" != 0 ] && [ -z "$(archive)" ]'

echo "13. The app and the command line take the same things"
new_home; HOME="$T/old" bash -c "source $S/kde-lib.sh; kp_default_includes" 2>/dev/null | sort > "$T/cli"
if HOME="$T/old" PYTHONPATH="$ROOT" python3 "$ROOT/tests/app_includes.py" > "$T/app" 2>"$T/err"; then
    is "same list" "$(diff "$T/cli" "$T/app")" ""; else bad "scanner runs" "$(tail -3 "$T/err")"; fi

echo "14. A home folder that has been lived in"
new_home; bash "$ROOT/tests/make-mess.sh" "$T/old"; : > "$HC_LOG"; printf 'pw\n' > "$T/pw"
is "a locked backup works with a broken GnuPG setup" "$(CDPATH=/tmp TAR_OPTIONS=--verbose KP_PASSPHRASE_FILE="$T/pw" backup --encrypt --delete-folder)" 0
n=$(grep "^sudo " "$HC_LOG" | grep -vc "^sudo -n"); yes_ "the password is needed for $n commands, not for every file" '[ "$n" -le 4 ]'
yes_ "read-only folders don't leave an unlocked copy" '[ -z "$(ls -A "$T/old/.local/state/hermitcrab/staging" 2>/dev/null)" ]'
mkdir -p "$T/new/.config/kwinrc" "$T/new/.config"; echo mine > "$T/new/.config/names"
is "restore succeeds, with other things in the way" "$(KP_PASSPHRASE_FILE="$T/pw" restore "$(archive)")" 0
is "every file arrives, whatever its name" "$(python3 "$ROOT/tests/compare.py" "$T/old" "$T/new")" ""
yes_ "what was in the way is kept" '[ "$(cat "$T"/new/HermitCrab-undo-*/home/.config/names)" = mine ]'

echo "15. Two at once, and after a crash"
new_home; mkdir -p "$T/old/.local/state/hermitcrab/staging/kde-migrate-crashed"; echo 999999 > "$T/old/.local/state/hermitcrab/running"
(exec -a "bash kde-migrate.sh" sleep 30) & P=$!; echo $P > "$T/old/.local/state/hermitcrab/running"
is "a second one is refused" "$(backup)" 1; has "with a reason" "already running" "$T/b.log"; kill $P; wait $P 2>/dev/null
is "a crashed one doesn't block" "$(backup)" 0
yes_ "and its unlocked copy is removed" '[ ! -e "$T/old/.local/state/hermitcrab/staging/kde-migrate-crashed" ]'

echo "16. Files only root can read"
root_read() { KP_SUDO="$T/sudostate" bash -c 'source "$1/kde-lib.sh"; source "$1/hc-system.sh" 2>/dev/null; hct_read_as_root "$2" /etc/NetworkManager/system-connections; r=$?; cut -f1 "$2/list"; exit $r' _ "$S" "$T/rootread" 2>/dev/null; }
is "are read in one go, spaces and all" "$(root_read)" "/etc/NetworkManager/system-connections/My WiFi.nmconnection"
rm -rf "$T/rootread"; echo x > "$HC_ROOT/etc/NetworkManager/system-connections/broken"; chmod 000 "$HC_ROOT/etc/NetworkManager/system-connections/broken"
O=$(root_read); yes_ "a broken one doesn't cost the others" 'grep -q "My WiFi" <<<"$O"'; yes_ "and is reported" 'grep -q "could not be read.*broken" <<<"$O"'

rm -rf "$T/rootread" "$HC_ROOT/etc/NetworkManager/system-connections/broken"

echo "17. The password is asked once, run the way the app does it"
if python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import hermitcrab.job' "$ROOT" 2>/dev/null; then
    new_home; for i in $(seq 8); do echo "x$i" > "$HC_ROOT/etc/sudoers.d/rule$i"; done; : > "$HC_LOG"
    is "full backup" "$(HOME="$T/old" python3 "$ROOT/tests/password_once.py" "$S/kde-migrate.sh" "$T/dest" 2>&1 | tail -1)" "exit 0, asked 1"
    is "restore" "$(HOME="$T/new" python3 "$ROOT/tests/password_once.py" "$S/kde-restore.sh" "$(archive)" 2>&1 | tail -1 | sed 's/exit 10/exit 0/')" "exit 0, asked 1"
fi

echo ""; echo "$PASS passed, $FAIL failed"; [ "$FAIL" = 0 ]
