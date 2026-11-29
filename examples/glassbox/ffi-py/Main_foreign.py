# The example's own FFI: file IO and argv. Library calls only.
import os
import sys


def machineNames(directory):
    return lambda: sorted(f[:-5] for f in os.listdir(directory) if f.endswith(".json"))


def readText(path):
    def eff():
        with open(path, encoding="utf-8", newline="") as f:
            return f.read()
    return eff


def writeText(path):
    def with_content(content):
        def eff():
            with open(path, "w", encoding="utf-8", newline="") as f:
                f.write(content)
        return eff
    return with_content


def arg(i):
    return lambda: sys.argv[i + 1]
