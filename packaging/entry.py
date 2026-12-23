"""PyInstaller entry point (the AppImage binary)."""

import os
import sys

# This process has its libraries already; anything it opens (file manager,
# browser) must use the system's own. See sysinfo.system_env for the rest.
_orig = os.environ.get("LD_LIBRARY_PATH_ORIG")
if _orig:
    os.environ["LD_LIBRARY_PATH"] = _orig
else:
    os.environ.pop("LD_LIBRARY_PATH", None)

from hermitcrab.__main__ import main

if __name__ == "__main__":
    sys.exit(main())
