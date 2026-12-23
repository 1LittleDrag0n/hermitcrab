#!/usr/bin/env bash
# =============================================================================
#  hc-system.sh — system tweaks (report only) and AppImages
#
#  Sourced by kde-migrate.sh and kde-restore.sh, and run directly by the app:
#    hc-system.sh --list-tweaks            what was changed on this system
#    hc-system.sh --show PATH STATE PKG    the change itself, as text
#    hc-system.sh --list-appimages         AppImages kept by Shelly / CachyOS
#                                          Package Installer
#    hc-system.sh --compare FOLDER         a saved report against this PC
#
#  SYSTEM TWEAKS ARE NEVER APPLIED. The backup writes them down, the restore
#  shows them. Driver, boot and swap settings belong to one machine, and
#  putting them on another one can stop it from booting.
# =============================================================================

if [ -z "${RED:-}" ]; then
    # shellcheck source=/dev/null
    source "$(dirname "${BASH_SOURCE[0]}")/kde-lib.sh"
fi

HCT_MAX_FILE=$(( 2 * 1024 * 1024 ))        # copy text/config files up to 2 MB
HCT_MAX_TREE=$(( 20 * 1024 * 1024 ))       # programs/libraries up to 20 MB

# ── which files count ────────────────────────────────────────────────────────

# Written by the system or the installer on every machine — not a tweak.
hct_ignored() {
    case "$1" in
        /etc/machine-id|/etc/passwd*|/etc/group*|/etc/shadow*|/etc/gshadow*|\
        /etc/subuid*|/etc/subgid*|/etc/.updated|\
        /etc/mtab|/etc/resolv.conf*|/etc/adjtime|/etc/localtime|/etc/timezone|\
        /etc/os-release|/etc/lsb-release|/etc/shells|/etc/hostname|/etc/locale.conf|\
        /etc/locale.gen|/etc/vconsole.conf|/etc/printcap|/etc/xml/*|/etc/ssl/*|\
        /etc/ca-certificates/*|/etc/pacman.d/gnupg/*|/etc/pacman.d/*mirrorlist*|\
        /etc/ssh/ssh_host_*|/etc/NetworkManager/system-connections/*|/etc/cups/*|\
        /etc/udev/hwdb.bin|/etc/java*|/etc/texmf/*|/etc/fonts/conf.d/*|\
        /etc/docker/key.json|/etc/credstore*|/etc/cni/*|\
        /etc/brlapi.key|/etc/geoclue/*|/etc/systemd/system/snap-*|/etc/gconf/*|/etc/dconf/db/*|/etc/trusted-key.key|\
        *.pacnew|*.pacsave*|*.pacorig|*-|*~|*.swp|*.lock|*.cache|\
        */__pycache__/*)
            return 0 ;;
    esac
    return 1
}

hct_category() {
    case "$1" in
        *vulkan*)                                          echo "Vulkan layers" ;;
        */modprobe.d/*|*/modules-load.d/*|*nvidia*|*/dkms/*) echo "Drivers & kernel modules" ;;
        *zram*|*zswap*|*swap*|/etc/sysctl*|*/sysctl.d/*|*/tmpfiles.d/*) echo "Memory, swap & kernel tuning" ;;
        @cmdline|@boot|/boot/*|/efi/*|/etc/default/grub*|/etc/default/limine*|\
        /etc/kernel/*|/etc/mkinitcpio*|/etc/dracut*|/etc/fstab|/etc/crypttab*) echo "Boot & disks" ;;
        /etc/environment*|/etc/profile*|*/environment.d/*|/etc/security/*) echo "Environment variables & limits" ;;
        @services|*/systemd/*)                             echo "Services" ;;
        */udev/*)                                          echo "Devices (udev)" ;;
        /etc/libvirt/*)                                    echo "Virtual machines" ;;
        /etc/X11/*|/etc/egl/*|/etc/glvnd/*)                echo "Display" ;;
        /etc/pacman*|/etc/makepkg*|/etc/paru*|/etc/yay*)   echo "Package manager" ;;
        @groups|/etc/sudoers*|/etc/polkit*|/etc/pam*|/etc/doas*) echo "Permissions" ;;
        /etc/hosts|/etc/NetworkManager/*|/etc/ufw/*|/etc/iptables/*|/etc/nftables*|\
        /etc/samba/*|/etc/ssh/*|/etc/wireguard/*|/etc/resolvconf*|/etc/exports*) echo "Network" ;;
        /usr/local/*)                                      echo "Installed by hand (/usr/local)" ;;
        *)                                                 echo "Other system files" ;;
    esac
}

# Holds a password or key? Then it is listed by name and never copied.
hct_secret() {
    case "$1" in
        *.key|*.pem|*.p12|*.pfx|*.keytab|*/private/*|*[Cc]redential*|*/.cred*|\
        /etc/wireguard/*|/etc/openvpn/*|*/secureboot/*|*/sbctl/*|*passwd|*.psk) return 0 ;;
    esac
    [ -f "$1" ] && [ -r "$1" ] && _hct_is_text "$1" || return 1
    hct_secret_text < "$1"
}
hct_secret_text() {
    head -c 262144 | tr -d '\0' | LC_ALL=C grep -avE '^[[:space:]]*[#;]' | LC_ALL=C grep -aqiE \
        '(^|[^a-z])(password|passwd|passphrase|psk|secret|api[_-]?key|(auth|access)?[_-]?token|private[_-]?key)[[:space:]]*[=:][[:space:]]*[^[:space:]]|BEGIN [A-Z ]*PRIVATE KEY'
}

# Boot loader settings. Usually only root can read /boot.
hct_boot_files() {
    sh -c '
        for f in /boot/refind_linux.conf /boot/EFI/refind/refind.conf /efi/EFI/refind/refind.conf \
                 /boot/loader/loader.conf /boot/loader/entries/*.conf /efi/loader/entries/*.conf \
                 /boot/limine.conf /boot/limine/limine.conf /boot/EFI/limine/limine.conf \
                 /boot/grub/custom.cfg /boot/syslinux/syslinux.cfg; do
            [ -f "$f" ] && [ -r "$f" ] && echo "$f"
        done' 2>/dev/null
}

# In /usr/local, a folder no package knows is one entry, not hundreds of files.
# $1 = sorted list of files and folders packages own
_hct_list_local() {
    find /usr/local -xdev \( -type f -o -type l \) 2>/dev/null | LC_ALL=C awk '
        NR == FNR { owned[$0] = 1; next }
        $0 in owned { next }
        {   n = split($0, part, "/"); cur = "/usr/local"
            for (i = 4; i <= n; i++) {
                cur = cur "/" part[i]
                if (i == n || (i > 4 && !(cur in owned))) {
                    if (!(cur in seen)) { seen[cur] = 1; print cur }
                    break
                }
            }
        }' "$1" -
}

# hc_list_tweaks → category ⇥ path ⇥ state ⇥ package ⇥ secret(0/1)
#   state: modified   a package's file that no longer matches the package
#          added      no package knows this file
#          disabled   linked to /dev/null to switch it off
#          root       only root can look inside; read during the backup
#          info       not a file (services, groups, kernel options)
hc_list_tweaks() {
    # Without pacman there is no way to tell a change from a default.
    command -v pacman >/dev/null 2>&1 || return 0
    local owned found f pkg state sec lib
    owned=$(mktemp); found=$(mktemp)
    local -a libdirs=(/usr/lib/modprobe.d /usr/lib/modules-load.d /usr/lib/sysctl.d
                      /usr/lib/tmpfiles.d /usr/lib/udev/rules.d /usr/lib/environment.d
                      /usr/lib/systemd/system /usr/lib/systemd/user
                      /usr/share/vulkan /usr/share/X11/xorg.conf.d)
    pacman -Qlq 2>/dev/null | LC_ALL=C grep -aE '^/(etc|usr/(local|share/(vulkan|X11)|lib/(modprobe|modules-load|sysctl|tmpfiles|udev|environment|systemd)))' \
        | sed 's:/$::' | LC_ALL=C sort -u > "$owned"

    # 1) config files that differ from the package (pacman keeps the checksums).
    #    Two formats: "MODIFIED<tab>path" (pacman 6) and "path [modified]" (7).
    LC_ALL=C pacman -Qii 2>/dev/null | LC_ALL=C awk '
        /^Name +: /   { pkg = $3 }
        /^MODIFIED\t/ { sub(/^MODIFIED\t/, ""); print $0 "\tmodified\t" pkg; next }
        /\[modified\]$/ {
            sub(/^Backup Files +: */, ""); sub(/^[ \t]+/, ""); sub(/ \[modified\]$/, "")
            print $0 "\tmodified\t" pkg }' >> "$found"

    # 2) files no package owns
    { find /etc -xdev \( -path /etc/ssl -o -path /etc/ca-certificates -o -path /etc/pacman.d/gnupg \) \
          -prune -o -type f -print 2>/dev/null
      for f in "${libdirs[@]}"; do [ -d "$f" ] && find "$f" -xdev -type f 2>/dev/null; done
    } | LC_ALL=C sort -u | LC_ALL=C comm -23 - "$owned" | sed 's/$/\tadded\t-/' >> "$found"

    # 3) things switched off with a link to /dev/null (units: see @services)
    find /etc -xdev -type l -lname /dev/null -not -path '/etc/systemd/system/*' \
        -not -path '/etc/systemd/user/*' 2>/dev/null | sed 's/$/\tdisabled\t-/' >> "$found"

    # 4) installed by hand
    [ -d /usr/local ] && _hct_list_local "$owned" | sed 's/$/\tadded\t-/' >> "$found"

    # 5) Vulkan layers in the home folder, and the library each layer loads
    find "$HOME/.local/share/vulkan" "$HOME/.config/vulkan" -name '*.json' -type f 2>/dev/null \
        | sed 's/$/\tadded\t-/' >> "$found"
    while IFS=$'\t' read -r f _; do
        case "$f" in *vulkan*.json) ;; *) continue ;; esac
        [ -r "$f" ] || continue
        lib=$(grep -oP '"library_path"\s*:\s*"\K[^"]+' "$f" 2>/dev/null | head -1)
        case "$lib" in
            "")  continue ;;
            /*)  ;;
            */*) lib=$(realpath -m "$(dirname "$f")/$lib") ;;
            *)   for f in /usr/local/lib /usr/lib "$HOME/.local/lib"; do
                     [ -f "$f/$lib" ] && { lib="$f/$lib"; break; }
                 done ;;
        esac
        [ -f "$lib" ] || continue
        pacman -Qqo -- "$lib" >/dev/null 2>&1 || printf '%s\tadded\t-\tVulkan layers\n' "$lib"
    done < "$found" > "$found.libs"
    # listed as a layer's library → not again under /usr/local
    cut -f1 "$found.libs" | sort -u > "$found.names"
    awk -F'\t' 'NR==FNR { skip[$0]=1; next } !($1 in skip)' "$found.names" "$found" > "$found.rest"

    # 6) root-only folders that commonly hold tweaks
    for f in /etc/sudoers.d /etc/polkit-1/rules.d /etc/libvirt/qemu; do
        [ -d "$f" ] && [ ! -r "$f" ] && printf '%s\troot\t-\n' "$f" >> "$found.rest"
    done
    # 7) boot loader, kernel options, services, groups
    if [ -d /boot ] && [ ! -r /boot ]; then printf '@boot\troot\t-\n'
    else hct_boot_files | sed 's/$/\tadded\t-/'; fi >> "$found.rest"
    [ -r /proc/cmdline ] && printf '@cmdline\tinfo\t-\n' >> "$found.rest"
    [ -n "$(hct_services)" ] && printf '@services\tinfo\t-\n' >> "$found.rest"
    printf '@groups\tinfo\t-\n' >> "$found.rest"

    cat "$found.rest" "$found.libs" | sort -t$'\t' -u -k1,1 | while IFS=$'\t' read -r f state pkg cat; do
        hct_ignored "$f" && continue
        sec=0; hct_secret "$f" && sec=1
        printf '%s\t%s\t%s\t%s\t%s\n' "${cat:-$(hct_category "$f")}" "$f" "$state" "${pkg:--}" "$sec"
    done | sort -t$'\t' -k1,1 -k2,2
    rm -f "$owned" "$found" "$found".*
}

# Services whose state differs from the default.
hct_services() {
    command -v systemctl >/dev/null 2>&1 || return 0
    local scope
    for scope in --system --user; do
        systemctl "$scope" list-unit-files --no-legend --no-pager 2>/dev/null | awk -v s="${scope#--}" '
            $2 == "enabled"  && $3 != "enabled" { print "enabled   " s "  " $1 }
            $2 == "disabled" && $3 == "enabled" { print "disabled  " s "  " $1 }
            $2 == "masked"                      { print "masked    " s "  " $1 }'
    done
}

hct_label() {
    case "$1" in
        @boot)     echo "Boot loader settings" ;;
        @cmdline)  echo "Kernel options in use" ;;
        @services) echo "Services you switched on or off" ;;
        @groups)   echo "Groups your user is in" ;;
        *)         echo "${1/#$HOME\//\~/}" ;;
    esac
}

# ── showing a change ─────────────────────────────────────────────────────────

# The untouched version of a packaged file, from pacman's download cache.
hct_original() {
    local path="$1" pkg="$2" ver dir f
    command -v bsdtar >/dev/null 2>&1 || return 1
    ver=$(LC_ALL=C pacman -Q "$pkg" 2>/dev/null | awk '{print $2}')
    [ -n "$ver" ] || return 1
    while IFS= read -r dir; do
        for f in "${dir%/}/$pkg-$ver-"*.pkg.tar*; do
            case "$f" in *.sig|*.part) continue ;; esac
            [ -r "$f" ] || continue
            bsdtar -xOqf "$f" "${path#/}" 2>/dev/null && return 0
        done
    done < <(pacman-conf CacheDir 2>/dev/null || echo /var/cache/pacman/pkg)
    return 1
}

_hct_is_text() { [ ! -s "$1" ] || LC_ALL=C grep -qI '' "$1" 2>/dev/null; }

# hc_tweak_text PATH STATE PKG [READABLE-COPY] — the change in readable form
hc_tweak_text() {
    local path="$1" state="$2" pkg="${3:--}" src="${4:-$1}" orig n
    case "$path" in
        @cmdline)  tr ' ' '\n' < /proc/cmdline | grep .; return ;;
        @services) hct_services; return ;;
        @groups)   id -nG "$USER" 2>/dev/null | tr ' ' '\n'; return ;;
        @boot)     echo "Only root can read /boot. It is read during the backup, when your"
                   echo "password is asked for."; return ;;
    esac
    if [ "$state" = "disabled" ]; then
        echo "Switched off: this file is a link to /dev/null, which hides the"
        echo "packaged file of the same name."
        return
    fi
    if [ -d "$src" ] && [ -r "$src" ]; then
        echo "Folder with $(find "$src" -type f 2>/dev/null | wc -l) files:"; echo ""
        (cd "$src" && find . -type f 2>/dev/null | sort | head -200 | sed 's:^\./:  :')
        return
    fi
    if [ ! -r "$src" ]; then
        echo "Only root can read this. It is read during the backup, when your"
        echo "password is asked for."
        return
    fi
    if hct_secret "$src" || hct_secret "$path"; then
        echo "This file holds a password or a key, so its contents are not shown or"
        echo "copied. Set it up again by hand on the new PC."
        return
    fi
    if ! _hct_is_text "$src"; then
        echo "Program or library, $(du -bh "$src" | cut -f1). There is no text to show."
        return
    fi
    if [ "$state" = "modified" ]; then
        orig=$(mktemp)
        if hct_original "$path" "$pkg" > "$orig" && [ -s "$orig" ]; then
            echo "What changed ( - original   + yours ):"; echo ""
            diff -U1 "$orig" "$src" | tail -n +3
            rm -f "$orig"; return
        fi
        rm -f "$orig"
        echo "Package: $pkg. The original isn't in pacman's cache, so this is the"
        echo "whole file without comments:"; echo ""
        grep -vE '^[[:space:]]*([#;]|$)' "$src" | head -400
        return
    fi
    n=$(wc -l < "$src")
    head -400 "$src"
    [ "$n" -gt 400 ] && echo "… $(( n - 400 )) more lines in the saved copy"
    return 0
}

# What to run after adding a file from this category by hand.
hct_after() {
    case "$1" in
        "Drivers & kernel modules") echo "Then: sudo mkinitcpio -P   and reboot" ;;
        "Memory, swap & kernel tuning") echo "Then: sudo sysctl --system   and reboot" ;;
        "Devices (udev)")  echo "Then: sudo udevadm control --reload" ;;
        "Services")        echo "Then: sudo systemctl daemon-reload" ;;
        "Environment variables & limits") echo "Then: log out and back in" ;;
    esac
}
hct_hardware() {     # tied to the machine it came from
    case "$1" in
        "Drivers & kernel modules"|"Boot & disks"|"Display"|"Memory, swap & kernel tuning") return 0 ;;
    esac
    return 1
}

# ── backup: write the report ─────────────────────────────────────────────────

# Everything only root can read, fetched with ONE sudo call. (One call per file
# asked for the password again and again when there is no terminal.)
#   hct_read_as_root INTO FOLDER…     "@boot" = the boot loader's files
# Leaves INTO/files/<path> and INTO/list (path ⇥ permissions ⇥ bytes).
# Root only reads and sends; you write. A cancel can't leave files of root behind.
hct_read_as_root() {
    local into="$1" s f; shift
    mkdir -p "$into/files" && chmod 700 "$into" || return 1
    # shellcheck disable=SC2016
    sudo sh -c '
        cd / || exit 1
        max=$1; shift
        for want; do
            if [ "$want" = @boot ]; then
                for f in boot/refind_linux.conf boot/EFI/refind/refind.conf efi/EFI/refind/refind.conf \
                         boot/loader/loader.conf boot/loader/entries/*.conf efi/loader/entries/*.conf \
                         boot/limine.conf boot/limine/limine.conf boot/EFI/limine/limine.conf \
                         boot/grub/custom.cfg boot/syslinux/syslinux.cfg; do
                    [ -f "$f" ] && printf "%s\0" "$f"
                done
            else
                find "${want#/}" -type f -size "+${max}c" -exec echo "TOOLARGE /{}" \; >&2
                find "${want#/}" -type f ! -size "+${max}c" -print0
            fi
        done | tar -cf - --no-recursion --null -T -
    ' sh "$HCT_MAX_FILE" "$@" 2>"$into/err" | tar -xpf - -C "$into/files" 2>/dev/null
    s=("${PIPESTATUS[@]}")
    find "$into/files" -type f -printf '/%P\t%m\t%s\n' > "$into/list"
    if [ "${s[0]}" -ne 0 ] || [ "${s[1]}" -ne 0 ]; then
        [ -s "$into/list" ] || return 1
        # one file that vanished or can't be read must not cost all the others
        problem "Some system files could not be read: $(grep -aE '^(tar|find): ' "$into/err" | grep -avE 'Exiting with|Error is not' | head -1 | cut -c1-160)"
    fi
    sed -n "s/^TOOLARGE \(.*\)/\1\t644\t$(( HCT_MAX_FILE + 1 ))/p" "$into/err" >> "$into/list"
    chmod -R u+rwX,go-rwx "$into"
}

# _hct_store DEST CATEGORY PATH STATE PKG SECRET [COPY PERM SIZE]
# Copy one file and note it down. COPY = already fetched by hct_read_as_root.
_hct_store() {
    local dest="$1" cat="$2" path="$3" state="$4" pkg="$5" sec="$6" copy="${7:-}"
    local stored="-" perm="${8:--}" size="${9:-}" view max to src="$path"
    HCT_N=$(( HCT_N + 1 )); view="view/$(printf '%04d' "$HCT_N").txt"
    if [ -n "$copy" ]; then
        if hct_secret "$path" || hct_secret "$copy"; then sec=1; fi
    elif [ "${path#@}" = "$path" ]; then
        copy="$path"
        perm=$(stat -c %a "$path" 2>/dev/null || echo 644)
        size=$(du -sb "$path" 2>/dev/null | cut -f1)
    fi
    max=$HCT_MAX_FILE
    case "$cat" in "Vulkan layers"|"Installed by hand"*) max=$HCT_MAX_TREE ;; esac
    if [ -n "$copy" ] && [ -r "$copy" ] && [ "$sec" = 0 ] && [ "$state" != "disabled" ] && [ "${size:-0}" -le "$max" ]; then
        to="$dest/files$path"
        mkdir -p "$(dirname "$to")"
        if [ -d "$copy" ]; then cp -a "$copy" "$to" 2>/dev/null
        else cp --preserve=mode,timestamps "$copy" "$to" 2>/dev/null; fi
        if [ -e "$to" ]; then
            chmod -R u+rwX "$to" 2>/dev/null     # so the report folder can be deleted
            stored="files$path"
        fi
    fi
    [ -f "$dest/$stored" ] && src="$dest/$stored"
    if [ "$sec" = 1 ]; then
        echo "This file holds a password or a key, so it was not copied. Set it up again by hand on the new PC."
    else
        hc_tweak_text "$path" "$state" "$pkg" "$src"
        [ "$stored" = "-" ] && [ "${size:-0}" -gt "$HCT_MAX_FILE" ] && echo "Too large to include in the report."
    fi > "$dest/$view" 2>/dev/null
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$cat" "$path" "$state" "$pkg" "$sec" "$perm" "$stored" "$view" >> "$dest/tweaks.tsv"
}

# hc_backup_tweaks DEST — honours unticked entries ("@tweak:<path>")
hc_backup_tweaks() {
    local dest="$1" list cat path state pkg sec perm size tmp f
    local -a asroot=()
    if ! command -v pacman >/dev/null 2>&1; then
        warn "No pacman here — can't tell your changes from the defaults, skipped"; return 0
    fi
    list=$(mktemp); hc_list_tweaks > "$list"
    HCT_N=0
    mkdir -p "$dest/view"; chmod 700 "$dest"; : > "$dest/tweaks.tsv"
    while IFS=$'\t' read -r cat path state pkg sec <&3; do
        is_excluded "@tweak:$path" && continue
        if [ "$state" = "root" ]; then asroot+=("$path"); continue; fi
        _hct_store "$dest" "$cat" "$path" "$state" "$pkg" "$sec"
    done 3< "$list"
    if [ ${#asroot[@]} -gt 0 ]; then
        tmp="$dest/.root"
        if hct_read_as_root "$tmp" "${asroot[@]}" && [ -f "$tmp/list" ]; then
            # leave out what packages own, in one question instead of one per file
            cut -f1 "$tmp/list" | sort -u > "$tmp/names"
            pacman -Qlq 2>/dev/null | LC_ALL=C grep -aFxf "$tmp/names" > "$tmp/owned"
            while IFS=$'\t' read -r f perm size <&3; do
                grep -qxF -- "$f" "$tmp/owned" && continue
                hct_ignored "$f" && continue
                _hct_store "$dest" "$(hct_category "$f")" "$f" added - 0 "$tmp/files$f" "$perm" "$size"
            done 3< "$tmp/list"
        else
            problem "System tweaks that only root can read (boot loader, sudoers, VMs) are not in the report"
        fi
        rm -rf "$tmp"
        sort -t$'\t' -k1,1 -k2,2 -o "$dest/tweaks.tsv" "$dest/tweaks.tsv"
    fi
    rm -f "$list"
    if [ "$HCT_N" -eq 0 ]; then rm -rf "$dest"; info "No system changes found"; return 0; fi
    hct_write_report "$dest"
    success "$HCT_N system changes written down (never applied on restore)"
}

hct_write_report() {
    local dest="$1" cat path state pkg sec perm stored view last="" after=""
    {
        echo "SYSTEM TWEAKS from $(date '+%-d %B %Y')"
        echo "================================================================"
        echo ""
        echo "System settings on the old PC that differ from a fresh install: changed"
        echo "by you, by the installer, or by a tool you ran. HermitCrab does NOT apply"
        echo "any of them. Pick what you still need and add it by hand."
        echo ""
        echo "Copies of the files are in the 'files' folder next to this report. The"
        echo "sudo commands below work from inside this folder."
        while IFS=$'\t' read -r cat path state pkg sec perm stored view; do
            if [ "$cat" != "$last" ]; then
                [ -n "$after" ] && { echo ""; echo "$after"; }
                last="$cat"; after=$(hct_after "$cat")
                echo ""; echo ""; echo "## $cat"
                hct_hardware "$cat" && echo "   (made for the old PC's hardware, so check before using it on another one)"
            fi
            echo ""
            echo "── $(hct_label "$path")"
            case "$state" in
                modified) echo "   changed file from the package '$pkg'" ;;
                added)    echo "   added, not part of any package" ;;
            esac
            # Boot files name the old PC's disks, and changed package files hold
            # defaults of this PC: edit those, never replace them whole.
            case "$cat:$state:$path" in
                *:/home/*|*:@*) ;;
                *:/etc/sudoers*) echo "   sudo visudo -f '$path'     (add only the lines you need)" ;;
                "Boot & disks":*|*:modified:*)
                    [ "$sec" = 1 ] || echo "   sudo nano '$path'     (add only the lines you need)" ;;
                *)  if [ -d "$dest/$stored" ] && [ "$stored" != "-" ]; then
                        echo "   sudo cp -r 'files$path' '$(dirname "$path")/'"
                    elif [ -f "$dest/$stored" ]; then
                        echo "   sudo install -Dm$perm 'files$path' '$path'"
                    fi ;;
            esac
            sed 's/^/     /' "$dest/$view"
        done < "$dest/tweaks.tsv"
        [ -n "$after" ] && { echo ""; echo "$after"; }
    } > "$dest/SYSTEM-TWEAKS.txt"
}

# ── restore: show the report, change nothing ─────────────────────────────────

# hc_compare_tweaks FOLDER → path ⇥ same|different|missing|unknown
hc_compare_tweaks() {
    local dir="$1" cat path state pkg sec perm stored view st
    while IFS=$'\t' read -r cat path state pkg sec perm stored view; do
        st=unknown
        case "$path" in
            @*) ;;
            *)  if [ "$state" = "disabled" ]; then
                    if [ "$(readlink "$path" 2>/dev/null)" = /dev/null ]; then st=same; else st=different; fi
                elif [ ! -e "$path" ]; then
                    [ -x "$(dirname "$path")" ] || [ ! -e "$(dirname "$path")" ] && st=missing
                elif [ "$stored" != "-" ] && [ -r "$path" ]; then
                    if diff -rq "$dir/$stored" "$path" >/dev/null 2>&1; then st=same; else st=different; fi
                fi ;;
        esac
        printf '%s\t%s\n' "$path" "$st"
    done < "$dir/tweaks.tsv"
}

# Copy the report to the home folder (the pack may be a temporary extract).
# Sets TWEAKS_DIR. Touches nothing outside $HOME.
hc_keep_tweaks() {
    TWEAKS_DIR=""
    [ -s "$1/tweaks.tsv" ] || return 0
    local to="$HOME/HermitCrab-system-tweaks"
    [ -e "$to" ] && to="$to-$(date +%Y%m%d-%H%M%S)"
    cp -a "$1" "$to" 2>/dev/null && TWEAKS_DIR="$to"
}

hc_print_tweaks() {
    [ -n "${TWEAKS_DIR:-}" ] || return 0
    local cat path state rest last="" n st
    local -A now=()
    while IFS=$'\t' read -r path st; do now["$path"]="$st"; done < <(hc_compare_tweaks "$TWEAKS_DIR")
    n=$(wc -l < "$TWEAKS_DIR/tweaks.tsv")
    echo ""
    echo -e "${BOLD}System tweaks from the old PC ($n) — NOT applied, only shown:${NC}"
    while IFS=$'\t' read -r cat path state rest; do
        [ "$cat" != "$last" ] && { echo ""; echo -e "  ${BOLD}$cat${NC}"; last="$cat"; }
        case "${now["$path"]:-unknown}" in
            same)      st="already the same here" ;;
            different) st="different here" ;;
            missing)   st="not on this PC" ;;
            *)         st="" ;;
        esac
        printf '    %-58s %s\n' "$(hct_label "$path")" "$st"
    done < "$TWEAKS_DIR/tweaks.tsv"
    echo ""
    echo -e "  System tweaks report : ${CYAN}$TWEAKS_DIR${NC}"
    echo    "  Open SYSTEM-TWEAKS.txt in there to see each change and how to add it yourself."
}

# =============================================================================
#  AppImages — only where Shelly and the CachyOS Package Installer keep them
# =============================================================================
#   Shelly              ~/.local/bin, or AppImageInstallPath in its config;
#                       records in ~/.config/shelly/appimage-metadata-v2.db (JSON)
#   Package Installer   ~/Applications; its menu entries name the file in
#                       X-CachyOS-PI-AppImage

HC_SHELLY="$HOME/.config/shelly"
HC_LAUNCHERS="$HOME/.local/share/applications"

hc_is_appimage() {
    case "${1,,}" in *.appimage) return 0 ;; esac
    # no extension: AppImages carry "AI" at byte 8, right after the ELF header
    [ "$(head -c 10 "$1" 2>/dev/null | tail -c 2 | tr -d '\0')" = "AI" ]
}

hc_appimage_launchers() {
    local re
    re=$(printf '%s' "$1" | sed 's/[][\.*^$+?(){}|/]/\\&/g')
    grep -lE -- "$re([\"' ;]|\$)" "$HC_LAUNCHERS"/*.desktop 2>/dev/null
}

_hc_desktop_key() {      # first value of KEY in [Desktop Entry]
    awk -v k="$2=" '/^\[/ { on = ($0 == "[Desktop Entry]") } on && index($0, k) == 1 { print substr($0, length(k) + 1); exit }' "$1"
}

# hc_list_appimages → path ⇥ name ⇥ origin(shelly|installer|-) ⇥ launcher files…
hc_list_appimages() {
    local shelly_dir="" f name origin l
    local -a launchers=()
    local shelly_paths installer_paths
    shelly_dir=$(grep -oP '"AppImageInstallPath"\s*:\s*"\K[^"]+' "$HC_SHELLY/config.json" 2>/dev/null | head -1)
    shelly_dir="${shelly_dir/#\~/$HOME}"
    [ -n "$shelly_dir" ] || shelly_dir="${XDG_BIN_HOME:-$HOME/.local/bin}"
    shelly_paths=$(grep -oP '"path"\s*:\s*"\K(\\.|[^"\\])+' "$HC_SHELLY/appimage-metadata-v2.db" 2>/dev/null | sed 's:\\\(.\):\1:g')
    installer_paths=$(sed -n 's/^X-CachyOS-PI-AppImage=//p' "$HC_LAUNCHERS"/*.desktop 2>/dev/null)

    { for f in "$shelly_dir" "$HOME/Applications"; do
          [ -d "$f" ] && find "$f/" -maxdepth 1 -type f 2>/dev/null | sed 's://*:/:g'
      done
      printf '%s\n%s\n' "$shelly_paths" "$installer_paths"
    } | sort -u | while IFS= read -r f; do
        [ -n "$f" ] && [ -f "$f" ] && [ ! -L "$f" ] && hc_is_appimage "$f" || continue
        origin="-"
        grep -qxF -- "$f" <<< "$installer_paths" && origin=installer
        grep -qxF -- "$f" <<< "$shelly_paths" && origin=shelly
        mapfile -t launchers < <(hc_appimage_launchers "$f")
        name=""
        [ ${#launchers[@]} -gt 0 ] && name=$(_hc_desktop_key "${launchers[0]}" Name)
        if [ -z "$name" ]; then name=$(basename "$f"); name="${name%.[aA]pp[iI]mage}"; fi
        printf '%s\t%s\t%s' "$f" "$name" "$origin"
        for l in "${launchers[@]}"; do printf '\t%s' "$l"; done
        printf '\n'
    done
}

# Exact match only: unticking "Your scripts (~/.local/bin)" must not take the
# AppImages in that folder with it.
_hc_unticked() {
    local e
    for e in ${KP_EXCLUDES[@]+"${KP_EXCLUDES[@]}"}; do [ "$e" = "$1" ] && return 0; done
    return 1
}

# hc_backup_appimages DEST
#   DEST/apps/<file name>/{file/…, launchers/, icons/<path below home>, info}
#   DEST/records/shelly/
# Every AppImage found is then excluded, so ~/.local/bin isn't copied twice.
hc_backup_appimages() {
    local dest="$1" list line path name origin d l icon f n=0 shelly=no
    local -a cols=() all=()
    list=$(mktemp); hc_list_appimages > "$list"
    while IFS= read -r line <&3; do
        IFS=$'\t' read -ra cols <<< "$line"
        path="${cols[0]}"; name="${cols[1]}"; origin="${cols[2]}"
        all+=("$path")
        if _hc_unticked "$path"; then skipmsg "Excluded: $name"; continue; fi
        d="$dest/apps/$(basename "$path")"
        [ -e "$d" ] && d="$d-$(( n + 1 ))"
        mkdir -p "$d/file" "$d/launchers" "$d/icons"
        if ! cp -a --reflink=auto "$path" "$d/file/"; then
            problem "AppImage $name could not be copied"; rm -rf "$d"; continue
        fi
        printf 'PATH=%s\nHOME=%s\nNAME=%s\nORIGIN=%s\n' "$path" "$HOME" "$name" "$origin" > "$d/info"
        for l in "${cols[@]:3}"; do
            cp -a "$l" "$d/launchers/"
            icon=$(_hc_desktop_key "$l" Icon)
            case "$icon" in
                "") ;;
                "$HOME"/*) [ -f "$icon" ] && _hc_keep_icon "$icon" "$d/icons" ;;
                */*) ;;
                *)  for f in "$HOME/.local/share/icons"/*/*/apps/"$icon".* "$HOME/.local/share/icons/$icon".* "$HOME/.icons/$icon".*; do
                        [ -f "$f" ] && _hc_keep_icon "$f" "$d/icons"
                    done ;;
            esac
        done
        [ "$origin" = "shelly" ] && shelly=yes
        n=$(( n + 1 ))
        KP_COPIED["$path"]=1
        success "AppImage: $name ($(du -h "$path" | cut -f1))$([ ${#cols[@]} -gt 3 ] && echo ' + menu entry')"
    done 3< "$list"
    rm -f "$list"
    if [ "$shelly" = yes ]; then      # so Shelly still knows and updates them
        mkdir -p "$dest/records/shelly"
        for f in config.json appimage-metadata-v2.db; do
            [ -f "$HC_SHELLY/$f" ] && cp -a "$HC_SHELLY/$f" "$dest/records/shelly/"
        done
    fi
    [ "$n" -eq 0 ] && [ ${#all[@]} -eq 0 ] && info "No AppImages from Shelly or the CachyOS Package Installer"
    KP_EXCLUDES+=(${all[@]+"${all[@]}"})
    return 0
}
_hc_keep_icon() {
    local rel="${1#"$HOME"/}"
    mkdir -p "$2/$(dirname "$rel")" && cp -aL "$1" "$2/$rel"
}

# The old home folder may have another name on the new PC.
_hc_swap_home() {        # FILE OLD_HOME [OLD_PATH NEW_PATH]
    local text; text=$(cat "$1"; printf x); text="${text%x}"
    [ -n "${3:-}" ] && text="${text//"$3"/"$4"}"
    [ -n "$2" ] && [ "$2" != "$HOME" ] && text="${text//"$2/"/"$HOME/"}"
    printf '%s' "$text"
}

hc_restore_appimages() {
    local src="$1" d f old old_home name new l rel n=0 rec
    for d in "$src/apps"/*/; do
        [ -f "$d/info" ] || continue
        f=$(find "$d/file" -maxdepth 1 -type f -print -quit)
        [ -n "$f" ] || continue
        old=$(sed -n 's/^PATH=//p' "$d/info"); old_home=$(sed -n 's/^HOME=//p' "$d/info")
        name=$(sed -n 's/^NAME=//p' "$d/info")
        case "$old" in
            "$old_home"/*) new="$HOME/${old#"$old_home"/}" ;;
            *) if [ -d "$(dirname "$old")" ] && [ -w "$(dirname "$old")" ]; then new="$old"
               else new="$HOME/.local/bin/$(basename "$old")"; fi ;;
        esac
        if [ -e "$new" ]; then
            info "$name is already here, kept: $(_kp_short "$new")"
        else
            mkdir -p "$(dirname "$new")"
            cp -a --reflink=auto "$f" "$new" || { problem "AppImage $name could not be restored"; continue; }
        fi
        chmod u+x "$new"
        mkdir -p "$HC_LAUNCHERS"
        for l in "$d/launchers"/*.desktop; do
            [ -f "$l" ] || continue
            [ -e "$HC_LAUNCHERS/$(basename "$l")" ] && continue
            if [ "$new" = "$HOME/${old#"$old_home"/}" ]; then _hc_swap_home "$l" "$old_home"
            else _hc_swap_home "$l" "$old_home" "$old" "$new"; fi > "$HC_LAUNCHERS/$(basename "$l")"
            chmod 755 "$HC_LAUNCHERS/$(basename "$l")"
        done
        (cd "$d/icons" 2>/dev/null && find . -type f) | while IFS= read -r rel; do
            [ -e "$HOME/$rel" ] && continue
            mkdir -p "$HOME/$(dirname "$rel")"; cp -a "$d/icons/$rel" "$HOME/$rel"
        done
        n=$(( n + 1 ))
        success "AppImage: $name"
    done
    [ "$n" -gt 0 ] || return 0

    for f in config.json appimage-metadata-v2.db; do
        rec="$src/records/shelly/$f"
        [ -f "$rec" ] || continue
        mkdir -p "$HC_SHELLY"
        [ -e "$HC_SHELLY/$f" ] || cp -a "$rec" "$HC_SHELLY/$f"
        if [ -n "$old_home" ] && [ "$old_home" != "$HOME" ] && grep -qF -- "$old_home/" "$HC_SHELLY/$f"; then
            _hc_swap_home "$HC_SHELLY/$f" "$old_home" > "$HC_SHELLY/$f.hc-tmp" && \
                mv "$HC_SHELLY/$f.hc-tmp" "$HC_SHELLY/$f"
        fi
    done

    if ! ldconfig -p 2>/dev/null | grep -q 'libfuse\.so\.2'; then
        if [ "${SKIP_PACKAGES:-no}" != "yes" ] && command -v pacman >/dev/null 2>&1 && \
           ask "Install fuse2? (most AppImages need it to start)"; then
            sudo pacman -S --needed --noconfirm fuse2 && success "fuse2 installed"
        else
            warn "AppImages may need fuse2 to start:  sudo pacman -S fuse2"
        fi
    fi
}

# ── run directly ─────────────────────────────────────────────────────────────
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -uo pipefail
    case "${1:-}" in
        --list-tweaks)    hc_list_tweaks ;;
        --show)           hc_tweak_text "${2:?path}" "${3:-added}" "${4:--}" ;;
        --list-appimages) hc_list_appimages ;;
        --compare)        hc_compare_tweaks "${2:?folder}" ;;
        *) sed -n '3,16p' "$0"; exit 1 ;;
    esac
fi
