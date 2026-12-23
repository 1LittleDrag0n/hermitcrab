#!/usr/bin/env bash
# =============================================================================
#  kde-lib.sh — shared helpers for kde-migrate.sh / kde-themepack.sh / kde-restore.sh
#  Sourced by the other scripts. Not meant to be run directly.
# =============================================================================

# Some launchers (app menus, systemd) start programs without $USER / $HOME;
# every script runs with `set -u`, so make sure they exist.
: "${USER:=$(id -un)}"; export USER
: "${HOME:=$(getent passwd "$USER" | cut -d: -f6)}"; export HOME

# Settings from someone's shell that change what cd, tar and grep do
unset CDPATH TAR_OPTIONS GREP_OPTIONS POSIXLY_CORRECT BASH_ENV GZIP 2>/dev/null
umask 022

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BLUE='\033[0;34m'; BOLD='\033[1m'; NC='\033[0m'

info()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERR]${NC}   $*"; }
skipmsg() { echo -e "${BLUE}[SKIP]${NC}  $*"; }

# problem "text" — something the user asked for did NOT happen. Kept in a file
# (loops run in subshells) and repeated at the end, so it can't scroll past.
KP_PROBLEMS="${KP_PROBLEMS:-}"
problem() {
    echo -e "${RED}[PROBLEM]${NC} $*"
    [ -n "$KP_PROBLEMS" ] && printf '%s\n' "$*" >> "$KP_PROBLEMS"
    return 0
}
kp_problem_count() { if [ -s "${KP_PROBLEMS:-}" ]; then wc -l < "$KP_PROBLEMS"; else echo 0; fi; }
kp_print_problems() {
    local n; n=$(kp_problem_count)
    [ "$n" -gt 0 ] || return 0
    echo ""
    echo -e "${BOLD}${RED}  $n problem(s) — these did not work:${NC}"
    sed 's/^/    • /' "$KP_PROBLEMS"
    if grep -q "Permission denied" "$KP_PROBLEMS"; then
        echo ""
        echo "    \"Permission denied\" means a file in your home doesn't belong to you, usually because"
        echo "    a program once ran as root. To take it back:  sudo chown -R $USER: 'the path above'"
    fi
}

# Send all output to the screen and a log. kp_end_log waits until the last
# line has really been written: without it the end of the output can get lost.
KP_TEE=""
# tee ignores a cancel: it ends when the script does. If it went first, the
# script would die on its next line of output, before it has cleaned up.
kp_start_log() { exec > >(trap '' TERM INT HUP; exec tee -a "$1") 2>&1; KP_TEE=$!; }
# First line of every clean-up: from here on nothing may interrupt it.
kp_no_interrupt() { trap '' PIPE TERM INT HUP; }
kp_end_log() {
    [ -n "$KP_TEE" ] || return 0
    local pipe fd i
    pipe=$(readlink "/proc/$$/fd/1")
    exec >&- 2>&-
    # Stopped in the middle of something, bash itself still holds copies of the
    # old output. tee only ends when the last one is closed.
    for fd in "/proc/$$/fd"/*; do
        fd="${fd##*/}"
        [ "$fd" -gt 2 ] 2>/dev/null && case "$(readlink "/proc/$$/fd/$fd")" in
            "$pipe"|pipe:*) eval "exec $fd>&-" ;;
        esac
    done
    for i in $(seq 50); do kill -0 "$KP_TEE" 2>/dev/null || break; sleep 0.1; done
    kill "$KP_TEE" 2>/dev/null
    KP_TEE=""
}

header()  { echo -e "\n${BOLD}${GREEN}══ $* ══${NC}"; }

ask() {
    # Answers can come from three places, in this order:
    #   1. KP_ANSWERS_FILE — lines of "<regex>\t<y|n>", matched against the prompt
    #   2. KP_NONINTERACTIVE=1 — take the prompt's default
    #   3. the keyboard
    # 1 and 2 are how the HermitCrab GUI drives these scripts without a terminal.
    local prompt="$1" default="${2:-y}" yn="" pat ans
    if [ -n "${KP_ANSWERS_FILE:-}" ] && [ -f "$KP_ANSWERS_FILE" ]; then
        while IFS=$'\t' read -r pat ans; do
            [ -z "$pat" ] && continue
            if [[ "$prompt" =~ $pat ]]; then yn="$ans"; break; fi
        done < "$KP_ANSWERS_FILE"
    fi
    [ -z "$yn" ] && [ "${KP_NONINTERACTIVE:-0}" = "1" ] && yn="$default"
    if [ -n "$yn" ]; then
        echo -e "${YELLOW}?${NC} $prompt → $yn"
        [[ "${yn,,}" == "y" ]]
        return
    fi
    [[ "$default" == "y" ]] && prompt="$prompt [Y/n]: " || prompt="$prompt [y/N]: "
    read -rp "$(echo -e "${YELLOW}?${NC} $prompt")" yn
    yn="${yn:-$default}"
    [[ "${yn,,}" == "y" ]]
}

# ── GUI integration (HermitCrab) ──────────────────────────────────────────────
# KP_EXCLUDE_FILE   absolute paths (one per line) that must not be copied.
#                   A path excludes itself and everything under it. Virtual
#                   entries start with "@" (e.g. @gpg, @crontab).
# KP_EXCLUDE_PKGS   package names (one per line) dropped from package lists.
# KP_INCLUDE_FILE   extra absolute paths under $HOME to capture (app data).
# KP_GUI=1          set by the GUI; skips the built-in app-config list because
#                   the GUI passes every app folder explicitly instead.
# SUDO_ASKPASS      when set, sudo uses it — a password dialog instead of a tty.

# ── Administrator rights: asked once per run ──────────────────────────────────
# The first sudo asks for the password. After that the permission is kept
# alive, and saying no (or closing the dialog) counts for the whole run.
# The state is a folder, because loops and pipes run in subshells.
KP_SUDO="${KP_SUDO:-${XDG_RUNTIME_DIR:-/tmp}/hermitcrab-sudo-$$}"      # $$ is the same in subshells
export KP_SUDO
kp_sudo_real() { if [ -n "${SUDO_ASKPASS:-}" ]; then command sudo -A "$@"; else command sudo "$@"; fi; }
kp_sudo_start() {        # kp_sudo_start "what it is for"
    [ -e "$KP_SUDO/ok" ] && return 0
    [ -e "$KP_SUDO/denied" ] && return 1
    mkdir -p -m 700 "$KP_SUDO"
    [ -n "${1:-}" ] && info "Your password is needed once: $1"
    if ! kp_sudo_real -v; then
        : > "$KP_SUDO/denied"
        problem "No administrator password was given, so steps that need it were skipped"
        return 1
    fi
    : > "$KP_SUDO/ok"
    # sudo forgets after a few minutes, and a big copy takes longer
    (   while [ -e "$KP_SUDO/ok" ] && kill -0 $$ 2>/dev/null; do
            command sudo -n -v 2>/dev/null
            for _ in $(seq 40); do [ -e "$KP_SUDO/ok" ] || exit 0; sleep 1; done
        done ) </dev/null >/dev/null 2>&1 &
}
sudo() { kp_sudo_start || return 1; kp_sudo_real "$@"; }
kp_sudo_end() { rm -rf "${KP_SUDO:?}"; }

KP_EXCLUDES=()
declare -A KP_COPIED=()     # excluded only because another section copied it
if [ -n "${KP_EXCLUDE_FILE:-}" ] && [ -f "$KP_EXCLUDE_FILE" ]; then
    while IFS= read -r _kp_line || [ -n "$_kp_line" ]; do
        [ -n "$_kp_line" ] && KP_EXCLUDES+=("${_kp_line%/}")
    done < "$KP_EXCLUDE_FILE"
fi

# is_excluded <path> — true if the path or one of its parents is excluded
is_excluded() {
    local p="${1%/}" e
    [ ${#KP_EXCLUDES[@]} -eq 0 ] && return 1
    for e in "${KP_EXCLUDES[@]}"; do
        [ "$p" = "$e" ] && return 0
        case "$p" in "$e"/*) return 0 ;; esac
    done
    return 1
}

# Excluded entries that live INSIDE <src>, printed relative to it
_kp_excluded_children() {
    local src="${1%/}" e
    [ ${#KP_EXCLUDES[@]} -eq 0 ] && return 0
    for e in "${KP_EXCLUDES[@]}"; do
        case "$e" in "$src"/*) printf '%s\n' "${e#"$src"/}" ;; esac
    done
}

_kp_short() { local p="$1"; echo "${p/#$HOME/\~}"; }

# _kp_copy LABEL COMMAND… — run a copy and look at how it ended.
# Any file that could not be copied becomes a problem with its name. Files that
# a running program deleted in the meantime are fine.
_kp_copy() {
    local label="$1" errf rc n; shift
    errf=$(mktemp)
    LC_ALL=C "$@" 2>"$errf"; rc=$?
    if [ $rc -ne 0 ]; then
        grep -vE "cannot (stat|open) .*: No such file or directory|file has vanished|^rsync (error|warning): some files" \
            "$errf" > "$errf.real"
        # a non-zero exit without any message is still a failure
        if [ -s "$errf.real" ] || [ ! -s "$errf" ]; then
            n=$(grep -c . "$errf.real")
            head -5 "$errf.real" | sed 's/^/      /'
            [ "$n" -gt 5 ] && echo "      … and $(( n - 5 )) more"
            problem "$label: $(head -1 "$errf.real" | sed -E "s/^(cp|rsync|tar): //; s:/\./:/:g" | cut -c1-200)$([ "$n" -gt 1 ] && echo " (+$(( n - 1 )) more)")"
            rm -f "$errf" "$errf.real"
            return 4
        fi
    fi
    rm -f "$errf" "$errf.real"
    return 0
}

# rsync reads * ? [ in an exclude as wildcards. Only then is \ an escape.
_kp_rsync_exclude() {
    case "$1" in
        *[\*\?\[]*) printf -- '--exclude=/%s\n' "$(printf '%s' "$1" | sed 's/[][*?\\]/\\&/g')" ;;
        *)          printf -- '--exclude=/%s\n' "$1" ;;
    esac
}

# Only one HermitCrab job per user: two would write into each other's files.
# (A pid, not flock: plasmashell, started by a restore, would inherit the lock.)
KP_LOCK="$HOME/.local/state/hermitcrab/running"
kp_only_one() {
    local pid
    mkdir -p "$(dirname "$KP_LOCK")"
    for _ in 1 2; do
        if (set -o noclobber; echo $$ > "$KP_LOCK") 2>/dev/null; then return 0; fi
        pid=$(cat "$KP_LOCK" 2>/dev/null)
        [ -n "$pid" ] || { sleep 0.3; pid=$(cat "$KP_LOCK" 2>/dev/null); }
        if [ -n "$pid" ] && tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "kde-\(migrate\|themepack\|restore\)"; then
            error "HermitCrab is already running a backup or restore (process $pid). Wait until it's done."
            return 1
        fi
        rm -f "$KP_LOCK"          # left by a run that was killed
    done
    return 1
}
kp_only_one_end() { [ "$(cat "$KP_LOCK" 2>/dev/null)" = "$$" ] && rm -f "$KP_LOCK"; return 0; }

# kp_mounts_in FOLDER — mount points below it (without touching them)
kp_mounts_in() {
    local m
    while read -r _ _ _ _ m _; do
        m=$(printf '%b' "$m")          # spaces are written as \040
        case "$m" in "$1"/*) printf '%s\n' "$m" ;; esac
    done < /proc/self/mountinfo
}

# _kp_tree SRC-FOLDER DST-FOLDER — merge SRC into DST, minus excluded entries.
# Excluded children are skipped DURING the copy (rsync) so an unticked 8 GB
# cache is never read, not copied and deleted afterwards.
_kp_tree() {
    local src="$1" dst="$2" r rc=0
    # A drive or network folder mounted somewhere inside isn't part of this
    # folder: it could be terabytes, or hang when the server is gone.
    while IFS= read -r r; do
        is_excluded "$r" && continue
        KP_EXCLUDES+=("$r")
        problem "$(_kp_short "$r") is a mounted drive or network folder, so it was not copied"
    done < <(kp_mounts_in "$src")
    local -a rel=() args=()
    while IFS= read -r r; do [ -n "$r" ] && rel+=("$r"); done < <(_kp_excluded_children "$src")
    mkdir -p "$dst" || { problem "$(_kp_short "$src"): could not create $dst"; return 4; }
    if [ ${#rel[@]} -eq 0 ]; then
        _kp_copy "$(_kp_short "$src")" cp -a "$src/." "$dst/"
        return
    fi
    if command -v rsync >/dev/null 2>&1; then
        for r in "${rel[@]}"; do args+=("$(_kp_rsync_exclude "$r")"); done
        _kp_copy "$(_kp_short "$src")" rsync -a "${args[@]}" "$src/" "$dst/"; rc=$?
    else
        _kp_copy "$(_kp_short "$src")" cp -a "$src/." "$dst/"; rc=$?
        for r in "${rel[@]}"; do rm -rf -- "${dst:?}/$r"; done
    fi
    for r in "${rel[@]}"; do
        [ -n "${KP_COPIED[$src/$r]:-}" ] || [ ! -e "$src/$r" ] || skipmsg "Excluded: $(_kp_short "$src/$r")"
    done
    return $rc
}

# kp_cp SRC DST — same meaning as `cp -a SRC DST`, but honours exclusions.
# Returns 0 copied, 1 nothing there, 3 excluded, 4 failed (already reported).
kp_cp() {
    local src="${1%/}" dst="${2%/}" target
    [ -e "$src" ] || [ -L "$src" ] || return 1
    if is_excluded "$src"; then
        # already copied by another section → nothing worth mentioning
        [ -n "${KP_COPIED[$src]:-}" ] || skipmsg "Excluded: $(_kp_short "$src")"
        return 3
    fi
    if [ -d "$dst" ]; then target="$dst/$(basename "$src")"; else target="$dst"; fi
    if [ -d "$src" ] && [ ! -L "$src" ]; then
        _kp_tree "$src" "$target"
    else
        _kp_copy "$(_kp_short "$src")" cp -a "$src" "$target"
    fi
}

# kp_cp_contents SRC DST — same meaning as `cp -a SRC/. DST/`
kp_cp_contents() {
    local src="${1%/}" dst="${2%/}"
    [ -d "$src" ] || return 1
    if is_excluded "$src"; then skipmsg "Excluded: $(_kp_short "$src")"; return 3; fi
    _kp_tree "$src" "$dst"
}

# filter_pkgs FILE — drop packages the user unticked
filter_pkgs() {
    local f="$1"
    [ -f "$f" ] || return 0
    [ -n "${KP_EXCLUDE_PKGS:-}" ] && [ -s "$KP_EXCLUDE_PKGS" ] || return 0
    local before after
    before=$(grep -c . "$f" 2>/dev/null || echo 0)
    grep -vxF -f "$KP_EXCLUDE_PKGS" "$f" > "$f.kp-tmp" || true
    mv -f "$f.kp-tmp" "$f"
    after=$(grep -c . "$f" 2>/dev/null || echo 0)
    [ "$before" != "$after" ] && skipmsg "$(basename "$f"): $((before - after)) package(s) excluded"
    return 0
}

# ── Paths that must NEVER be walked (btrfs snapshots, mounts, caches) ─────────
EXCLUDE_PATHS=(
    "/.snapshots"
    "/home/.snapshots"
    "/timeshift"
    "/run/timeshift"
    "/var/cache"
    "/proc" "/sys" "/dev"
)

# Build find(1) prune arguments from EXCLUDE_PATHS
find_prune_args() {
    local args=()
    for p in "${EXCLUDE_PATHS[@]}"; do
        args+=(-path "$p" -prune -o)
    done
    args+=(-path "*/.snapshots/*" -prune -o)
    printf '%s\n' "${args[@]}"
}

# ── Package ownership cache ───────────────────────────────────────────────────
# Built ONCE, synchronously (the v1 race condition is fixed here).
OWNER_CACHE=""

build_owner_cache() {
    [ -n "$OWNER_CACHE" ] && return 0
    OWNER_CACHE=$(mktemp)
    info "Building package ownership index (one moment)..."
    pacman -Ql 2>/dev/null > "$OWNER_CACHE"
    local lines
    lines=$(wc -l < "$OWNER_CACHE")
    success "Indexed $lines owned paths"
}

cleanup_owner_cache() { [ -n "$OWNER_CACHE" ] && rm -f "$OWNER_CACHE"; }

# owner_of <dir> → package owning that directory, or empty if unowned
owner_of() {
    [ -n "$OWNER_CACHE" ] || build_owner_cache
    local path="${1%/}"
    grep -m1 -F " $path/" "$OWNER_CACHE" 2>/dev/null | awk '{print $1}'
}

# owner_of_file <file> → package owning that EXACT file path.
# Needed for fonts: /usr/share/fonts/TTF/ holds files from many packages,
# so matching the directory would return whichever package happens to be first.
owner_of_file() {
    [ -n "$OWNER_CACHE" ] || build_owner_cache
    local f="$1"
    grep -m1 -F " $f" "$OWNER_CACHE" 2>/dev/null | \
        awk -v target="$f" '$2 == target {print $1}' | head -1
}

# ── Copy helpers ──────────────────────────────────────────────────────────────
# Missing things are normal (nobody has every config file), so they only get a
# quiet line. A failed copy is a problem and shows up again at the end.
safe_copy() {
    local src="$1" dst="$2"
    if [ ! -e "$src" ] && [ ! -L "$src" ]; then return 0; fi
    mkdir -p "$(dirname "$dst")"
    kp_cp "$src" "$dst" && success "Copied: $(_kp_short "$src")"
    return 0
}

safe_copy_dir() {
    local src="$1" dst="$2"
    if [ ! -d "$src" ]; then return 0; fi
    kp_cp_contents "$src" "$dst" && success "Copied dir: $(_kp_short "$src")"
    return 0
}

# ── Putting things back ───────────────────────────────────────────────────────
# KP_UNDO       folder that collects every file a restore is about to replace
# KP_OLD_HOME   home folder on the old PC, when it had another name
KP_UNDO=""
KP_OLD_HOME=""

# Keep what DST already has and SRC would replace. Something of another kind in
# the way (a file where a folder has to go) is moved out, or nothing would fit.
_kp_keep_old() {
    local src="$1" dst="$2" keep list kind f
    [ -n "$KP_UNDO" ] || return 0
    case "$dst" in "$HOME"/*|"$HOME") ;; *) return 0 ;; esac
    keep="$KP_UNDO/home${dst#"$HOME"}"
    if [ -d "$src" ] && [ ! -L "$src" ]; then
        if { [ -e "$dst" ] || [ -L "$dst" ]; } && [ ! -d "$dst" ]; then _kp_move_away "$dst" "$keep"; return 0; fi
        [ -d "$dst" ] || return 0
        list=$(mktemp)
        (cd "$src" && find . -mindepth 1 -printf '%y%P\0') | while IFS= read -r -d '' f; do
            kind="${f:0:1}"; f="${f:1}"
            [ -e "$dst/$f" ] || [ -L "$dst/$f" ] || continue
            if [ "$kind" = d ]; then
                [ -d "$dst/$f" ] || _kp_move_away "$dst/$f" "$keep/$f"
            elif [ -d "$dst/$f" ]; then
                _kp_move_away "$dst/$f" "$keep/$f"
            elif ! cmp -s "$src/$f" "$dst/$f"; then
                printf './%s\0' "$f" >> "$list"
            fi
        done
        if [ -s "$list" ]; then
            mkdir -p "$keep"
            (cd "$dst" && xargs -0 cp -a --parents -t "$keep") < "$list" 2>/dev/null || \
                problem "$(_kp_short "$dst"): some of your previous files could not be kept"
        fi
        rm -f "$list"
    elif [ -d "$dst" ]; then
        _kp_move_away "$dst" "$keep"
    elif [ -e "$dst" ] || [ -L "$dst" ]; then
        cmp -s "$src" "$dst" && return 0
        mkdir -p "$(dirname "$keep")" && cp -a "$dst" "$keep" 2>/dev/null || \
            problem "$(_kp_short "$dst"): your previous file could not be kept"
    fi
}
_kp_move_away() {
    mkdir -p "$(dirname "$2")" && mv -T "$1" "$2" 2>/dev/null && \
        info "In the way, moved to the undo folder: $(_kp_short "$1")"
    return 0       # if it can't be moved, the copy itself reports the problem
}

# Text files that name the old home folder (wallpaper, autostart, app paths)
# get the new one. Only touches files that came from this pack.
_kp_fix_home() {
    local src="$1" dst="$2" f rel text new="$HOME" old="$KP_OLD_HOME"
    [ -n "$old" ] && [ "$old" != "$new" ] || return 0
    [ "${KP_KEEP_PATHS:-no}" = yes ] && return 0
    while IFS= read -r -d '' f; do
        rel="${f#"$src"}"
        [ -f "$dst$rel" ] && [ ! -L "$dst$rel" ] || continue
        text=$(cat "$f"; printf x); text="${text%x}"
        text="${text//"$old/"/"$new/"}"
        text="${text//"$old\""/"$new\""}"; text="${text//"$old'"/"$new'"}"
        text="${text//"$old"$'\n'/"$new"$'\n'}"
        [ "$old" = /HERMITCRAB-HOME ] && text="${text//"$old"/"$new"}"
        printf '%s' "$text" > "$dst$rel.hc-tmp" && chmod --reference="$f" "$dst$rel.hc-tmp" && \
            touch -r "$f" "$dst$rel.hc-tmp" && mv -f "$dst$rel.hc-tmp" "$dst$rel" || \
            { rm -f "$dst$rel.hc-tmp"; problem "$(_kp_short "$dst$rel"): could not update the path of your home folder"; }
    done < <(find "$src" -type f -size -2048k -print0 | xargs -0 -r grep -lIZF -- "$old" 2>/dev/null)
}

# safe_restore SRC DST — file or folder. Folders are MERGED into what is there
# (plain `cp -a dir existing-dir` would nest it: ~/.ssh/ssh), and folders that
# exist keep their own permissions (a group-writable home breaks SSH logins).
safe_restore() {
    local src="${1%/}" dst="${2%/}" name
    [ -e "$src" ] || [ -L "$src" ] || return 0
    name=$(_kp_short "$dst")
    _kp_keep_old "$src" "$dst"
    if [ -d "$src" ] && [ ! -L "$src" ]; then
        mkdir -p "$dst" || { problem "$name: could not create the folder"; return 0; }
        _kp_copy "$name" _kp_merge "$src" "$dst" || return 0
        _kp_fix_home "$src" "$dst"
    else
        mkdir -p "$(dirname "$dst")"
        _kp_copy "$name" cp -aT --remove-destination "$src" "$dst" || return 0
        _kp_fix_home "$src" "$dst"
    fi
    success "Restored: $name"
}
safe_restore_dir() { [ -d "$1" ] && safe_restore "$1" "$2"; return 0; }

# Merge a folder. `cp -a` would also give folders that already exist the
# permissions of the copy, so those are put back afterwards.
_kp_merge() {
    local modes rc m d; modes=$(mktemp)
    local -a keep=()
    cp --help 2>/dev/null | grep -q -- --keep-directory-symlink && keep=(--keep-directory-symlink)
    (cd "$1" && find . -type d -print0) | while IFS= read -r -d '' d; do
        [ -d "$2/$d" ] || continue
        printf '%s %s\0' "$(stat -Lc %a "$2/$d")" "$d"
        [ -w "$2/$d" ] || chmod u+w "$2/$d" 2>/dev/null     # put back below
    done > "$modes"
    cp -a --remove-destination ${keep[@]+"${keep[@]}"} "$1/." "$2/"; rc=$?
    while IFS= read -r -d '' m; do chmod "${m%% *}" "$2/${m#* }"; done < "$modes"
    rm -f "$modes"
    return $rc
}

# sudo_install_tree SRC DST — copy into a system folder. Everything new belongs
# to root, and folders that exist stay as they are.
# `sudo cp -a SRC/. /usr/share/` must not be used: it hands /usr/share itself
# to whoever owns SRC.
sudo_install_tree() {
    sudo mkdir -p "$2" && sudo cp -rP --remove-destination --preserve=links,timestamps "$1/." "$2/"
}

# kp_drop_outside_links FOLDER — for packs made by someone else. A link that
# leads out of the pack could make a later step write anywhere in your home.
# Links to /usr/share (icon themes do that) are harmless.
kp_drop_outside_links() {
    local root l t n=0; root=$(realpath "$1")
    while IFS= read -r -d '' l; do
        t=$(readlink "$l")
        case "$t" in
            /*) t=$(realpath -m "$t") ;;
            *)  t=$(realpath -ms "$(dirname "$(realpath -s "$l")")/$t") ;;
        esac
        case "$t" in "$root"/*|/usr/share/*) continue ;; esac
        rm -f "$l"; n=$((n+1))
        [ "$n" -le 5 ] && echo "      ${l#"$1"/} → $(readlink -m "$t")"
    done < <(find "$1" -type l -print0)
    [ "$n" -gt 0 ] && problem "$n link(s) in this pack led outside it and were left out"
    return 0
}

# Can this folder hold a copy of a Linux home? FAT and exFAT (most USB sticks)
# can't: no links, no permissions, no ":" in names.
kp_keeps_files() {
    local d ok=1
    d=$(mktemp -d -p "$1" .hc-test-XXXXXX 2>/dev/null) || return 2
    if ln -s x "$d/link" 2>/dev/null && : 2>/dev/null > "$d/a:b" && chmod 600 "$d/a:b" 2>/dev/null && \
       [ "$(stat -c %a "$d/a:b" 2>/dev/null)" = 600 ]; then ok=0; fi
    rm -rf "$d"
    return $ok
}
kp_fstype() { findmnt -no FSTYPE -T "$1" 2>/dev/null | tail -1; }
kp_free() { df -B1 --output=avail "$1" 2>/dev/null | tail -1 | tr -d ' '; }
kp_gb() { awk -v b="${1:-0}" 'BEGIN { printf "%.1f GB", b / 1073741824 }'; }

# ── Qt version detection ──────────────────────────────────────────────────────
# A theme can be Qt5 or Qt6 regardless of what the desktop runs. Getting this
# wrong is fatal for SDDM themes: the Qt6 greeter cannot load a Qt5 theme and
# silently falls back to the embedded theme — which looks like a BLACK SCREEN
# at login. Detect it from the import statements instead of assuming.
#
#   Qt5 markers:  import QtGraphicalEffects 1.0      (module only exists in Qt5)
#                 import QtMultimedia 5.11           (explicit 5.x version)
#                 import QtQuick.Controls 2.x + Styles
#   Qt6 markers:  import Qt5Compat.GraphicalEffects  (the Qt6 replacement)
#                 import QtMultimedia                (unversioned = Qt6)
#                 import QtQuick.Effects
#
# detect_qt_version <dir> → prints 5 or 6
detect_qt_version() {
    local dir="$1"
    [ -d "$dir" ] || { echo 6; return; }

    local q5=0 q6=0
    while IFS= read -r line; do
        case "$line" in
            *QtGraphicalEffects*)          q5=$((q5+3)) ;;
            *Qt5Compat.GraphicalEffects*)  q6=$((q6+3)) ;;
            *QtQuick.Controls.Styles*)     q5=$((q5+2)) ;;
            *QtQuick.Effects*)             q6=$((q6+2)) ;;
        esac
        # Any module imported with an explicit 5.x version is Qt5
        if echo "$line" | grep -qE 'import[[:space:]]+[A-Za-z0-9_.]+[[:space:]]+5\.[0-9]+'; then
            q5=$((q5+1))
        fi
    done < <(grep -rhE '^\s*import\s+' "$dir" --include='*.qml' 2>/dev/null)

    if [ "$q5" -gt "$q6" ]; then echo 5; else echo 6; fi
}

# ── QML import → Arch package mapping ─────────────────────────────────────────
# Takes the module name and the Qt major version the asset was written for.
map_qml_module() {
    local mod="$1" qt="${2:-6}"

    if [ "$qt" = "5" ]; then
        case "$mod" in
            QtGraphicalEffects)      echo "qt5-graphicaleffects"; return ;;
            QtMultimedia)            echo "qt5-multimedia";       return ;;
            QtQuick.Controls.Styles) echo "qt5-quickcontrols";    return ;;
            QtQuick.Controls|QtQuick.Layouts|QtQuick.Window|QtQuick|QtQml*)
                                     echo "qt5-declarative";      return ;;
            QtQuick.Dialogs|QtCore)  echo "qt5-base";             return ;;
            QtWebEngine*)            echo "qt5-webengine";        return ;;
            QtQuick.VirtualKeyboard) echo "qt5-virtualkeyboard";  return ;;
            Qt.labs.*)               echo "qt5-declarative";      return ;;
            SddmComponents)          echo "sddm";                 return ;;
        esac
    fi

    case "$mod" in
        Qt5Compat.GraphicalEffects)  echo "qt6-5compat" ;;
        QtGraphicalEffects)          echo "qt5-graphicaleffects" ;;
        QtMultimedia)                echo "qt6-multimedia" ;;
        QtWebEngine*)                echo "qt6-webengine" ;;
        QtQuick.VirtualKeyboard)     echo "qt6-virtualkeyboard" ;;
        QtQuick.Effects|QtQuick.Templates|QtQuick.Particles*|QtQuick.Shapes) echo "qt6-declarative" ;;
        QtQuick.Layouts|QtQuick.Controls|QtQuick.Window|QtQuick) echo "qt6-declarative" ;;
        QtQml*)                      echo "qt6-declarative" ;;
        Qt.labs.*)                   echo "qt6-declarative" ;;
        QtCore|QtQuick.Dialogs)      echo "qt6-base" ;;
        QtCharts)                    echo "qt6-charts" ;;
        QtPositioning)               echo "qt6-positioning" ;;
        QtLocation)                  echo "qt6-location" ;;
        SddmComponents)              echo "sddm" ;;
        org.kde.plasma.core|org.kde.plasma.components*|org.kde.plasma.extras|org.kde.plasma.plasmoid|org.kde.plasma.configuration|org.kde.draganddrop)
                                     echo "libplasma" ;;
        org.kde.plasma.plasma5support) echo "plasma5support" ;;
        org.kde.plasma.private.*|org.kde.plasma.workspace.*|org.kde.taskmanager|org.kde.plasma.networkmanagement)
                                     echo "plasma-workspace" ;;
        org.kde.kirigamiaddons.*)    echo "kirigami-addons" ;;   # must precede kirigami*
        org.kde.kirigami*)           echo "kirigami" ;;
        org.kde.kwindowsystem)       echo "kwindowsystem" ;;
        org.kde.kquickcontrols*)     echo "kdeclarative" ;;
        org.kde.kcmutils)            echo "kcmutils" ;;
        org.kde.config)              echo "kconfig" ;;
        org.kde.coreaddons)          echo "kcoreaddons" ;;
        org.kde.notification*)       echo "knotifications" ;;
        org.kde.ksvg)                echo "ksvg" ;;
        org.kde.breeze*)             echo "breeze" ;;
        org.kde.kwin*)               echo "kwin" ;;
        org.kde.activities)          echo "plasma-activities" ;;
        org.kde.bluezqt)             echo "bluez-qt" ;;
        org.kde.graphicaleffects)    echo "kquickimageeditor" ;;
        org.kde.iconthemes)          echo "kiconthemes" ;;
        org.kde.kitemmodels)         echo "kitemmodels" ;;
        org.kde.networkmanager)      echo "plasma-nm" ;;
        org.kde.kdeconnect)          echo "kdeconnect" ;;
        org.kde.pipewire)            echo "plasma-workspace" ;;
        org.kde.prison)              echo "prison" ;;
        org.kde.quickcharts*)        echo "kquickcharts" ;;
        *)                           echo "" ;;
    esac
}

# Scan directories for QML imports → package list in $1
# Each directory is version-detected independently, so a Qt5 SDDM theme sitting
# next to Qt6 plasmoids resolves to the right packages for both.
scan_qml_deps() {
    local out="$1"; shift
    local tmp_pkgs
    tmp_pkgs=$(mktemp)
    : > "${out}.unmapped"
    : > "${out}.modules"

    for d in "$@"; do
        [ -d "$d" ] || continue

        # Detect per-subdirectory where possible (each theme may differ)
        local subdirs=()
        while IFS= read -r sd; do subdirs+=("$sd"); done \
            < <(find "$d" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
        [ ${#subdirs[@]} -eq 0 ] && subdirs=("$d")

        for sd in "${subdirs[@]}"; do
            local qtver
            qtver=$(detect_qt_version "$sd")
            [ -n "${VERBOSE_QT:-}" ] && \
                info "  $(basename "$sd") → Qt$qtver"
            echo "$(basename "$sd")=$qtver" >> "${out}.qtversions"

            while IFS= read -r mod; do
                [ -z "$mod" ] && continue
                echo "$mod" >> "${out}.modules"
                local pkg
                pkg=$(map_qml_module "$mod" "$qtver")
                if [ -n "$pkg" ]; then
                    echo "$pkg" >> "$tmp_pkgs"
                else
                    echo "$mod" >> "${out}.unmapped"
                fi
            done < <(grep -rhoP '^\s*import\s+\K[A-Za-z0-9_.]+' "$sd" \
                        --include='*.qml' --include='*.js' 2>/dev/null | sort -u)
        done
    done

    sort -u "$tmp_pkgs" > "$out"
    sort -u "${out}.modules"   -o "${out}.modules"   2>/dev/null || true
    sort -u "${out}.unmapped"  -o "${out}.unmapped"  2>/dev/null || true
    sort -u "${out}.qtversions" -o "${out}.qtversions" 2>/dev/null || true
    rm -f "$tmp_pkgs"
}

# ── Plasmoid classification ───────────────────────────────────────────────────
# Writes two files: <out>.packages (install these) and <out>.files (ship these)
classify_plasmoids() {
    local out="$1"
    : > "${out}.packages"
    : > "${out}.files"

    build_owner_cache

    for base in "$HOME/.local/share/plasma/plasmoids" /usr/share/plasma/plasmoids; do
        [ -d "$base" ] || continue
        for d in "$base"/*/; do
            [ -d "$d" ] || continue
            local pname owner
            pname=$(basename "$d")
            owner=$(owner_of "$d")
            if [ -n "$owner" ]; then
                echo "$owner" >> "${out}.packages"
                info "  plasmoid $pname → package: $owner"
            else
                echo "$d" >> "${out}.files"
                info "  plasmoid $pname → ship files"
            fi
        done
    done

    sort -u "${out}.packages" -o "${out}.packages"
}

# ── Tier 2: rice / alternative-shell paths ────────────────────────────────────
# Customizations that live outside Plasma's own config system. These are real
# parts of a look but invisible to appletsrc/kdeglobals scanning.
RICE_CONFIG_PATHS=(
    quickshell caelestia ags eww waybar
    hypr hyprpanel
    matugen kde-material-you-colors wallust pywal
    swww hyprpaper azote variety
    fuzzel rofi wofi tofi anyrun
    dunst mako swaync
    cava
    fastfetch neofetch
    keyd
    polonium
    darkly
    conky
    picom
)

RICE_LOCAL_SHARE_PATHS=(
    quickshell caelestia
    color-schemes aurorae kwin konsole
    kio kservices5 kservices6
)

# Directories whose mere presence means "this is not a plain Plasma rice"
# — Tier 3: the setup ships its own installer and cannot be reproduced by
# copying files around.
declare -A TIER3_MARKERS=(
    ["$HOME/.config/quickshell"]="Quickshell (replaces Plasma panels entirely)"
    ["$HOME/.config/caelestia"]="Caelestia dots — has its own setup.sh"
    ["$HOME/.config/ags"]="AGS shell"
    ["$HOME/.config/eww"]="EWW widgets"
    ["$HOME/.config/hypr"]="Hyprland config"
)

# Packages that indicate a compiled / installer-managed rice
TIER3_PACKAGES="caelestia-quickshell-git quickshell quickshell-git \
kde-material-you-colors matugen matugen-bin darkly darkly-bin polonium"

# detect_tier3 <outfile> → returns 0 if a Tier-3 setup was found
detect_tier3() {
    local out="$1"
    : > "$out"
    local found=1

    for path in "${!TIER3_MARKERS[@]}"; do
        if [ -d "$path" ]; then
            echo "PATH|$path|${TIER3_MARKERS[$path]}" >> "$out"
            found=0
        fi
    done

    for pkg in $TIER3_PACKAGES; do
        if pacman -Qq "$pkg" &>/dev/null; then
            echo "PKG|$pkg|installed" >> "$out"
            found=0
        fi
    done

    # A user systemd service is a strong signal of installer-managed state
    if [ -d "$HOME/.config/systemd/user" ]; then
        while IFS= read -r unit; do
            case "$(basename "$unit")" in
                caelestia*|quickshell*|kde-material-you*|matugen*)
                    echo "UNIT|$(basename "$unit")|user service" >> "$out"
                    found=0 ;;
            esac
        done < <(find "$HOME/.config/systemd/user" -name '*.service' 2>/dev/null)
    fi

    return $found
}

# ── Auto-sweep: find customization dirs we don't already know about ───────────
# Lists directories under ~/.config and ~/.local/share that are NOT owned by
# any package and NOT already covered, so the user can decide to include them.
sweep_unknown_paths() {
    local out="$1"; shift
    local -a known=("$@")
    : > "$out"

    is_known() {
        local n="$1"
        for k in "${known[@]}"; do [ "$n" = "$k" ] && return 0; done
        return 1
    }

    for base in "$HOME/.config" "$HOME/.local/share"; do
        [ -d "$base" ] || continue
        for d in "$base"/*/; do
            [ -d "$d" ] || continue
            local n; n=$(basename "$d")
            is_known "$n" && continue
            # Skip caches and obvious app state
            case "$n" in
                *cache*|*Cache*|chromium|BraveSoftware|google-chrome|\
                Code|VSCodium|discord|Steam|steam|lutris|obs-studio|\
                pulse|dconf|gnupg|keyrings|Trash|recently-used*|\
                mime|applications|icons|fonts|themes|plasma|sddm|\
                kwin|konsole|color-schemes|aurorae|Kvantum|kvantum) continue ;;
            esac
            local sz; sz=$(du -sh "$d" 2>/dev/null | cut -f1)
            echo "$d|$sz" >> "$out"
        done
    done
}

# ── KWin effect state ─────────────────────────────────────────────────────────
# Effects are enabled by "<name>Enabled=true" keys in kwinrc. Copying kwinrc is
# not enough: plasma-apply-lookandfeel rewrites it, so the flags must be
# re-applied afterwards with kwriteconfig.
save_kwin_effects() {
    local out="$1"
    : > "$out"
    [ -f "$HOME/.config/kwinrc" ] || return
    # [Plugins] section holds the Enabled flags
    awk '/^\[Plugins\]/{f=1;next} /^\[/{f=0} f && /Enabled=/{print}' \
        "$HOME/.config/kwinrc" >> "$out"
    # Per-effect configuration sections (ShapeCorners, blur radius, etc.)
    awk '/^\[Effect-/{sec=$0} sec && /^[A-Za-z]/{print sec"|"$0} /^\[/ && !/^\[Effect-/{sec=""}' \
        "$HOME/.config/kwinrc" >> "${out}.effectconfig"
}

restore_kwin_effects() {
    local file="$1"
    [ -f "$file" ] || return
    local KW=kwriteconfig6
    command -v kwriteconfig6 &>/dev/null || KW=kwriteconfig5

    while IFS='=' read -r key val; do
        [ -z "$key" ] && continue
        $KW --file kwinrc --group Plugins --key "$key" "$val"
    done < "$file"

    if [ -f "${file}.effectconfig" ]; then
        while IFS='|' read -r sec line; do
            [ -z "$sec" ] && continue
            local grp="${sec#[}"; grp="${grp%]}"
            local k="${line%%=*}" v="${line#*=}"
            [ -z "$k" ] && continue
            $KW --file kwinrc --group "$grp" --key "$k" "$v"
        done < "${file}.effectconfig"
    fi
}

# ── Secret scanner (used by themepack before archiving) ───────────────────────
# Returns 0 if clean, 1 if suspicious files found. Prints findings.
scan_for_secrets() {
    local dir="$1"
    local found=0

    # Exact filenames that are always credential stores
    local EXACT_NAMES=(
        'id_rsa' 'id_ed25519' 'id_ecdsa' 'id_dsa'
        'key3.db' 'key4.db' 'logins.json' 'signons.sqlite'
        'Login Data' 'Login Data For Account' 'Web Data'
        'Cookies' 'cookies.sqlite' 'places.sqlite' 'formhistory.sqlite'
        'secring.gpg' 'trustdb.gpg' 'private-keys-v1.d'
        '.netrc' '.pgpass' 'shadow'
        '.bash_history' '.zsh_history' '.python_history'
        'kwalletrc'
    )

    # Extensions that are always credential material
    local EXT_PATTERNS=(
        '*.pem' '*.pfx' '*.p12' '*.keystore' '*.ovpn'
        '*.nmconnection' '*.kwl'
    )

    # Asset extensions that can never be a secret — never flag these,
    # icon themes legitimately contain names like "secrets.svg"
    is_asset() {
        case "${1,,}" in
            *.svg|*.png|*.jpg|*.jpeg|*.gif|*.webp|*.xpm|*.ico|*.bmp|\
            *.ttf|*.otf|*.woff|*.woff2|*.mp4|*.webm|*.ogg|*.wav|*.mp3|\
            *.qml|*.desktop|*.theme|*.colors|*.kvconfig|*.po|*.mo) return 0 ;;
            *) return 1 ;;
        esac
    }

    echo ""
    info "Scanning export for anything sensitive..."

    for name in "${EXACT_NAMES[@]}"; do
        while IFS= read -r hit; do
            [ -z "$hit" ] && continue
            error "SENSITIVE FILE: ${hit#$dir/}"
            found=1
        done < <(find "$dir" -name "$name" 2>/dev/null)
    done

    for pat in "${EXT_PATTERNS[@]}"; do
        while IFS= read -r hit; do
            [ -z "$hit" ] && continue
            error "SENSITIVE FILE: ${hit#$dir/}"
            found=1
        done < <(find "$dir" -iname "$pat" 2>/dev/null)
    done

    # Fuzzy name patterns — only on non-asset files
    for pat in '*id_rsa*' '*id_ed25519*' '*credential*' '*password*'; do
        while IFS= read -r hit; do
            [ -z "$hit" ] && continue
            is_asset "$hit" && continue
            error "SENSITIVE FILE: ${hit#$dir/}"
            found=1
        done < <(find "$dir" -iname "$pat" 2>/dev/null)
    done

    # Contents of EVERY text file, whatever its name: tokens end up in scripts,
    # widgets and files without an extension. Values must look real (a digit in
    # 16+ characters), or every weather widget with an "apiKey:" field would trip it.
    local KEYS='BEGIN [A-Z ]*PRIVATE KEY|\bBearer [A-Za-z0-9._-]{20,}'
    KEYS+='|\b(ghp|gho|ghs|ghu)_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|\bglpat-[\w-]{18,}|\bxox[abprs]-[\w-]{10,}'
    KEYS+='|\bAKIA[0-9A-Z]{16}\b|\bAIza[\w-]{35}|\bsk-[\w-]{20,}|\beyJhbGciOi[\w-]{10,}'
    KEYS+='|(api[_-]?key|token|secret|access[_-]?key)["'"'"']?\s*[=:]\s*["'"'"']?(?=[\w-]*\d)[\w-]{16,}'
    KEYS+='|(password|passwd|psk)\s*[=:]\s*["'"'"'](?!(password|passwd|passwort)["'"'"'])[^"'"'"'\s]{4,}["'"'"']'
    # settings files don't use quotes; code does (password: field.text is fine there)
    local PLAIN='^[^#;]*(password|passwd|psk|api[_-]?key|AWS_SECRET\w*)\s*[=:]\s*[^\s"'"'"']{4,}'

    while IFS= read -r hit; do
        [ -n "$hit" ] || continue
        error "SENSITIVE CONTENT: ${hit#"$dir"/}"
        found=1
    done < <({
        find "$dir" -type f -size -2048k ! -iname '*.svg' ! -iname '*.png' ! -iname '*.jpg' ! -iname '*.po' -print0 \
            | xargs -0 -r grep -lIiP -e "$KEYS" --
        find "$dir" -type f -size -2048k \( -name '*.conf' -o -name '*.ini' -o -name '*.txt' -o -name '*.sh' \
            -o -name '*.fish' -o -name '*rc' -o -name '*.yaml' -o -name '*.yml' -o -name '*.toml' -o -name '*.env' \
            -o -name '*.service' -o ! -name '*.*' \) -print0 | xargs -0 -r grep -lIiP -e "$PLAIN" --
    } 2>/dev/null | sort -u)

    if [ "$found" -eq 0 ]; then
        success "Clean — nothing sensitive detected"
        return 0
    else
        return 1
    fi
}

# ── Manifest helpers ──────────────────────────────────────────────────────────
write_manifest() {
    local dir="$1" type="$2" redact="${3:-no}"
    {
        echo "TYPE=$type"
        echo "CREATED=$(date -Iseconds)"
        if [ "$redact" = "yes" ]; then
            echo "HOST=(redacted)"
            echo "USER=(redacted)"
        else
            echo "HOST=$(hostname)"
            echo "USER=$USER"
            echo "HOMEDIR=$HOME"
        fi
        echo "OS=$(grep PRETTY_NAME /etc/os-release | cut -d= -f2 | tr -d '\"')"
        echo "KERNEL=$(uname -r)"
        echo "PLASMA=$(plasmashell --version 2>/dev/null | awk '{print $2}')"
        echo "QT=$(qmake6 -query QT_VERSION 2>/dev/null)"
        echo "SESSION=${XDG_SESSION_TYPE:-unknown}"
    } > "$dir/MANIFEST"
}

read_manifest_key() {
    local dir="$1" key="$2"
    grep -m1 "^$key=" "$dir/MANIFEST" 2>/dev/null | cut -d= -f2-
}

# ── Destination resolver (fixes trailing-slash bug) ───────────────────────────
resolve_dest() {
    local raw="$1" prefix="$2"
    local stamp="${prefix}-$(date +%Y%m%d_%H%M%S)"
    if [ -z "$raw" ]; then
        echo "$HOME/$stamp"
    else
        raw="${raw%/}"
        if [ -d "$raw" ]; then
            echo "$raw/$stamp"
        else
            echo "$raw"
        fi
    fi
}

# ── Binary KWin effects ───────────────────────────────────────────────────────
# Effects like ShapeCorners are compiled C++ plugins (.so), not QML. Copying the
# files to another machine does nothing useful — they must come from a package,
# built against that machine's KWin ABI. This finds them and returns package
# names instead of paths.
#
# classify_kwin_effects <out-prefix>
#   writes <out>.packages  (install these)
#         <out>.files      (ship these — QML/JS effects only)
#         <out>.binary-unowned (compiled but no package — cannot be shared)
classify_kwin_effects() {
    local out="$1"
    : > "${out}.packages"; : > "${out}.files"; : > "${out}.binary-unowned"
    build_owner_cache

    local dirs=(
        "$HOME/.local/share/kwin/effects"
        "/usr/share/kwin/effects"
        "/usr/lib/qt6/plugins/kwin/effects/plugins"
        "/usr/lib/qt/plugins/kwin/effects/plugins"
    )

    # Compiled plugins living in plugin dirs
    for d in /usr/lib/qt6/plugins/kwin/effects/plugins /usr/lib/qt/plugins/kwin/effects/plugins; do
        [ -d "$d" ] || continue
        for so in "$d"/*.so; do
            [ -f "$so" ] || continue
            local own
            own=$(owner_of_file "$so")
            local ename
            ename=$(basename "$so" .so)
            if [ -n "$own" ]; then
                echo "$own" >> "${out}.packages"
            else
                echo "$ename ($so)" >> "${out}.binary-unowned"
            fi
        done
    done

    # Effect folders — ship only if they contain no compiled objects
    for d in "$HOME/.local/share/kwin/effects" /usr/share/kwin/effects; do
        [ -d "$d" ] || continue
        for e in "$d"/*/; do
            [ -d "$e" ] || continue
            local own ename
            ename=$(basename "$e")
            own=$(owner_of "$e")
            if find "$e" -name '*.so' -o -name '*.so.*' 2>/dev/null | grep -q .; then
                if [ -n "$own" ]; then
                    echo "$own" >> "${out}.packages"
                else
                    echo "$ename ($e)" >> "${out}.binary-unowned"
                fi
            elif [ -n "$own" ]; then
                echo "$own" >> "${out}.packages"
            else
                echo "$e" >> "${out}.files"
            fi
        done
    done

    sort -u "${out}.packages" -o "${out}.packages"
    sort -u "${out}.files"    -o "${out}.files"
}

# ── Tier 2: extra customization paths ─────────────────────────────────────────
# Rice setups keep state well outside Plasma's own config. These are the paths
# worth sweeping; each is copied only if it exists.
EXTRA_CONFIG_PATHS=(
    # Alternative shells / bars
    "quickshell" "caelestia" "ags" "eww" "waybar" "ironbar" "yambar"
    # Launchers / menus
    "rofi" "wofi" "fuzzel" "tofi" "anyrun" "walker"
    # Notifications
    "dunst" "mako" "swaync" "fnott"
    # Colour generation / theming daemons
    "matugen" "kde-material-you-colors" "wallust" "pywal" "wal"
    "darkly" "colloid" "orchis"
    # Wallpaper engines
    "swww" "hyprpaper" "azote" "variety" "wpaperd" "mpvpaper"
    # Compositor-adjacent (some people run these alongside Plasma)
    "picom" "hypr" "kanshi" "wlsunset" "gammastep"
    # Panels / docks
    "latte-dock" "plank" "polybar" "tint2"
    # Terminals & prompt (appearance-relevant)
    "kitty" "alacritty" "foot" "wezterm" "ghostty" "starship.toml"
    # Input / shortcuts daemons
    "keyd" "kanata" "sxhkd"
    # Misc appearance
    "fastfetch" "neofetch" "btop" "cava" "spicetify"
    "qt5ct" "qt6ct" "nwg-look" "Kvantum"
)

EXTRA_LOCAL_SHARE_PATHS=(
    "quickshell" "caelestia" "ags" "eww"
    "color-schemes" "aurorae" "kwin" "konsole" "kstyle" "Kvantum"
    "wallpapers" "themes" "icons" "fonts"
)

EXTRA_HOME_PATHS=(
    ".local/bin"
    ".config/systemd/user"
    ".config/environment.d"
    ".config/autostart"
)

# sweep_extra_paths <dest-dir>  — copies whatever exists, reports what it found
sweep_extra_paths() {
    local dest="$1"
    mkdir -p "$dest/config" "$dest/local-share" "$dest/home"
    local found=0

    for name in "${EXTRA_CONFIG_PATHS[@]}"; do
        if [ -e "$HOME/.config/$name" ]; then
            cp -a "$HOME/.config/$name" "$dest/config/" 2>/dev/null && {
                success "  ~/.config/$name"; found=$((found+1)); }
        fi
    done

    for name in "${EXTRA_LOCAL_SHARE_PATHS[@]}"; do
        if [ -e "$HOME/.local/share/$name" ]; then
            cp -a "$HOME/.local/share/$name" "$dest/local-share/" 2>/dev/null && {
                success "  ~/.local/share/$name"; found=$((found+1)); }
        fi
    done

    for rel in "${EXTRA_HOME_PATHS[@]}"; do
        if [ -e "$HOME/$rel" ]; then
            mkdir -p "$dest/home/$(dirname "$rel")"
            cp -a "$HOME/$rel" "$dest/home/$rel" 2>/dev/null && {
                success "  ~/$rel"; found=$((found+1)); }
        fi
    done

    echo "$found"
}

# ── Tier 3: setups that need their own installer ──────────────────────────────
# Some rices are whole systems (custom shells, compiled widgets, their own
# PKGBUILDs). A file-copy pack cannot reproduce them, and pretending otherwise
# hands someone a half-working desktop. Detect and say so instead.
#
# detect_external_rice → prints findings, returns 0 if any were found
detect_external_rice() {
    local found=0
    local report="${1:-/dev/null}"
    : > "$report"

    check() {
        local label="$1" path="$2" advice="$3"
        [ -e "$path" ] || return
        found=1
        warn "  $label detected"
        info "     $advice"
        printf '%s\n  path: %s\n  %s\n\n' "$label" "$path" "$advice" >> "$report"
    }

    check "Caelestia (Quickshell)" "$HOME/.config/quickshell/caelestia" \
          "Install via: git clone https://github.com/ladybug-me/caelestia-dots-kde && bash setup.sh"
    check "Caelestia config"       "$HOME/.config/caelestia" \
          "Install via the caelestia-dots-kde repo's own setup.sh"
    check "Quickshell"             "$HOME/.config/quickshell" \
          "Quickshell configs are shipped, but the shell itself must be installed separately"
    check "AGS shell"              "$HOME/.config/ags" \
          "Install AGS separately, then copy the config"
    check "Eww widgets"            "$HOME/.config/eww" \
          "Install eww separately, then copy the config"
    check "end-4 dots"             "$HOME/.config/illogical-impulse" \
          "Use the end-4/dots-hyprland installer"

    # Compiled KWin effects with no owning package
    if [ -s "${KWIN_CLASSIFY_OUT:-/nonexistent}.binary-unowned" ]; then
        found=1
        warn "  Compiled KWin effects with no package:"
        sed 's/^/     /' "${KWIN_CLASSIFY_OUT}.binary-unowned"
        info "     These are machine-specific binaries and cannot be shared."
        info "     The recipient must install them from the AUR."
    fi

    return $((1 - found))
}

# ── Password-protected archives (GPG, AES-256) ────────────────────────────────
# The archive is compressed and encrypted in ONE stream, so an unencrypted
# .tar.gz never touches the disk.
#
# KP_PASSPHRASE_FILE  file holding the password (the GUI puts it in RAM, mode
#                     600, and deletes it afterwards). Without it, gpg asks
#                     for the password itself (terminal or desktop pop-up).
#                     The password is never placed on a command line, where
#                     other programs could read it from /proc.

_kp_gpg_pass() {
    if [ -n "${KP_PASSPHRASE_FILE:-}" ] && [ -r "$KP_PASSPHRASE_FILE" ]; then
        printf '%s\n' --batch --pinentry-mode loopback --passphrase-file "$KP_PASSPHRASE_FILE"
    fi
}

# gpg with a private, empty setup. Old options in someone's ~/.gnupg (or an
# agent that refuses passwords from programs) must not decide whether a backup
# can be locked or opened.
KP_GPGHOME="${XDG_RUNTIME_DIR:-/tmp}/hermitcrab-gpg-$$"
kp_gpg() {
    [ -d "$KP_GPGHOME" ] || mkdir -p -m 700 "$KP_GPGHOME"
    GNUPGHOME="$KP_GPGHOME" command gpg --no-options "$@"
}
kp_gpg_end() {
    [ -d "$KP_GPGHOME" ] || return 0
    GNUPGHOME="$KP_GPGHOME" gpgconf --kill all >/dev/null 2>&1
    rm -rf "${KP_GPGHOME:?}"
}
# Lock and open a few bytes: better to fail now than after an hour of copying.
kp_gpg_works() {
    local -a pass=(); mapfile -t pass < <(_kp_gpg_pass)
    [ ${#pass[@]} -gt 0 ] || return 0
    [ "$(echo hermitcrab | kp_gpg "${pass[@]}" --symmetric --cipher-algo AES256 2>/dev/null | \
         kp_gpg --quiet "${pass[@]}" --decrypt 2>/dev/null)" = hermitcrab ]
}

# rm -rf that also gets rid of read-only folders (Go's module cache, some app
# stores). Without this an unlocked working copy could stay on the disk.
kp_rmtree() {
    [ -n "${1:-}" ] && [ "$1" != / ] && [ "$1" != "$HOME" ] || return 1
    rm -rf -- "$1" 2>/dev/null
    if [ -e "$1" ]; then
        find "$1" -type d ! -perm -700 -exec chmod u+rwx {} + 2>/dev/null
        rm -rf -- "$1"
    fi
    [ ! -e "$1" ]
}

# kp_make_archive <folder> <archive> <encrypt yes|no>
kp_make_archive() {
    local folder="$1" archive="$2" enc="$3"
    local -a tar_args=(-czS --exclude='*/.snapshots/*' --warning=no-file-changed
                       -C "$(dirname "$folder")" "$(basename "$folder")")
    # tar notes the owner's name on every file; a pack for others must not
    [ "${KP_TAR_OWNER:-}" = anonymous ] && tar_args=(--owner=user:1000 --group=user:1000 "${tar_args[@]}")
    if [ "$enc" != "yes" ]; then
        local rc terr; terr=$(mktemp)
        tar -f "$archive" "${tar_args[@]}" 2>"$terr"; rc=$?
        grep -v "socket ignored" "$terr" | head -8 | sed 's/^/      /'; rm -f "$terr"
        # tar exits 1 for "file changed while reading" — the archive is still fine
        [ $rc -le 1 ] && [ -s "$archive" ] && return 0
        rm -f "$archive"      # a half archive must never look like a backup
        return 1
    fi
    command -v gpg >/dev/null || { error "gpg is not installed — cannot password-protect"; return 1; }
    local -a pass=()
    mapfile -t pass < <(_kp_gpg_pass)
    local errf; errf=$(mktemp)
    tar -f - "${tar_args[@]}" 2>"$errf.tar" | \
        kp_gpg --yes --no-symkey-cache "${pass[@]}" --symmetric --cipher-algo AES256 \
            --s2k-digest-algo SHA512 --s2k-mode 3 --s2k-count 65011712 \
            --compress-algo none --output "$archive" 2>"$errf"
    local s=("${PIPESTATUS[@]}")
    # show real gpg problems, hide first-run keyring chatter
    grep -h -v -E '^gpg: (keybox|directory|WARNING: unsafe)|socket ignored' "$errf" "$errf.tar" | head -8 | sed 's/^/      /'
    rm -f "$errf" "$errf.tar"
    if [ "${s[0]}" -le 1 ] && [ "${s[1]}" -eq 0 ] && [ -s "$archive" ]; then
        return 0
    fi
    rm -f "$archive"      # never leave a half-written encrypted file behind
    return 1
}

# kp_verify_archive <archive> <folder>
# Reads the archive back (decrypting if needed) and compares EVERY file with
# the folder: contents, links, and that nothing is missing.
kp_verify_archive() {
    local archive="$1" folder="$2" t s base
    t=$(mktemp -d); base=$(basename "$folder")
    local -a cmp=(tar -dzv --quoting-style=literal -C "$(dirname "$folder")" -f -)
    if [[ "$archive" == *.gpg ]]; then
        local -a pass=(); mapfile -t pass < <(_kp_gpg_pass)
        kp_gpg --quiet --no-symkey-cache "${pass[@]}" --decrypt "$archive" 2>/dev/null | LC_ALL=C "${cmp[@]}" > "$t/got" 2>"$t/err"
    else
        cat "$archive" | LC_ALL=C "${cmp[@]}" > "$t/got" 2>"$t/err"
    fi
    s=("${PIPESTATUS[@]}")
    # tar -v prints one line per entry plus one per difference
    (cd "$(dirname "$folder")" && find "$base" -path '*/.snapshots/*' -prune -o \( -type d -printf '%p/\n' -o ! -type s -printf '%p\n' \)) \
        | LC_ALL=C sort > "$t/want"
    LC_ALL=C sort "$t/got" > "$t/got.sorted"
    { LC_ALL=C comm -23 "$t/want" "$t/got.sorted" | sed 's/$/  (missing from the archive)/'
      LC_ALL=C comm -13 "$t/want" "$t/got.sorted" | grep -vE ': (Mod time|Uid|Gid|Mode) differs$'
      grep -v ': \(Mod time\|Uid\|Gid\|Mode\) differs$' "$t/err"
    } | head -8 > "$t/bad"
    local rc=0
    [ "${s[0]}" -eq 0 ] && [ "${s[1]}" -le 1 ] && [ ! -s "$t/bad" ] && [ -s "$t/got" ] || rc=1
    [ $rc -ne 0 ] && sed 's/^/      /' "$t/bad"
    rm -rf "$t"
    return $rc
}

# kp_extract_archive <archive> <into-dir>
# Returns 2 for a wrong password, 1 for any other failure.
kp_extract_archive() {
    local archive="$1" into="$2"
    case "$archive" in
        *.gpg)
            command -v gpg >/dev/null || { error "gpg is not installed"; return 1; }
            local -a pass=()
            mapfile -t pass < <(_kp_gpg_pass)
            local errf; errf=$(mktemp)
            kp_gpg --quiet --no-symkey-cache "${pass[@]}" --decrypt "$archive" 2>"$errf" | tar -xpzf - -C "$into"
            local s=("${PIPESTATUS[@]}")
            if [ "${s[0]}" -ne 0 ]; then
                if grep -qiE 'bad (key|passphrase)|decryption failed' "$errf"; then
                    rm -f "$errf"; return 2
                fi
                sed 's/^/    /' "$errf"; rm -f "$errf"; return 1
            fi
            rm -f "$errf"
            [ "${s[1]}" -eq 0 ]
            ;;
        *)  tar -xpzf "$archive" -C "$into" || return 1 ;;   # tar's own 2 would mean "wrong password"
    esac
}

# Same filesystem? (staging on the same drive gains nothing)
kp_same_fs() { [ "$(stat -c %d "$1" 2>/dev/null)" = "$(stat -c %d "$2" 2>/dev/null)" ]; }

# kp_ask_new_password — terminal use: ask twice, keep it in a private RAM file
# for this run only. Sets KP_PASSPHRASE_FILE; deleted by kp_forget_password.
KP_OWN_PASSFILE=""
kp_ask_new_password() {
    local p1 p2 dir="${XDG_RUNTIME_DIR:-/tmp}"
    while true; do
        read -rsp "  Choose a password for the backup: " p1 </dev/tty; echo >&2
        [ -z "$p1" ] && { echo "  The password can't be empty." >&2; continue; }
        read -rsp "  Type it again: " p2 </dev/tty; echo >&2
        [ "$p1" = "$p2" ] && break
        echo "  They don't match — try again." >&2
    done
    KP_OWN_PASSFILE="$(mktemp -p "$dir" .hermitcrab-pass-XXXXXX)"
    chmod 600 "$KP_OWN_PASSFILE"
    printf '%s\n' "$p1" > "$KP_OWN_PASSFILE"
    unset p1 p2
    export KP_PASSPHRASE_FILE="$KP_OWN_PASSFILE"
}
kp_forget_password() { [ -n "$KP_OWN_PASSFILE" ] && rm -f "$KP_OWN_PASSFILE"; KP_OWN_PASSFILE=""; }

# ── What a full backup takes from the home folder ─────────────────────────────
# Firefox and Zen moved to ~/.config on newer installs; both places can exist.
kp_browser_dirs() {
    printf '%s\n' "zen:$HOME/.zen" "firefox:$HOME/.mozilla/firefox" "librewolf:$HOME/.librewolf" \
        "zen-config:$HOME/.config/zen" "firefox-config:$HOME/.config/mozilla/firefox" \
        "librewolf-config:$HOME/.config/librewolf/librewolf"
}

# kp_default_includes — settings and data folders no other section handles.
# Mirrors the app's default ticks (hermitcrab/scanner.py); tests/ compares both.
kp_default_includes() {
    local p n size
    for p in "$HOME"/.config/* "$HOME"/.config/.[!.]* "$HOME"/.local/share/* "$HOME"/.local/share/.[!.]* \
             "$HOME/.local/state" "$HOME"/.[!.]* ; do
        [ -e "$p" ] || [ -L "$p" ] || continue
        n="${p##*/}"
        case "$p" in
            "$HOME/.config/"*) case "$n" in
                plasmarc|plasma-org.kde.plasma.desktop-appletsrc|plasmashellrc|kwinrc|kwinrulesrc|kdeglobals|\
                kcminputrc|kglobalshortcutsrc|kscreenlockerrc|ksmserverrc|ksplashrc|breezerc|kxkbrc|khotkeysrc|\
                kded5rc|kded6rc|dolphinrc|konsolerc|spectaclerc|krunnerrc|kwalletrc|kwallet5rc|mimeapps.list|kiorc|\
                powerdevilrc|kactivitymanagerdrc|plasmanotifyrc|systemsettingsrc|kfontinstuirc|gtkrc|gtkrc-2.0|\
                plasma-workspace|kde.org|systemsettings|kdeconnect|autostart|kglobalaccel|kdedefaults|menus|\
                Kvantum|gtk-3.0|gtk-4.0|fontconfig|systemd|environment.d|user-dirs.dirs|\
                BraveSoftware|zen|mozilla|librewolf|pulse|session|QtProject.conf) continue ;; esac ;;
            "$HOME/.local/state") ;;
            "$HOME/.local/share/"*) case "$n" in
                konsole|kxmlgui5|kservices5|kwalletd|plasma|color-schemes|aurorae|kwin|kstyle|Kvantum|icons|fonts|\
                themes|wallpapers|sddm|mime|applications|Trash|recently-used.xbel|baloo|kactivitymanagerd|\
                RecentDocuments|gvfs-metadata|flatpak) continue ;; esac ;;
            *) case "$n" in
                .config|.local|.cache|.ssh|.gnupg|.mozilla|.zen|.librewolf|.icons|.themes|.fonts|.snapshots|\
                .Trash|.Trash-*|.dbus|.gtkrc-2.0|.bashrc|.bash_profile|.bash_aliases|.bash_logout|.zshrc|.zprofile|\
                .zshenv|.zlogin|.profile|.inputrc|.gitconfig|.gitignore_global|.tmux.conf|.vimrc|.editorconfig|\
                .Xresources|.xinitrc|.Xauthority|.ICEauthority|.xsession-errors*|.hermitcrab-*|.kde-restore-*|\
                .cargo|.rustup|.npm|.gradle|.m2|.wine|.nv|.pyenv|.nvm|.bun|.deno|.conda|.android|.ollama|\
                .docker|.java|.dotnet|.nuget|.vscode-server|.lmstudio)
                    if [ -d "$p" ]; then case "$n" in
                        .cargo|.rustup|.npm|.gradle|.m2|.wine|.nv|.pyenv|.nvm|.bun|.deno|.conda|.android|.ollama|.docker|.java|.dotnet|.nuget|.vscode-server|.lmstudio)
                            size=$(du -sbx "$p" 2>/dev/null | cut -f1)
                            [ "${size:-0}" -le 524288000 ] && printf '%s\n' "$p" && continue
                            warn "Left out (over 500 MB, usually re-downloadable): ~/$n" >&2 ;; esac; fi
                    continue ;; esac ;;
        esac
        if [ -d "$p" ] && [ ! -L "$p" ]; then
            size=$(du -sbx "$p" 2>/dev/null | cut -f1)
            if [ "${size:-0}" -gt 10737418240 ]; then
                warn "Left out ($(kp_gb "$size")): $(_kp_short "$p"). Use the app to include it." >&2
                continue
            fi
        fi
        printf '%s\n' "$p"
    done
    for p in "$HOME/.local/share/plasma"/*; do
        case "${p##*/}" in desktoptheme|look-and-feel|plasmoids) ;; *) [ -e "$p" ] && printf '%s\n' "$p" ;; esac
    done
    find "$HOME/.local/share/applications" -maxdepth 1 -name '*.desktop' 2>/dev/null | while IFS= read -r p; do
        kp_own_launcher "$p" && printf '%s\n' "$p"
    done
}

# A menu entry you made yourself. Steam, Wine, web apps, Flatpaks and
# AppImages write their own again, and those would only leave dead entries.
kp_own_launcher() {
    ! grep -qE '^Exec=.*(steam://|wine|flatpak run|--app-id=|\.[Aa]pp[Ii]mage)|^X-(CachyOS-PI|AppImage|Flatpak)|^X-KDE-AutostartCondition' "$1" 2>/dev/null \
        && grep -q '^Exec=' "$1" 2>/dev/null
}

# kp_wallpaper_path VALUE — the real path behind an Image= entry
kp_wallpaper_path() {
    local f="${1#file://}"
    if [ ! -e "$f" ] && [[ "$f" == *%[0-9A-Fa-f][0-9A-Fa-f]* ]]; then
        f=$(printf '%b' "$(printf '%s' "$f" | sed -E 's/\\/\\\\/g; s/%([0-9A-Fa-f]{2})/\\x\1/g')")
    fi
    printf '%s' "$f"
}

# kp_anonymize FOLDER — take your home path and user name out of a theme pack.
# The restore puts the other person's home folder in the same places.
kp_anonymize() {
    local f text n=0
    while IFS= read -r -d '' f; do
        text=$(cat "$f"; printf x); text="${text%x}"
        text="${text//"$HOME/"/"/HERMITCRAB-HOME/"}"
        text="${text//"$HOME"/"/HERMITCRAB-HOME"}"
        text="${text//"/run/media/$USER/"//run/media/user/}"
        printf '%s' "$text" > "$f.hc-tmp" && chmod --reference="$f" "$f.hc-tmp" && mv -f "$f.hc-tmp" "$f" && n=$((n+1))
    done < <(find "$1" -type f -print0 | xargs -0 -r grep -lIZF -e "$HOME" -e "/run/media/$USER/" -- 2>/dev/null)
    [ "$n" -gt 0 ] && success "Your home folder's path was taken out of $n file(s)"
    return 0
}
