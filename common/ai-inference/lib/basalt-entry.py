#!/usr/bin/env python3
# Drop cached pages for the mounted model packs before Basalt measures free RAM.
# Mistral's expert tier sizes itself from MemFree, so model files left in page
# cache by earlier starts can push experts onto the SSD tier.
import os
import sys


def evict(path):
    try:
        fd = os.open(path, os.O_RDONLY)
    except OSError:
        return
    try:
        os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
    except OSError:
        pass
    finally:
        os.close(fd)


args = sys.argv[1:]
if args and args[0] == "--evict-page-cache":
    args = args[1:]
    try:
        model = args[args.index("--model") + 1]
    except (ValueError, IndexError):
        model = None
    if model is not None:
        directory = os.path.dirname(model)
        try:
            names = os.listdir(directory)
        except OSError:
            names = []
        for name in names:
            if name.endswith(".basalt"):
                evict(os.path.join(directory, name))
        if model not in [os.path.join(directory, n) for n in names]:
            evict(model)

os.execv("/opt/basalt/bin/basalt", ["/opt/basalt/bin/basalt"] + args)
