#!/usr/bin/env python3
"""Does the runner image's `gh` accept every command the jobs give it?

A program in the image is not enough (check_image.sh, W7): `gh` refuses a flag or
a `--json` field its version does not know before it sends anything, and the job
stops there. The merge train's `plan` would have stopped so on every run: it asked
for a field gh has had since 2.60, and the image holds 2.46.

  image_gh.py --record IMAGE [root]
      Prints, per command the jobs use (job_programs.py --gh), what IMAGE's own gh
      says it accepts: `command<TAB>its flags<TAB>its --json fields`. Asked of that
      gh in a container with no network. check_image.sh --record keeps it as
      .github/runner/image_gh.txt.
  image_gh.py --check RECORD [root]
      Exit 1 naming each command, flag and field a job uses that RECORD's gh does
      not accept. Needs no docker: `blz check` holds the workflows to the committed
      record (tools/lint_gate_workflows.sh W9), and check_image.sh holds a new image
      to its own.

NOT COVERED: what a variable holds (`"${args[@]}"`) — a `--json` list that is not
written out is refused, since nothing could judge it; the value of any other flag;
what GitHub answers (a GraphQL field is GitHub's to know, not gh's); and the
versions of the other programs. An image rebuilt by hand, not by install.sh, is
not the one the record describes.
"""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROBE = r'''
gh --version | head -n 1
for c; do
    printf '\001%s\n' "$c"
    help=$(gh $c --help 2>&1) || true
    printf '%s\n' "$help"
    printf '\002\n'
    case $help in *"--json fields"*) gh $c --json 2>&1 || true ;; esac
done
printf '\003\n'
'''


def calls(root):
    """[(command, what: `--flag`, `-f`, `json:field` or "" for the command itself, where)]"""
    r = subprocess.run([sys.executable, os.path.join(HERE, "job_programs.py"), "--gh", root],
                       capture_output=True, text=True)
    if r.returncode != 0 or not r.stdout.strip():
        sys.exit(f"image_gh: job_programs.py --gh found no gh command (exit {r.returncode}): {r.stderr[-300:]}")
    return [tuple(line.split("\t")) for line in r.stdout.splitlines()]


def record(image, root):
    commands = sorted({c for c, _, _ in calls(root) if "?" not in c})
    r = subprocess.run(["docker", "run", "--rm", "--network", "none", "-e", "GH_TOKEN=none", "--entrypoint", "bash", image,
                        "-c", PROBE, "probe"] + commands, capture_output=True, text=True)
    if r.returncode != 0 or not r.stdout.endswith("\003\n"):
        sys.exit(f"image_gh: the probe did not run to its end in {image}: {r.stderr[-300:]}")
    version, *parts = r.stdout[:-2].split("\001")
    print(f"# What the runner image's gh accepts ({version.strip()}), for each command the jobs give it:")
    print("# command<TAB>its flags<TAB>its --json fields. Written by check_image.sh --record (image_gh.py),")
    print("# which install.sh runs on the image it built; tools/lint_gate_workflows.sh W9 fails on a command,")
    print("# flag or field a switched job uses that is not here.")
    for part in parts:
        command, rest = part.split("\n", 1)
        said, fields = rest.split("\002\n", 1)
        # An unknown subcommand's help is its parent's: the usage line says whose it is.
        if not re.search(rf"(?m)^\s+gh {re.escape(command)}(?:\s|$)", said):
            continue
        flags = set()
        for m in re.finditer(r"(?m)^\s+(?:(-\w), |\s+)(--[\w-]+)", said):
            flags |= {f for f in m.groups() if f}
        names = re.findall(r"(?m)^  (\w+)$", fields)
        print(f"{command}\t{' '.join(sorted(flags))}\t{' '.join(sorted(names))}")


def check(path, root):
    accepts, version = {}, ""
    with open(path) as f:
        for line in f:
            if line.startswith("#"):
                m = re.search(r"\((gh version [^)\s]+)", line)
                version = version or (m.group(1) if m else "")
            elif line.strip():
                command, flags, fields = line.rstrip("\n").split("\t")
                accepts[command] = set(flags.split()) | {f"json:{n}" for n in fields.split()} | {""}
    bad = []
    for command, what, where in calls(root):
        if "?" in command or what == "json:?":
            bad.append(f"`gh {command}{' --json' if what else ''}` in {where}: what it asks is not written out, so no check can judge it")
        elif command not in accepts:
            if not what:
                bad.append(f"`gh {command}` in {where}: the recorded image's gh has no such command, or none was recorded")
        elif what not in accepts[command]:
            name = f"the --json field {what[5:]}" if what.startswith("json:") else what
            bad.append(f"`gh {command}` in {where}: the runner image's gh ({version or 'version not recorded'}) does not know {name}")
    for b in bad:
        print(b)
    return 1 if bad else 0


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4) or sys.argv[1] not in ("--record", "--check"):
        sys.exit("usage: image_gh.py --record IMAGE [root] | --check RECORD [root]")
    top = os.path.abspath(sys.argv[3] if len(sys.argv) > 3 else os.path.join(HERE, "..", ".."))
    sys.exit(record(sys.argv[2], top) if sys.argv[1] == "--record" else check(sys.argv[2], top))
