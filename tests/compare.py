"""compare.py OLD-HOME NEW-HOME: lists every file a full trip lost, changed or misplaced."""
import filecmp, os, stat, subprocess, sys, tempfile

old, new = (os.fsencode(p) for p in sys.argv[1:3])         # names can be any bytes
NOT_MOVED = tuple(os.fsencode(p) for p in (                      # on purpose
    ".config/kdeconnect",          # the identity of the old PC
    ".gnupg", ".cache", ".local/state/hermitcrab",
    "Documents", "Projects",       # your own files, said clearly in the app
    "dotfiles", ".local/share/containers/storage",
    ".local/share/applications/broken.desktop", ".local/share/applications/gone.desktop",
))
SAVED_PASSWORDS = (b"logins.json", b"key4.db", b"Login Data")


def tar_keeps_absolute_links() -> bool:
    """Some systems' tar turns links that lead outside into plain files."""
    with tempfile.TemporaryDirectory() as t:
        os.makedirs(f"{t}/a"), os.makedirs(f"{t}/b"), os.symlink("/etc/hostname", f"{t}/a/l")
        subprocess.run(f"tar -C {t}/a -cf - . | tar -C {t}/b -xf -", shell=True, stderr=subprocess.DEVNULL)
        return os.path.islink(f"{t}/b/l")


def say(what: str, rel: bytes) -> None:
    print(what, repr(os.fsdecode(rel))[1:-1].encode("ascii", "backslashreplace").decode())


ABS = tar_keeps_absolute_links()
for d, ds, fs in os.walk(old):
    for n in fs + [x for x in ds if os.path.islink(os.path.join(d, x)) or not os.listdir(os.path.join(d, x))]:
        a = os.path.join(d, n); rel = os.path.relpath(a, old); b = os.path.join(new, rel)
        if rel.startswith(NOT_MOVED) or n in SAVED_PASSWORDS or stat.S_ISSOCK(os.lstat(a).st_mode) or not os.access(a, os.R_OK | os.X_OK if os.path.isdir(a) else os.R_OK) and not os.path.islink(a):
            continue
        if not os.path.lexists(b):
            say("missing:", rel)
        elif os.path.islink(a):
            if (ABS or not os.readlink(a).startswith(b"/")) and \
                    (not os.path.islink(b) or os.readlink(a) != os.readlink(b)):
                say("link differs:", rel)
        elif os.path.isfile(a) and not os.path.isfile(b):
            say("not a file:", rel)
        elif os.path.isfile(a):
            if os.path.getsize(a) > 50_000_000:
                if not filecmp.cmp(a, b, shallow=False):
                    say("differs:", rel)
                if os.stat(b).st_blocks > os.stat(a).st_blocks * 2 + 2048:
                    say("holes were filled, takes far more room:", rel)
                continue
            x, y = open(a, "rb").read(), open(b, "rb").read()
            if x.replace(old + b"/", new + b"/") != y:
                say("differs:", rel)
            if (os.stat(a).st_mode ^ os.stat(b).st_mode) & 0o777:
                say("permissions differ:", rel)
for d, ds, fs in os.walk(new):
    for n in fs:
        rel = os.path.relpath(os.path.join(d, n), new)
        if not os.path.lexists(os.path.join(old, rel)) and not rel.startswith(
                (b"kde-restore", b"HermitCrab", b".gnupg", b".cache", b".local/state/hermitcrab")):
            say("in the wrong place:", rel)
