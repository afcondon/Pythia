#!/usr/bin/env python3
"""The foreign-file lane: where purepy finds a module's Python foreign.

The corpus in test-suite/ is FFI-free, so it can only ever reach the built-in
shims. This lane holds the rest of ADR-0006, on a small program whose foreigns
have a JavaScript and a Python side, so that every run is compared with Node:

  - a `.py` beside the `.purs` is found, and wins over `ffi-py/`;
  - `ffi-py/` still serves a module that has none, helper files included;
  - a library's foreign travels with it, both as a package of the same
    workspace and in the layout a registry package is installed in
    (`.spago/p/<name>-<version>/src/...`);
  - a user's file replaces a built-in shim of the same module;
  - a foreign that Main reaches and nothing supplies stops purepy, also when an
    earlier build left a copy in the output directory; one that Main does not
    reach does not.

Everything is built in a scratch directory, so nothing here can pass on what
an earlier run left behind.

Usage: run.py [--backend-py]     inside the repo's Nix shell. The flag also
runs the program through the optimizer lane; backend-py must be built.
"""

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent

EXPECTED = """\
TEST beside: beside the module
TEST beside-curried: 5
TEST fallback: FFI-PY
TEST packaged: hello from the library, program!
"""

failures = []


def check(what, ok, detail=""):
    print(f"  {'ok  ' if ok else 'FAIL'} {what}")
    if not ok:
        failures.append(what)
        for line in str(detail).strip().splitlines()[-12:]:
            print(f"         {line}")


def run(cwd, *cmd):
    return subprocess.run([str(c) for c in cmd], cwd=cwd,
                          capture_output=True, text=True)


def must(cwd, *cmd):
    r = run(cwd, *cmd)
    if r.returncode != 0:
        sys.exit(f"{' '.join(map(str, cmd[:3]))} failed ({r.returncode}) "
                 f"in {cwd}\n{r.stdout}{r.stderr}")
    return r.stdout


def program_output(cwd, *cmd):
    r = run(cwd, *cmd)
    return r.stdout if r.returncode == 0 else f"exit {r.returncode}\n{r.stdout}{r.stderr}"


def on_node(work):
    return program_output(work, "node", "--input-type=module", "-e",
                          'import("./output/Main/index.js").then(m => m.main())')


def on_python(work):
    return program_output(work, sys.executable, "-B", "output-py")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--backend-py", action="store_true")
    args = ap.parse_args()

    purepy_bin = must(ROOT, "stack", "exec", "which", "purepy").strip()

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp).resolve()

        def purepy(work, out="output-py"):
            return run(work, purepy_bin, "output", out)

        def compile_and_run(work, label):
            r = purepy(work)
            check(f"{label}: purepy succeeds", r.returncode == 0, r.stdout + r.stderr)
            js, py = on_node(work), on_python(work)
            check(f"{label}: Node prints what is expected", js == EXPECTED, js)
            check(f"{label}: Python prints the same", py == js, py)

        # 1. A program and a library, two packages of one workspace.
        work = tmp / "workspace"
        shutil.copytree(HERE, work, ignore=shutil.ignore_patterns(
            ".spago", "output", "output-py", "run.py", "__pycache__"))
        must(work, "spago", "build")
        sources = must(work, "spago", "sources", "-p", "foreign-files").split()
        must(work, "purs", "compile", "--codegen", "corefn,js", *sources)
        compile_and_run(work, "workspace")

        # The optimizer lane takes every foreign from purepy's output, so it
        # inherits the rule. Its README's three copies, plus this program's
        # own helper file, which only purepy copies by itself.
        if args.backend_py:
            must(ROOT / "backend-py", "node", "run.mjs", "--corefn-dir",
                 work / "output", "--output-dir", work / "output-opt",
                 "--main", "Main")
            for f in [work / "output-py/_purepy_runtime.py",
                      work / "output-py/shouting_helper.py",
                      *(work / "output-py").glob("*_foreign.py")]:
                shutil.copy(f, work / "output-opt")
            py = program_output(work / "output-opt", sys.executable, "-B", "entrypoint.py")
            check("workspace, through backend-py: Python prints the same",
                  py == EXPECTED, py)

        # 2. The same library as spago installs a registry package: only what
        # is under .spago/p/, with no trace of where it was written.
        work2 = tmp / "installed"
        work2.mkdir()
        for d in ("src", "ffi-py"):
            shutil.copytree(work / d, work2 / d)
        shutil.copytree(work / ".spago/p", work2 / ".spago/p")
        package = work2 / ".spago/p/packaged-greeting-1.0.0"
        shutil.copytree(work / "library/src", package / "src")
        installed = [s for s in sources if not s.startswith("library/")]
        if len(installed) == len(sources):
            sys.exit(f"spago sources names no library/ path: {sources}")
        must(work2, "purs", "compile", "--codegen", "corefn,js", *installed,
             ".spago/p/packaged-greeting-1.0.0/src/**/*.purs")
        compile_and_run(work2, "installed")

        # 3. The negative control. The output directory still holds the copy
        # the run above made; it must not be mistaken for a supplied file.
        shim = package / "src/Packaged/Greeting.py"
        text = shim.read_text()
        shim.unlink()
        for label, out in (("over an earlier build", "output-py"),
                           ("into an empty directory", "output-fresh")):
            r = purepy(work2, out)
            said = r.stdout + r.stderr
            check(f"a missing foreign stops purepy, {label}", r.returncode == 1, said)
            check("  and it names the module and both places it looked",
                  all(s in said for s in (
                      "Packaged.Greeting",
                      ".spago/p/packaged-greeting-1.0.0/src/Packaged/Greeting.py",
                      "ffi-py/Packaged_Greeting_foreign.py")), said)
            check("  and does not name the module Main does not reach",
                  "Local.Unreached" not in said, said)

        # With no Main there is no telling what a program will reach, so a
        # missing foreign is reported and does not stop the build.
        aside = tmp / "Main-corefn"
        shutil.move(work2 / "output/Main", aside)
        r = purepy(work2, "output-library")
        said = r.stdout + r.stderr
        check("with no Main, a missing foreign is a warning",
              r.returncode == 0 and "Warning: Packaged.Greeting" in said, said)
        shutil.move(aside, work2 / "output/Main")

        shim.write_text(text)
        compile_and_run(work2, "installed, the file put back")

        # 4. Precedence. With no file beside it, a module takes ffi-py/'s.
        (work2 / "src/Local/Beside.py").unlink()
        purepy(work2)
        py = on_python(work2)
        check("ffi-py/ serves a module with no file beside it",
              py == EXPECTED.replace("beside the module", "ffi-py"), py)

        # A user's file replaces a built-in shim, by either route (the hazard
        # ADR-0006 records). Data.Unit has a built-in one.
        out = work2 / "output-py/Data_Unit_foreign.py"
        builtin = out.read_text()
        by_ffi, beside = "unit = None  # by ffi-py\n", "unit = None  # beside\n"
        check("Data.Unit has a built-in shim to replace",
              "unit" in builtin and builtin not in (by_ffi, beside), builtin)
        (work2 / "ffi-py/Data_Unit_foreign.py").write_text(by_ffi)
        purepy(work2)
        check("a file in ffi-py/ replaces a built-in shim",
              out.read_text() == by_ffi, out.read_text())
        [unit] = (work2 / ".spago/p").glob("prelude-*/src/Data/Unit.purs")
        unit.with_suffix(".py").write_text(beside)
        purepy(work2)
        check("a file beside the module replaces both",
              out.read_text() == beside, out.read_text())

    if failures:
        print(f"foreign files: {len(failures)} checks FAILED")
        sys.exit(1)
    print("foreign files: ALL CHECKS HOLD")


if __name__ == "__main__":
    main()
