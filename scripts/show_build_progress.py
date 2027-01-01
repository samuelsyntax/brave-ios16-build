"""Keep long compiler output in the artifact and show progress in Actions."""

import re
import sys
import time


PROGRESS = re.compile(r"^\[\d+/\d+\]\s")
IMPORTANT = re.compile(
    r"\[build\]|error:|^error\b|^fatal\b|FAILED:|Build Failure|Build Succeeded|"
    r"Build Success|\*\* BUILD|out of memory|no space left|Traceback|"
    r"^Xcode |minimum iOS|^/dev/disk",
    re.IGNORECASE,
)


last_update = 0.0
for line in sys.stdin:
    now = time.monotonic()
    if IMPORTANT.search(line) or (PROGRESS.match(line) and now - last_update >= 30):
        print(line, end="")
        last_update = now
