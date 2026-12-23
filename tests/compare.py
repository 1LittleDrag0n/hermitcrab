"""compare.py OLD-HOME NEW-HOME: lists every file a full trip lost, changed or misplaced."""
import os, stat, subprocess, sys, tempfile

old, new = sys.argv[1:3]
NOT_MOVED = (                      # on purpose
    ".config/kdeconnect",          # the identity of the old PC
    ".gnupg", ".cache", ".local/state/hermitcrab",
    "Documents", "Projects",       # your own files, said clearly in the app
)
SAVED_PASSWORDS = ("logins.json", "key4.db", "Login Data")


def tar_keeps_absolute_links() -> bool:
    """Some systems' tar turns links that lead outside into plain files."""
    with tempfile.TemporaryDirectory() as t:
        os.makedirs(f"{t}/a"), os.makedirs(f"{t}/b"), os.symlink("/etc/hostname", f"{t}/a/l")
        subprocess.run(f"tar -C {t}/a -cf - . | tar -C {t}/b -xf -", shell=True, stderr=subprocess.DEVNULL)
        return os.path.islink(f"{t}/b/l")


ABS = tar_keeps_absolute_links()
for d, ds, fs in os.walk(old):
    for n in fs + [x for x in ds if os.path.islink(f"{d}/{x}") or not os.listdir(f"{d}/{x}")]:
        a = f"{d}/{n}"; rel = os.path.relpath(a, old); b = f"{new}/{rel}"
        if rel.startswith(NOT_MOVED) or n in SAVED_PASSWORDS or stat.S_ISSOCK(os.lstat(a).st_mode):
            continue
        if not os.path.lexists(b):
            print("missing:", rel)
        elif os.path.islink(a):
            if (ABS or not os.readlink(a).startswith("/")) and \
                    (not os.path.islink(b) or os.readlink(a) != os.readlink(b)):
                print("link differs:", rel)
        elif os.path.isfile(a):
            x, y = open(a, "rb").read(), open(b, "rb").read()
            if x.replace(f"{old}/".encode(), f"{new}/".encode()) != y:
                print("differs:", rel)
            if (os.stat(a).st_mode ^ os.stat(b).st_mode) & 0o777:
                print("permissions differ:", rel)
for d, ds, fs in os.walk(new):
    for n in fs:
        rel = os.path.relpath(f"{d}/{n}", new)
        if not os.path.lexists(f"{old}/{rel}") and not rel.startswith(
                ("kde-restore", "HermitCrab", ".gnupg", ".cache", ".local/state/hermitcrab")):
            print("in the wrong place:", rel)
