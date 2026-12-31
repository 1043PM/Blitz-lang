#!/usr/bin/env bash
# The versions that `blz install` selects, over random small registries, against a
# plain reference. Where no package needs itself through others there is one
# selection that stays: names are settled in the order of their needs, each at the
# highest version that the ones before it ask for. The compiler has to come to it
# from any lock and whatever was fetched first, and over its own lock ask for
# nothing else. Where names need each other in a circle, what it answers has to be
# one of the selections that stay, all of them tried here, or what 0.13.0 selects: the
# highest version that any package seen asks for, less what nothing selected needs
# (#2205). Over its own lock a mirror that hides packages or has others gets an error or
# what the lock pins, and never another selection.
#   api_test_pkg_plan_random.sh <blitzc> [<registries>]
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_plan.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
cd "$DIR"
python3 - "$BLITZC" "${2:-60}" <<'PY'
import collections, itertools, os, random, re, shutil, subprocess, sys
blitzc, registries = sys.argv[1], int(sys.argv[2])
line = ".".join(re.search(r"(\d+)\.(\d+)", subprocess.run([blitzc, "--version"], capture_output=True, text=True).stdout).groups())
FETCHED = os.path.join(".blitz", "tmp", "manifests")  # of the project, which is in $DIR
os.makedirs(FETCHED)
text = lambda v: "%d.%d.0" % v

def manifest(name, version, needs):
    return f'[package]\nname = "{name}"\nversion = "{version}"\nblitz = "{line}"\n\n[deps]\n' + "".join(f'{n} = "{text(v)}"\n' for n, v in needs)

def raised(low, n, v):
    """A version asked for, or the locked one where that is the least."""
    return max(v, low[n]) if n in low and low[n][0] == v[0] else v

def asked(root, reg, chosen, low={}):
    """What the project and the selected versions ask for: the highest of each name, or None where two units meet."""
    top = {}
    for n, v in itertools.chain(root, *(reg[c] for c in chosen.items())):
        if n in top and top[n][0] != v[0]: return None
        v = raised(low, n, v)
        top[n] = max(v, top.get(n, v))
    return top

def reached(root, reg, chosen):
    seen, todo = set(), [n for n, _ in root]
    while todo:
        n = todo.pop()
        if n in seen or n not in chosen: continue
        seen.add(n); todo += [m for m, _ in reg[n, chosen[n]]]
    return seen

def the_one(root, reg, order):
    """No circle: settle the names in the order of their needs."""
    chosen = {}
    for name in order:
        asks = [v for n, v in itertools.chain(root, *(reg[c] for c in chosen.items())) if n == name]
        if len({v[0] for v in asks}) > 1: return None
        if asks: chosen[name] = max(asks)
    return chosen

def all_that_stay(root, reg, names, versions):
    out = []
    for pick in itertools.product([None] + versions, repeat=len(names)):
        chosen = {n: v for n, v in zip(names, pick) if v}
        if asked(root, reg, chosen) == chosen and reached(root, reg, chosen) == set(chosen): out.append(chosen)
    return out

def highest(root, reg, low={}):
    """What 0.13.0 selects, less what nothing selected needs; None where two units meet."""
    known = set()
    while True:
        top, seen, todo = {}, set(), list(root)
        while todo:
            n, v = todo.pop()
            v = raised(low, n, v)
            c = n, v
            if n in top and top[n][0] != v[0]: return None
            top[n] = max(v, top.get(n, v))
            if c in seen: continue
            seen.add(c)
            if c in known: todo += reg[c]
        lack = set(top.items()) - known
        if not lack: return {n: v for n, v in top.items() if n in reached(root, reg, top)}
        known |= lack

def holds(root, reg, locked):
    """What holds of a lock: blitz.toml doesn't rule it out, and it or another that holds names that version, and none a higher one."""
    over = lambda a, b: a[0] != b[0] or a > b
    part = {n: v for n, v in locked.items() if not any(m == n and over(w, v) for m, w in root)}
    while True:
        near = reached(root, reg, part)
        said = list(root) + [need for n in near for need in reg[n, part[n]]]
        stay = {n: v for n, v in part.items() if n in near and (n, v) in said and not any(m == n and over(w, v) for m, w in said)}
        if stay == part: return part
        part = stay

def lock(chosen, root=None):
    """With @root, the line on what blitz.toml asked for."""
    if not chosen:
        if os.path.exists("blitz.lock"): os.remove("blitz.lock")
        return
    with open("blitz.lock", "w") as f:
        if root: f.write("# blitz.toml asked for: " + ", ".join(f"{n} {text(v)}" for n, v in sorted(root)) + "\n")
        for n, v in chosen.items(): f.write(f'[{n}]\nversion = "{text(v)}"\nsha256 = "{"ab" * 32}"\nsource = "x"\n\n')
        f.write("[end]\n")

def plan(rng, root, reg, noise, hidden=()):
    """What the compiler selects, given what it asks for in a random order; (selection or its error, all that it asked for)."""
    shutil.rmtree(FETCHED); os.mkdir(FETCHED)
    with open("blitz.toml", "w") as f: f.write(manifest("app", "0.1.0", root))
    def give(c):
        if c in hidden:
            with open(f"{FETCHED}/{c[0]}-{text(c[1])}.unread", "w") as f: f.write(f"{c[0]}\t{text(c[1])}\tgone {c[0]}-{text(c[1])}\n  here {c[0]}-{text(c[1])}")
            return
        with open(f"{FETCHED}/{c[0]}-{text(c[1])}.toml", "w") as f: f.write(manifest(c[0], text(c[1]), reg[c] + own.get(c, [])))
    for c in noise: give(c)
    needed = []
    for _ in range(300):
        p = subprocess.run([blitzc, "pkg", "plan", "."], capture_output=True, text=True)
        rows = [r.split("\t") for r in p.stdout.splitlines()]
        read = lambda kind: [(r[1], tuple(map(int, r[2].split(".")[:2]))) for r in rows if r[0] == kind]
        if p.returncode: return p.stdout + p.stderr, needed
        need = read("need")
        if not need: return dict(read("resolved")), needed
        for c in rng.sample(need, rng.randint(1, len(need))): give(c); needed.append(c)
    return "it asks for ever", needed

count, wrong = collections.Counter(), 0
def bad(seed, what):
    global wrong
    wrong += 1
    if wrong < 9: print(f"FAIL: seed {seed}: {what}")

for seed in range(registries):
    rng = random.Random(seed)
    names = rng.sample(["aaa", "bbb", "ccc", "ddd", "eee"], rng.randint(3, 5))
    versions = rng.choice([[(1, 0), (1, 1), (1, 2)], [(1, 0), (1, 1), (1, 2)], [(1, 0), (1, 1), (2, 0)]])
    circles, often = seed % 3 == 0, rng.choice([.2, .4, .7])
    reg = {(n, v): [(m, rng.choice(versions)) for k, m in enumerate(names) if (k > i or circles and k != i) and rng.random() < often]
           for i, n in enumerate(names) for v in versions}
    # A need of a package for itself, of any version, counts for nothing.
    own = {c: [(c[0], rng.choice(versions))] for c in reg if seed % 4 == 1 and rng.random() < .5}
    project = lambda: [(n, rng.choice(versions)) for n in sorted(rng.sample(names, rng.randint(1, 3)))]
    noise = lambda: rng.sample(sorted(reg), rng.randint(0, len(reg) // 2))
    held, was = {}, None
    for step in ("first", "edited", "edited again"):
        root = project()
        lock(held, was)
        got, _ = plan(rng, root, reg, noise())
        stay = all_that_stay(root, reg, names, versions)
        gave_up = isinstance(got, str)
        if gave_up and "N002" not in got: bad(seed, f"{step}: {got}")
        if circles:
            # Over a lock with its line the locked versions are the least, unless less is asked for.
            low = held if was and all(dict(root).get(n, (0, 0)) >= v for n, v in was) else {}
            high = highest(root, reg, low)
            stays = not gave_up and (got in stay or low and asked(root, reg, got, low) == got and reached(root, reg, got) == set(got))
            count["circles: " + ("over its line: " if low else "") + ("two units meet" if gave_up else "one that stays" if stays else "the highest")] += 1
            if gave_up and high is not None: bad(seed, f"{step}: {root} over {held} is refused, and {high} is the highest: {got}")
            if not gave_up and not stays and got != high: bad(seed, f"{step}: {root} over {held} selected {got}; {stay} stay, and the highest is {high}")
            if not gave_up and any(n in low and low[n][0] == v[0] and v < low[n] for n, v in got.items()): bad(seed, f"{step}: {root} over {held} lowers one: {got}")
        else:
            want = the_one(root, reg, names)
            count["one: " + ("two units meet" if want is None else "selected")] += 1
            if want is not None and stay != [want]: bad(seed, f"the references differ: {want}, {stay}")
            if want is None and not gave_up: bad(seed, f"{step}: {root} selected {got}, where two units meet")
            # (Two units may meet at a version that loses in the end.)
            if want is not None and gave_up: count["one: refused at a version that loses"] += 1
            if want is not None and not gave_up and got != want: bad(seed, f"{step}: {root} over {held} selected {got}, want {want}")
        hidden = set(rng.sample(sorted(reg), rng.randint(1, len(reg) // 2)))
        blind, _ = plan(rng, root, reg, noise(), hidden=hidden)
        if isinstance(blind, str):
            told = "error\tgone " in blind
            count["a mirror hides some: " + ("told" if told else "refused as without")] += 1
            if told and not re.search(r"^error\tgone ([a-z]+-[0-9.]+)\nerror\t  here \1$", blind, re.M): bad(seed, f"{step}: not the whole reason: {blind}")
            # Without a lock, what is refused for a hidden package needs it.
            if not circles and not held and want is not None and "error\tgone " in blind and not hidden & set(want.items()): bad(seed, f"{step}: {root} without {hidden}: {blind}, and {want} is all there")
        elif blind not in stay and not circles or hidden & set(blind.items()): bad(seed, f"{step}: {root} without {hidden} selected {blind}")
        else: count["a mirror hides some: selected"] += 1
        if gave_up: held = {}; continue
        # As the install writes it: with the line where nothing names one of the versions.
        held, was = got, root if holds(root, reg, got) != got else None
        lock(held, was)
        again, needed = plan(rng, root, reg, noise())
        if again != got: bad(seed, f"{step}: over its own lock {again}, and it was {got}")
        if not set(needed) <= set(got.items()): bad(seed, f"{step}: over its own lock it asked for {set(needed) - set(got.items())}")
        for _ in range(2):
            hidden = set(rng.sample(sorted(reg), rng.randint(1, len(reg) // 2)))
            lies = {c: reg[c] if held.get(c[0]) == c[1] else [(m, rng.choice(versions)) for m in names if m != c[0] and rng.random() < .4] for c in reg}
            blind, _ = plan(rng, root, lies, noise(), hidden=hidden)
            count["over its own lock a mirror hides some: " + ("told" if isinstance(blind, str) else "as locked")] += 1
            if isinstance(blind, str) and not ("error\tgone " in blind and hidden & set(held.items())): bad(seed, f"{step}: over its own lock without {hidden}: {blind}")
            if not isinstance(blind, str) and blind != held: bad(seed, f"{step}: A MIRROR MOVES THE SELECTION: {root} over {held} without {hidden}: {blind}")
        # The author lowers one that is gone: as with a mirror that has it. (In a circle
        # it may be selected again without its needs, and then it is told; and where no
        # selection stays, what it alone asked for doesn't count.)
        for n, v in root:
            if v == versions[0] or held[n] != v: continue
            lowered = [(m, versions[0] if m == n else w) for m, w in root]
            honest, _ = plan(rng, lowered, reg, [])
            if isinstance(honest, str) or honest.get(n) == v: continue
            gone, _ = plan(rng, lowered, reg, [], hidden={(n, v)})
            told = circles and isinstance(gone, str) and "error\tgone " in gone
            count["lowered, and the old one is gone: " + ("told" if told else "installed")] += 1
            if gone != honest and not told and not (circles and gone == highest(lowered, {**reg, (n, v): []})): bad(seed, f"{step}: {lowered} over {held}, and {n} {text(v)} is gone: {gone}, want {honest}")
        lost = rng.choice(sorted(held))
        if len(held) > 1:
            lock({n: v for n, v in held.items() if n != lost}, was)
            cut, _ = plan(rng, root, reg, [])
            if was:
                count["a lost pin, over its line: refused"] += 1
                if not isinstance(cut, str) or "doesn't pin it" not in cut: bad(seed, f"{step}: the lock lost {lost}, and has its line: {cut}")
                continue
            needs = [c for c in holds(root, reg, {k: v for k, v in held.items() if k != lost}).items() if lost in dict(reg[c])]
            count["a lost pin: " + ("refused" if needs else "a new dependency")] += 1
            if bool(needs) != (isinstance(cut, str) and f"needs '{lost}', and the lock doesn't pin it" in cut): bad(seed, f"{step}: the lock lost {lost}, needed by {needs}: {cut}")
print(dict(count))
print(f"FAILED: {wrong} wrong" if wrong else "PASS")
sys.exit(wrong > 0)
PY
