#!/usr/bin/env python3
"""lint_pr_body.py — a pull request's description has the project's shape.

WHY
    The commit-msg hook (tools/hooks/commit-msg) asks every code commit the four
    questions of Golden Rule #8, but the pull request is where a reviewer reads
    the answers, and nothing asked them of its description: a worker that did
    not know the convention opened pull requests with no defect, no "where it
    would be wrong", no measurement and no cost, and with its closing lines at
    the top. This is the deterministic half for the description. It runs on
    every pull request (.github/workflows/pr-shape.yml, re-run on `edited`) and
    in the merge train before any gate (.github/scripts/merge_train.sh), with
    master's copy of this file, so a labelled pull request cannot skip it or
    rewrite it.

WHAT A DESCRIPTION MUST HAVE
    A pull request touching a path the commit-msg hook covers (src/ std/ lib/
    tools/ bin/ blitz.sh — the hook's own list, asked of it with --is-code):

      defect     what was wrong — the defect, not the symptom
      rule       the rule the change implements
      wrong      why it is right, and where it would be wrong
      measured   both directions, measured — with at least one number
      costs      the costs, named — with at least one number
      verdict    a `Fix-shape: rule` / `Fix-shape: patch DEBT(<slug>)` line,
                 judged by the hook itself (--check-verdict), against the
                 ROADMAP of the pull request's own tree. A verdict is a line
                 that is one (bare, or one code span, after a list marker or a
                 bold question); each stated is judged; one mentioned inside a
                 sentence is not a verdict
      limits     each limit with its verdict, or that there is none. A limit is
                 what the change leaves out, or what it says cannot happen. Each
                 is a line of its own, outside fenced code, in one of these
                 four forms and no other (the kind of dash, emphasis, case and a
                 last period are not judged):

                   Limits: none
                   Limit: proven by <where> — <the limit>
                   Limit: choice, costs <cost> — <the limit>
                   Limit: not achieved yet — <the limit>

                 <where> holds an issue (#N), a research note (R<NN>), a URL or a
                 path; whether anything is there is not checked;
                 <cost> holds a number. A limit stated in prose alone is not
                 looked for: no list of words tells one from ordinary text

    Any other pull request (docs, tests, workflows) has the lighter shape:
    80 characters of prose saying what changed.

    Every pull request, whatever it touches:

      closing    a closing keyword appears only in the final paragraph —
                 trailer lines (`Escape: …`), `Refs #N` lines and the
                 `🤖 Generated with` line after it do not count as paragraphs
      negated    no closing keyword is negated ("does not close #N",
                 "doesn't fix #N"): GitHub closes the issue all the same

    The closing keywords are GitHub's whole grammar — `Fixes/Closes/Resolves`
    and their tenses, any case, an optional colon, then `#N`, `GH-N`, `owner/repo#N`,
    an issue's URL or a markdown link to it — asked of the hook with --closing-refs. They are read
    off the RAW text, inline code, code blocks and HTML comments included:
    GitHub does not document that it skips them, and a keyword this check
    cannot see closes an issue by accident; reading too much costs an edit.

WHO IS ASKED FOR THE LIMITS
    A pull request whose branch started from a master whose template
    (.github/pull_request_template.md) already asked for them: --git-range reads
    the template at the range's merge base (any of them, where there are
    several), --base-template is handed it. So a
    description opened before this rule landed stays as landable as it was, its
    lines that begin "Limit:" unjudged, until its branch takes a master that asks.
    The merge base is a commit of master, which a pull request cannot rewrite.
    Told neither, the limits are asked for.

HOW A SECTION IS RECOGNISED — the matching rule
    A piece is answered by a SECTION whose TITLE names it. A section is a
    markdown heading (`#` to `######`, at most three spaces in) or a bold
    question opening a line
    (`**What is the problem?** …`, `1. **…?**`, the previous template's form);
    it runs to the next heading of the same or a higher level (a bold question
    ranks below every `#` heading). Its title names a piece when it contains
    one of that piece's words, case-insensitive; the first piece in this order
    whose words it contains wins:

      (none)     "rule or patch", "fix-shape"   (the verdict's own question)
      defect     defect, problem, bug, "what was wrong"
      wrong      wrong
      measured   measur…, "both directions"
      costs      cost, costs
      rule       rule, rules

    So "The defect (#1038)", "What is the problem?" and "What was wrong" are all
    the defect, and a heading is never refused for its spelling alone — only for
    naming none of the words, or for being empty. HTML comments (the template's
    prompts) and fenced code are not text: an unfilled template fails.

    A number is a digit outside an issue reference (`#123`) and outside a commit
    hash (7+ hex characters holding a letter).

WHAT IT CANNOT CHECK
    That a limit was left out, that "none" is true, or that a proof proves it;
    that the rule is one sentence, that it is the rule and not the instance,
    that the measurement measures the right thing: those are the reviewer's,
    exactly as the commit-msg hook says of `Fix-shape: rule`. It checks that
    each answer EXISTS where a reviewer looks for it.

USAGE
    lint_pr_body.py [--body FILE|-] [--files FILE [--base-template FILE] [--api-copies OWNER/REPO BASE HEAD] | --git-range A...B] [--roadmap FILE] [--hook FILE]
        --files: the changed paths, one per line; --git-range: the paths that
        range changes, a rename at both ends (the merge train's list). Neither:
        judged as code.
        THE RATCHETS. A value a file marks `# Ratchet:` that the change raises,
        drops, renames or unmarks needs a `Ratchet-raised: <path> <why>` line in
        the description, as the commit-msg hook asks it of the commit: the
        values are read by name by the hook's own reader
        (hooks/ratchet_values.py, beside the hook), so a commit made with
        --no-verify still has to say why. --git-range compares the merge base
        with the head; --api-copies the commits BASE and HEAD, read from GitHub
        with `gh` (pr-shape.yml, which has no history). Only a file of a kind
        that reader reads is read, whatever else the change holds: two requests
        a file, and a large pull request changes hundreds. A file is absent
        where GitHub answers 404; any other failure, after three tries, is a
        fault, never an absent file.
        Exit 0 when the description has the shape; 1 naming each missing piece
        (and only then: the first line is the refusal); 3 when the checker could
        not judge — a hook mode answering other than 0 or 1, a missing file, any
        exception. Before judging anyone, the merge train runs --self-test as
        its canary (both directions; any failure stops the run). It removes a
        pull request's label on 1 alone;
        on any other outcome that pull request stays labelled and ungated (an
        error annotation and one comment per head commit) while the train goes
        on with the others. Only stdout is the verdict; stderr is diagnostics.
        Every pattern is linear in its input, and the closing scan reads byte
        offsets off the hook, so no body — a NUL, a lone UTF-8 byte, a Unicode
        line separator — can make the checker fault or hang.
    lint_pr_body.py --self-test
"""

import argparse
import bisect
import concurrent.futures
import os
import random
import re
import subprocess
import sys
import tempfile
import time
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
# The verdict's value as the hook reads it: `sed -E 's/^[Ff]ix-shape:[[:space:]]*//'`
# under LC_ALL=C, where [[:space:]] is these six bytes.
HOOK_VALUE = re.compile(r"^[Ff]ix-shape:[ \t\n\v\f\r]*")
DEFAULT_HOOK = os.path.join(HERE, "hooks", "commit-msg")
DEFAULT_ROADMAP = os.path.join(HERE, "..", "docs", "ai", "ROADMAP.md")

# (piece, title pattern) in precedence order; the first match names the section.
PIECES = [
    (None, re.compile(r"rule or patch|fix-shape", re.I)),
    ("defect", re.compile(r"\b(defects?|problems?|bugs?)\b|what was wrong", re.I)),
    ("wrong", re.compile(r"\bwrong\b", re.I)),
    ("measured", re.compile(r"measur|both directions", re.I)),
    ("costs", re.compile(r"\bcosts?\b", re.I)),
    ("rule", re.compile(r"\brules?\b", re.I)),
]

WHAT = {
    "defect": "the defect — a section titled e.g. '## The defect': what was wrong, not the symptom",
    "rule": "the rule — a section titled e.g. '## The rule': the rule the change implements, in one sentence",
    "wrong": "where it would be wrong — a section titled e.g. '## Why it is right — and where it would be wrong': the next input of the same shape",
    "measured": "both directions, measured — a section titled e.g. '## Both directions, measured', with the numbers",
    "costs": "the costs — a section titled e.g. '## Costs, named': wall, RSS, faults, what is refused that was accepted, with the numbers",
}
NEEDS_NUMBER = {"measured", "costs"}

# Every pattern here is linear in the line it reads: a description is text a
# pull request's author writes, and the train judges it before any gate, so a
# pattern that backtracks on a long run (a heading of 8,000 spaces took two
# minutes) would hold every later pull request behind it. Titles and comments
# are trimmed by plain string scans, not by patterns.
HEADING = re.compile(r"^ {0,3}(#{1,6})(?:[ \t]+(.*))?$")
BOLD_QUESTION = re.compile(r"^ {0,3}(?:(?:\d+[.)]|[-*+])[ \t]+)?\*\*([^*\n]+?\?)\*\*(.*)$")
FENCE_OPEN = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
TRAILER = re.compile(r"^[A-Za-z][A-Za-z0-9-]*:[ \t]+\S")
ATTRIBUTION = re.compile(r"^🤖 Generated with")
REFS = re.compile(r"^Refs?\b[^\n]*#\d+", re.I)
# A verdict is a line that IS one, once its indentation, a quote, a list marker
# and a bold lead are taken off — bare, or as a single code span. A verdict
# mentioned inside a sentence ("the hook reads `Fix-shape: rule`") is not one.
LINE_LEAD = re.compile(r"^[ \t]*(?:>[ \t]*)*(?:(?:\d+[.)]|[-*+])[ \t]+)?(?:\*\*[^*]+\*\*[ \t]*)?")
WHOLE_SPAN = re.compile(r"^`([^`]*)`\.?$")
# A negation word within the two words before the keyword, in the same clause;
# the additive "not only / not just / not merely" negates nothing.
NEGATION = re.compile(r"(?:\b(?:not|never|no|nor|without|cannot)|n['’]t)\b(?![ \t]+(?:only|just|merely)\b)"
                      r"[^\w.;:!?]*(?:\w+[^\w.;:!?]+){0,2}$", re.I)
KEYWORD_B = re.compile(rb"fix|close|resolve", re.I)
# How far before a keyword its negation is looked for: two words and their
# spaces. A word longer than this hides a negation before it.
NEGATION_WINDOW = 200
# A limit's line, whatever it is dressed in.
LIMITS_NONE = "Limits: none"
LIMIT_FORMS = (f"'{LIMITS_NONE}', or for each, on one line: 'Limit: proven by <where> — <the limit>', "
               "'Limit: choice, costs <cost> — <the limit>' or 'Limit: not achieved yet — <the limit>'")
LIMIT_LINE = re.compile(r"^[\s>*_+`\d.)-]*(limits?[*_`]*:)", re.I)
TEMPLATE = ".github/pull_request_template.md"
ISSUE_REF = re.compile(r"#\d+")
HASH = re.compile(r"\b(?=[0-9a-f]*[a-f])(?=[0-9a-f]*[0-9])[0-9a-f]{7,40}\b")
REFUSAL = "The pull request's description does not have the project's shape"


class CheckerFault(Exception):
    """The checker could not judge: never a refusal (exit 3, not 1)."""


def blank_comments(text):
    """HTML comments become spaces, keeping every newline, so line numbers hold.
    A comment opens only outside code — a fenced block or a code span (`<!--`
    in backticks is text, as GitHub renders it) — and an unclosed one runs to
    the end. One pass over the lines; each code span is paired by run length
    through an index, so no line is rescanned."""
    out, fence, in_comment = [], None, False
    for line in text.split("\n"):
        if fence is None and not in_comment:
            m = FENCE_OPEN.match(line)
            if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
                fence = m.group(1)
                out.append(line)
                continue
        elif fence is not None:
            if fence_closes(line, fence):
                fence = None
            out.append(line)
            continue
        buf, pos = [], 0
        runs = [(r.start(), r.end() - r.start()) for r in re.finditer(r"`+", line)]
        by_len = {}
        for k, (st, ln) in enumerate(runs):
            by_len.setdefault(ln, []).append(k)
        used = -1                                   # runs up to this index are consumed
        while pos < len(line):
            if in_comment:
                k = line.find("-->", pos)
                if k < 0:
                    buf.append(" " * (len(line) - pos))
                    pos = len(line)
                    break
                buf.append(" " * (k + 3 - pos))
                pos = k + 3
                in_comment = False
                continue
            c = line.find("<!--", pos)
            while used + 1 < len(runs) and runs[used + 1][0] < pos:
                used += 1
            tick = runs[used + 1] if used + 1 < len(runs) else None
            if tick is not None and (c < 0 or tick[0] < c):
                # a code span: the next run of the same length closes it
                st, ln = tick
                same = by_len[ln]
                nxt = bisect.bisect_right(same, used + 1)
                if nxt < len(same):
                    close = runs[same[nxt]]
                    end = close[0] + close[1]
                else:
                    end = st + ln                    # an unpaired run is text
                buf.append(line[pos:end])
                pos = end
                continue
            if c < 0:
                buf.append(line[pos:])
                break
            buf.append(line[pos:c])
            pos = c
            in_comment = True
        out.append("".join(buf))
    return "\n".join(out)


def fence_closes(line, fence):
    s = line.lstrip(" ")
    t = s.rstrip(" \t")
    return len(line) - len(s) <= 3 and len(t) >= len(fence) and t == fence[0] * len(t)


def heading_title(rest):
    """A heading's text without its closing run of '#' (CommonMark), by string
    operations: no pattern backtracks over the whitespace before it."""
    t = (rest or "").strip()
    u = t.rstrip("#")
    if u != t and (not u or u[-1] in " \t"):
        t = u.strip()
    return t


def mask_code(lines, spans=True):
    """Fenced blocks become blank lines, inline code spans spaces (with SPANS): not text.
    A fence closes on a line of the same character at least as long, and
    nothing else (CommonMark)."""
    out, fence = [], None
    for line in lines:
        if fence is not None:
            if fence_closes(line, fence):
                fence = None
            out.append("")
            continue
        m = FENCE_OPEN.match(line)
        if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
            fence = m.group(1)
            out.append("")
            continue
        out.append(re.sub(r"`[^`\n]*`", lambda c: " " * len(c.group(0)), line) if spans else line)
    return out


def has_number(text):
    text = ISSUE_REF.sub(" ", text)
    text = HASH.sub(" ", text)
    return re.search(r"\d", text) is not None


def sections(lines, masked):
    """[(level, title, text)] — text from the unmasked lines, so a number in code counts."""
    heads = []
    for i, line in enumerate(masked):
        m = HEADING.match(line)
        if m:
            heads.append((i, len(m.group(1)), heading_title(m.group(2)), ""))
            continue
        m = BOLD_QUESTION.match(line)
        if m:
            heads.append((i, 7, m.group(1), m.group(2)))
    # Each section ends at the next heading of its level or higher: one pass
    # with a stack of open sections, so many headings stay linear.
    ends = [len(lines)] * len(heads)
    open_ = []
    for k, (i, level, _, _) in enumerate(heads):
        while open_ and heads[open_[-1]][1] >= level:
            ends[open_.pop()] = i
        open_.append(k)
    out = []
    for k, (i, level, title, rest) in enumerate(heads):
        text = "\n".join([rest] + lines[i + 1:ends[k]])
        out.append((level, title, text))
    return out


def piece_of(title):
    for piece, pat in PIECES:
        if pat.search(title):
            return piece
    return None


def hook(args, hook_path, data, env=None):
    """Ask the commit-msg hook one of its modes, bytes in and bytes out, in the C
    locale (byte offsets, ASCII case-folding). Each mode answers 0 or 1;
    anything else (a missing hook, a grep error, bash's 127) is a fault, never
    an answer."""
    if isinstance(data, str):
        data = data.encode("utf-8", "surrogateescape")
    env = dict(env or os.environ, LC_ALL="C")
    try:
        r = subprocess.run(["bash", hook_path] + args, input=data, capture_output=True,
                           env=env, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise CheckerFault(f"commit-msg {args[0]}: {e}")
    if r.returncode not in (0, 1):
        err = r.stderr.decode("utf-8", "replace").strip()[:300]
        raise CheckerFault(f"commit-msg {args[0]} exited {r.returncode}: {err}")
    return r


def git_files(rng, cwd=None):
    """The paths a commit range changes, a rename at both ends: the list the
    merge train judges a description by, the same one pr-shape.yml reads from
    the API (`filename` and `previous_filename`). One helper, so the train
    cannot drop `--no-renames` without the self-test failing."""
    try:
        r = subprocess.run(["git", "diff", "--no-renames", "--name-only", "-z", rng],
                           capture_output=True, timeout=60, cwd=cwd)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise CheckerFault(f"git diff {rng}: {e}")
    if r.returncode != 0:
        raise CheckerFault(f"git diff {rng} exited {r.returncode}: "
                           f"{r.stderr.decode('utf-8', 'replace').strip()[:300]}")
    return [f.decode("utf-8", "surrogateescape") for f in r.stdout.split(b"\0") if f]


def final_paragraph_lines(lines, closing):
    """Line indices of the final paragraph: paragraphs of only trailers,
    `Refs #N` lines and the attribution after it do not count. A line holding a
    closing keyword is never a trailer, so `Closes: #N` stays a closing line."""
    paras, cur = [], []
    for i, line in enumerate(lines):
        if line.strip():
            cur.append(i)
        elif cur:
            paras.append(cur)
            cur = []
    if cur:
        paras.append(cur)

    def aside(i):
        s = lines[i].strip()
        return i not in closing and (TRAILER.match(s) or ATTRIBUTION.match(s) or REFS.match(s))
    while paras and all(aside(i) for i in paras[-1]):
        paras.pop()
    return set(paras[-1]) if paras else set()


def asks_limits(rng, cwd=None):
    """Whether the master RANGE's branch started from already asked for the limits:
    its template, at the merge base, gives the form. With more than one merge
    base (the branch merged a master, and what it was stacked on landed since),
    any that asks is enough."""
    def git(*args):
        try:
            r = subprocess.run(["git"] + list(args), capture_output=True, timeout=60, cwd=cwd)
        except (OSError, subprocess.TimeoutExpired) as e:
            raise CheckerFault(f"git {args[0]}: {e}")
        if r.returncode != 0:
            raise CheckerFault(f"git {args[0]} exited {r.returncode}: {r.stderr.decode('utf-8', 'replace').strip()[:300]}")
        return r.stdout.decode("utf-8", "replace")
    a, _, b = rng.partition("...")
    for base in git("merge-base", "--all", a, b or "HEAD").split():
        # Absent is an answer (no line listed); unreadable is a fault. `git grep`
        # gives both the same exit code.
        listed = git("ls-tree", "--full-tree", base, "--", TEMPLATE).split()
        if listed and LIMITS_NONE in git("cat-file", "blob", listed[2]):
            return True
    return False


def statement(line):
    """A line without its lead (indentation, a quote, a list marker, a bold lead) and
    without the code span around all of the rest."""
    lead = line[LINE_LEAD.match(line).end():].strip()
    span = WHOLE_SPAN.match(lead)
    return span.group(1).strip() if span else lead


def names_place(text):
    """Whether TEXT holds an issue, a note, or a path: a name under a folder that has
    an extension, as a URL's host does, or a folder written with its last slash."""
    if re.search(r"#[1-9]|\b[RV]\d", text):
        return True
    for word in text.split():
        name = word.strip("()[],.;'\"“”").partition("/")[2]
        if "." in name or (len(name) > 1 and name.endswith("/")):
            return True
    return False


def limit_errors(lines):
    """What is wrong with the limits the description states: one verdict each.
    Emphasis, backticks, case, a last period and the kind of dash are not judged."""
    found = []
    for raw in lines:
        for text in (statement(raw), raw):
            m = LIMIT_LINE.match(text)
            if m:
                plain = " ".join(re.sub(r"[*`]", "", text[m.start(1):]).split())
                if plain.lower() != "limits:":          # a label over the lines below it
                    found.append(plain)
                break
    if not found:
        return [f"missing: the limits — {LIMIT_FORMS}"]
    errors = []
    for line in found:
        if line.lower().rstrip(".") == LIMITS_NONE.lower():
            if len(found) > 1:
                errors.append(f"limits: '{LIMITS_NONE}' stands beside another limit line")
            continue
        verdict, dash = line, ""
        for sep in (" — ", " – ", " -- ", " - "):
            if sep in line:
                verdict, dash, _ = line.partition(sep)
                break
        kind = verdict.lower()
        why = None
        if any(blank in line for blank in ("<where>", "<cost>", "<the limit>")):
            why = "is the form, not filled in"
        elif not dash:
            why = "does not have the form"
        elif kind.startswith("limit: proven by "):
            if not names_place(verdict):
                why = "names no place where the proof is (#N, R<NN> or a path)"
        elif kind.startswith("limit: choice, costs "):
            if not has_number(verdict):
                why = "gives its cost no number"
        elif kind != "limit: not achieved yet":
            why = "does not have the form"
        if why:
            errors.append(f"limits: '{line[:160]}' {why} — {LIMIT_FORMS}")
    return errors


def ratchet_reader(hook_path):
    """The hook's own reader of ratchet values, beside it."""
    import importlib.util
    path = os.path.join(os.path.dirname(os.path.abspath(hook_path)), "ratchet_values.py")
    spec = importlib.util.spec_from_file_location("ratchet_values", path)
    if spec is None or not os.path.exists(path):
        raise CheckerFault(f"no ratchet reader at {path}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def ratchet_errors(lines, copies, hook_path):
    """What the description owes the ratchets: per file whose old copy marks one and whose new copy loosens it, a
    `Ratchet-raised: <path> <why>` line. @copies: [(path, old text or None, new text or None)]."""
    mark = re.compile(r"(?m)^[ \t]*#[ \t]*Ratchet:")
    marked = [(p, o, n) for p, o, n in copies if any(t is not None and mark.search(t) for t in (o, n))]
    if not marked:
        return []
    reader = ratchet_reader(hook_path)
    said = [statement(l) for l in lines]
    errors = []
    for path, old, new in marked:
        shape, loose = reader.judge(path, old, new)
        for b in shape:                    # no reason makes a value its gate does not read a ratchet
            errors.append(f"ratchet: {path} marks a value its gate may not read as marked: {b}")
        if not loose:
            continue
        if not any(re.match(rf"(?i)^Ratchet-raised:\s*{re.escape(path)}\s+\S", l) for l in said):
            errors.append(f"ratchet: {path} is loosened ({'; '.join(loose)}) and no 'Ratchet-raised: {path} <why>' line says why")
    return errors


def git_copies(rng, files, cwd=None):
    """[(path, its text at the merge base, at the head)] for the paths a range changes; None where it is absent."""
    a, _, b = rng.partition("...")
    def git(*args):
        try:
            return subprocess.run(["git"] + list(args), capture_output=True, timeout=60, cwd=cwd)
        except (OSError, subprocess.TimeoutExpired) as e:
            raise CheckerFault(f"git {args[0]}: {e}")
    r = git("merge-base", a, b or "HEAD")
    if r.returncode != 0:
        raise CheckerFault(f"git merge-base {rng} exited {r.returncode}")
    base = r.stdout.decode().split()[0]
    def show(rev, path):
        r = git("show", f"{rev}:{path}")
        return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else None
    return [(p, show(base, p), show(b or "HEAD", p)) for p in files]


def readable(files, hook_path):
    """The paths of @files that may mark a ratchet: a kind of file the hook's reader reads (its own `kind`)."""
    kind = ratchet_reader(hook_path).kind
    return [p for p in dict.fromkeys(files) if kind(p)]


def api_copies(repo, base, head, files):
    """git_copies from GitHub, for a run with no history: each file at commit @base and at @head."""
    def fetch(want):
        path, ref = want
        for attempt in range(3):
            if attempt:
                time.sleep(attempt)
            try:
                r = subprocess.run(["gh", "api", "-H", "Accept: application/vnd.github.raw",
                                    f"repos/{repo}/contents/{urllib.parse.quote(path)}?ref={ref}"],
                                   capture_output=True, timeout=30)
            except subprocess.TimeoutExpired:
                why = "no answer in 30 s"
                continue
            if r.returncode == 0:
                return r.stdout.decode("utf-8", "replace")
            why = r.stderr.decode("utf-8", "replace").strip()
            if "HTTP 404" in why:
                return None
        raise CheckerFault(f"{path} at {ref}: {why[:200]}")
    wants = [(p, ref) for p in files for ref in (base, head)]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        got = list(pool.map(fetch, wants))
    return [(p, got[2 * k], got[2 * k + 1]) for k, p in enumerate(files)]


def check(body, files, roadmap, hook_path, limits=True, copies=()):
    """The list of what the description is missing; empty when it has the shape.
    Raises CheckerFault when it cannot judge."""
    errors = []
    text = body.replace("\r\n", "\n").replace("\r", "\n")
    lines = blank_comments(text).split("\n")     # comments are not text
    masked = mask_code(lines)                    # nor is code, for sections
    # Any change, code or not: a ratchet is loosened only with a reason, wherever it lives.
    errors += ratchet_errors(lines, copies, hook_path)

    is_code = True
    if files is not None:
        is_code = hook(["--is-code"], hook_path, "\n".join(files) + "\n").returncode == 0

    if is_code:
        found = {}
        for _, title, sect in sections(lines, masked):
            piece = piece_of(title)
            if piece is None:
                continue
            content = "\n".join(mask_code(sect.split("\n"))).strip()
            ok = bool(content) and (piece not in NEEDS_NUMBER or has_number(sect))
            found[piece] = found.get(piece, False) or ok
        for piece in ("defect", "rule", "wrong", "measured", "costs"):
            if piece not in found:
                errors.append(f"missing: {WHAT[piece]}")
            elif not found[piece]:
                why = "holds no number" if piece in NEEDS_NUMBER else "is empty"
                errors.append(f"{piece}: the section {why} — {WHAT[piece]}")
        env = dict(os.environ, BLITZ_ROADMAP=roadmap)
        # Every verdict the description states is judged by the hook, one per
        # line at column 0 as the hook reads a commit (a description may state
        # one per issue or per commit; each must be a verdict).
        verdicts = [v for v in map(statement, lines) if v.lower().startswith("fix-shape:")]
        # Judged once per distinct verdict, and only to the first refused one: the
        # refusal is decided there, and the verdicts that pass are bounded by
        # the slugs ROADMAP answers, so a description of thousands of verdict
        # lines costs no more hook calls than that.
        # Two verdicts are the same when the hook reads the same value off
        # them: the text after `^[Ff]ix-shape:[[:space:]]*` (the hook's own
        # sed, in the C locale), its case and inner spacing kept — the hook
        # judges that text exactly, so any looser key makes the result depend
        # on which spelling comes first.
        distinct = {}
        for v in verdicts:
            distinct.setdefault(HOOK_VALUE.sub("", v, count=1), v)
        for v in list(distinct.values()) or [""]:
            r = hook(["--check-verdict"], hook_path, v + "\n", env)
            if r.returncode != 0:
                msg = " ".join(l.strip() for l in r.stderr.decode("utf-8", "replace").split("\n")
                               if l.strip())
                errors.append(f"verdict: {msg.replace('commit-msg: ', '')}")
                break
        if limits:
            # A fenced block is an example, a program or its output: not a limit.
            errors += limit_errors(mask_code(lines, spans=False))
    else:
        prose = "\n".join(l for l in masked if not HEADING.match(l))
        if len(re.sub(r"\s+", " ", prose).strip()) < 80:
            errors.append("missing: what changed — 80+ characters of prose (a change outside "
                          "src/ std/ lib/ tools/ bin/ blitz.sh has the lighter shape)")

    # Closing keywords are read off the RAW text, code and comments included:
    # GitHub does not document that it skips either, and a keyword this check
    # cannot see is an issue closed by accident. Reading too much costs an edit.
    data = text.encode("utf-8", "surrogateescape") + b"\n"
    starts = [0]                                   # byte offset of each line
    for k, ch in enumerate(data):
        if ch == 10:
            starts.append(k + 1)
    out = hook(["--closing-refs"], hook_path, data).stdout
    found_refs = []
    # grep separates its answers with "\n" and nothing else; any other
    # separator (\f, U+2028 …) belongs to a line of the body.
    for ref in out.split(b"\n"):
        if not ref:
            continue
        off, sep, match = ref.partition(b":")
        if not sep or not off.isdigit():
            raise CheckerFault(f"commit-msg --closing-refs: unreadable answer {ref[:80]!r}")
        off = int(off)
        kw = KEYWORD_B.search(match)
        if kw is None or data[off:off + len(match)] != match:
            raise CheckerFault(f"commit-msg --closing-refs: {match[:80]!r} is not at byte {off}")
        i = bisect.bisect_right(starts, off) - 1
        found_refs.append((i, off + kw.start(), off + len(match)))
    last = final_paragraph_lines(lines, {i for i, _, _ in found_refs})
    for i, kw_at, end in found_refs:
        # The negation is looked for in the clause just before the keyword: a
        # bounded window, so a line of thousands of references stays linear.
        before = data[max(starts[i], kw_at - NEGATION_WINDOW):kw_at].decode("utf-8", "replace")
        kw = data[kw_at:end].decode("utf-8", "replace")
        if NEGATION.search(before):
            line = data[starts[i]:min(starts[i] + 400, starts[i + 1] if i + 1 < len(starts) else len(data))]
            errors.append(f"negated closing keyword: '{line.decode('utf-8', 'replace').strip()[:160]}' "
                          f"(line {i + 1}) — GitHub closes the issue all the same; write 'Refs #N' or 'part of #N'")
        elif i not in last:
            errors.append(f"closing keyword outside the final paragraph: '{kw}' (line {i + 1}) — "
                          f"put Fixes/Closes/Resolves lines in the last paragraph, before the trailers")
    return errors


# ── self-test ────────────────────────────────────────────────────────────────

GOOD = """## The defect

`Vec.push` on a full vector wrote one element past its buffer, because the capacity check compared with `<=`.

## The rule

A container's write is checked against the length it has, never one past it.

## Why it is right — and where it would be wrong

Every container's write goes through `__blitz_bounds`; one that wrote around it would not be caught.

- Limit: proven by test/test_vec.blz — a write past the capacity cannot pass the check.
- Limit: choice, costs 3 refused programs — an index the compiler cannot bound is refused.
- Limit: not achieved yet — a write through `raw` is not checked.

## Both directions, measured

1,826 programs: 0 go from accepted to refused, 3 refused programs now stop at the write.

## Costs, named

Self-compile wall +0.4% median, RSS +0.1%.

## Filed, not decided here

- #12: a deque has the same shape.

Fix-shape: rule

Fixes #11.

Escape: test/test_vec.blz (#11)

🤖 Generated with [Claude Code](https://claude.com/claude-code)
"""

OLD_TEMPLATE = """## What changed

The arena hoist reads which methods are arena-first off their signatures.

## The four questions

1. **What is the problem?** The hoist was keyed on three method names.

2. **What rule does the fix implement?** A method is arena-first when its first parameter is an arena.

3. **Why is that right — and where would it be wrong?** The fourteenth such method is handled; a method taking the arena second is not.

4. **Rule or patch?**

   ```
   Fix-shape: rule
   ```

## Measured

13 methods were found by the rule, 3 by the old list.

## Cost

0 bytes of emission change over 1,376 programs.

Limits: none
"""

DOCS = ("## What changed\n\nSYNTAX.md now states that a `match` on an enum needs every member or a wildcard "
        "arm, and IDIOMS points at it.\n")
CODE = ["src/codegen.blz", "test/test_vec.blz"]


def self_test():
    template = os.path.join(HERE, "..", ".github", "pull_request_template.md")
    with tempfile.TemporaryDirectory() as tmp:
        roadmap = os.path.join(tmp, "ROADMAP.md")
        with open(roadmap, "w") as f:
            f.write("- `DEBT(real-slug)`: what closing it takes.\n")

        def run(body, files=CODE):
            return check(body, files, roadmap, DEFAULT_HOOK)

        # Most of a judgement is waiting for the hook, so the cases that share
        # nothing are judged four at a time; what each says is printed in order.
        def together(ask, asked):
            with concurrent.futures.ThreadPoolExecutor(4) as pool:
                return list(pool.map(ask, asked))

        def drop(body, heading):
            return re.sub(rf"(?ms)^## {re.escape(heading)}\n.*?(?=^## |^Fix-shape)", "", body)

        def limited(text):
            return re.sub(r"(?:- Limit: .*\n)+", text + "\n", GOOD)

        cases = [
            # (name, body, files, expected substring or None for pass)
            ("accepts the shape", GOOD, CODE, None),
            ("accepts the previous template's four questions", OLD_TEMPLATE, CODE, None),
            ("accepts a reworded heading of the same meaning",
             GOOD.replace("## The defect", "## What was wrong (#11)")
                 .replace("## Both directions, measured", "## Measurements"), CODE, None),
            ("accepts CRLF line ends", GOOD.replace("\n", "\r\n"), CODE, None),
            ("rejects a missing defect", drop(GOOD, "The defect"), CODE, "missing: the defect"),
            ("rejects a missing rule", drop(GOOD, "The rule"), CODE, "missing: the rule"),
            ("rejects a missing where-it-would-be-wrong",
             drop(GOOD, "Why it is right — and where it would be wrong"), CODE, "missing: where it would be wrong"),
            ("rejects a missing measurement", drop(GOOD, "Both directions, measured"), CODE, "missing: both directions"),
            ("rejects a measurement with no number",
             GOOD.replace("1,826 programs: 0 go from accepted to refused, 3 refused programs now stop at the write.",
                          "Every program behaves as before (see #12, `8f5c61c7`)."), CODE, "measured: the section holds no number"),
            ("rejects missing costs", drop(GOOD, "Costs, named"), CODE, "missing: the costs"),
            ("rejects costs with no number",
             GOOD.replace("Self-compile wall +0.4% median, RSS +0.1%.", "None worth naming."), CODE, "costs: the section holds no number"),
            ("rejects an empty section",
             GOOD.replace("A container's write is checked against the length it has, never one past it.",
                          "<!-- one sentence -->"), CODE, "rule: the section is empty"),
            ("rejects a heading naming no piece",
             GOOD.replace("## The defect", "## Background"), CODE, "missing: the defect"),
            ("rejects a missing verdict", GOOD.replace("Fix-shape: rule\n", ""), CODE, "verdict: ✗ no 'Fix-shape:'"),
            ("rejects a patch whose slug ROADMAP does not answer",
             GOOD.replace("Fix-shape: rule", "Fix-shape: patch DEBT(no-such-slug)"), CODE, "has no entry"),
            ("accepts a patch whose slug ROADMAP answers",
             GOOD.replace("Fix-shape: rule", "Fix-shape: patch DEBT(real-slug)"), CODE, None),
            ("accepts a verdict in inline code after a bold question",
             GOOD.replace("Fix-shape: rule\n", "4. **Rule or patch?** `Fix-shape: rule`\n"), CODE, None),
            ("judges every verdict stated, not only the last",
             GOOD.replace("Fix-shape: rule\n", "- `Fix-shape: patch DEBT(no-such-slug)`\n- `Fix-shape: rule`\n"),
             CODE, "has no entry"),
            # The hook judges the value's exact text, so a spelling that differs in
            # case or inner spacing is its own verdict, whichever line comes first.
            ("a verdict differing only in case is judged too (correct one first)",
             GOOD.replace("Fix-shape: rule\n", "Fix-shape: rule\nFix-shape: RULE\n"), CODE, "is not a verdict"),
            ("a verdict differing only in case is judged too (correct one last)",
             GOOD.replace("Fix-shape: rule\n", "Fix-shape: RULE\nFix-shape: rule\n"), CODE, "is not a verdict"),
            ("a verdict differing only in inner spacing is judged too",
             GOOD.replace("Fix-shape: rule\n", "Fix-shape: patch DEBT(real-slug)\nFix-shape: patch  DEBT(real-slug)\n"),
             CODE, "must name its debt"),
            ("a verdict mentioned in a sentence is not one",
             GOOD.replace("Fix-shape: rule\n", "The hook reads `Fix-shape: rule` off each commit.\n"),
             CODE, "verdict: ✗ no 'Fix-shape:'"),
            ("a mention beside a verdict is not judged",
             GOOD.replace("Fix-shape: rule\n", "Fix-shape: rule\n\nA patch would say `Fix-shape: patch DEBT(<slug>)`.\n"),
             CODE, None),
            ("accepts that there are no limits", limited("Limits: none"), CODE, None),
            ("accepts a limit in inline code, and one after a bold question",
             limited("`Limit: not achieved yet — x`\n\n**Limits?** Limit: proven by #12 — y"), CODE, None),
            ("accepts a proof in a research note", limited("> Limit: proven by the lemma of R118 §3 — x"), CODE, None),
            ("rejects missing limits", limited(""), CODE, "missing: the limits"),
            ("rejects limits in prose alone", limited("It cannot see a raw write. A limit of 3 s holds."), CODE,
             "missing: the limits"),
            ("rejects a limit with no verdict", limited("- Limit: a raw write is not seen"), CODE, "does not have the form"),
            ("rejects a verdict of another name", limited("Limit: impossible — a raw write"), CODE, "does not have the form"),
            ("accepts 'none' after a bold question", limited("**Limits?** Limits: none"), CODE, None),
            ("rejects a verdict with no limit", limited("Limit: not achieved yet"), CODE, "does not have the form"),
            ("rejects a verdict with an empty limit", limited("Limit: not achieved yet — "), CODE, "does not have the form"),
            ("rejects a proof that is nowhere", limited("Limit: proven by the argument — x/y #1"), CODE, "names no place"),
            *[(f"rejects a proof at '{w}'", limited(f"Limit: proven by {w} — x"), CODE, "names no place")
              for w in ("n/a", "reading and/or thinking", "#0", "a look, e.g. at /", "the run / its log.")],
            ("rejects a choice whose cost has no number", limited("Limit: choice, costs little (#12) — 3 x"), CODE,
             "gives its cost no number"),
            ("rejects 'none' beside a limit", limited("Limits: none\nLimit: not achieved yet — x"), CODE, "stands beside"),
            ("rejects 'none, but …'", limited("Limits: none, but see #12"), CODE, "does not have the form"),
            ("judges every limit stated, not only the last",
             limited("Limit: a raw write\nLimit: not achieved yet — x"), CODE, "'Limit: a raw write' does not"),
            ("a dressed-up limit line is judged, not passed over",
             limited("Limit: not achieved yet — x\n- **Limit:** a raw write"), CODE, "'Limit: a raw write' does not"),
            ("accepts a limit in bold, in lower case, and under a label",
             limited("**Limits:**\n\n- **Limit:** not achieved yet — x\n- **limit: proven by #12 — y**"), CODE, None),
            ("a label alone states no limit", limited("**Limits:**"), CODE, "missing: the limits"),
            ("accepts 'none' with a period, bold or capital", limited("**Limits:** None."), CODE, None),
            ("accepts a hyphen, two and an en dash",
             limited("Limit: not achieved yet - x\nLimit: not achieved yet -- x\nLimit: proven by #12 – y"), CODE, None),
            ("a hyphen before the em dash does not end the verdict",
             limited("Limit: proven by a pair - see #12 — y"), CODE, None),
            ("accepts a proof at a path, a folder and a URL",
             limited("Limit: proven by `test/test_vec.blz` — x\nLimit: proven by tools/lc_model_safe/ — x\n"
                     "Limit: proven by https://github.com/o/r/pull/3 — x"), CODE, None),
            ("a field, a setting and a program's output in fences are no limits",
             GOOD.replace("## The rule\n", "```blitz\nstruct P\n    limit: i64\nend\n```\n```yaml\nlimits:\n  cpus: 2\n```\n"
                          "```\nlimit: 60 s\n```\n\n## The rule\n"), CODE, None),
            ("'none' inside a fence alone is no answer", limited("```\nLimits: none\n```"), CODE, "missing: the limits"),
            ("an unfilled proof is no limit", limited("Limit: proven by #12 <where> — x"), CODE, "not filled in"),
            ("an unfilled cost is no limit", limited("Limit: choice, costs <cost> of 3 — x"), CODE, "not filled in"),
            ("an unfilled limit is no limit", limited("Limit: not achieved yet — <the limit>"), CODE, "not filled in"),
            ("a docs-only change is not asked for its limits", DOCS + "\nLimit: 3 s\n", ["docs/ai/SYNTAX.md"], None),
            ("accepts a Refs paragraph after the closing lines",
             GOOD.replace("Fixes #11.\n", "Fixes #11.\n\nRefs #12, #13\n"), CODE, None),
            ("rejects a closing line at the top", "Fixes #11.\n\n" + GOOD.replace("Fixes #11.\n\n", ""), CODE,
             "closing keyword outside the final paragraph"),
            ("rejects a closing keyword with a colon outside the final paragraph",
             GOOD.replace("## The rule\n", "## The rule\n\nThis closes: #11.\n"), CODE,
             "closing keyword outside the final paragraph"),
            ("rejects a negated closing keyword",
             GOOD.replace("- #12: a deque has the same shape.", "- This does not close #12."), CODE, "negated closing keyword"),
            ("rejects a negated closing keyword in the final paragraph",
             GOOD.replace("Fixes #11.", "Fixes #11; doesn't fix #12."), CODE, "negated closing keyword"),
            ("counts a closing keyword in inline code",
             GOOD.replace("- #12: a deque has the same shape.", "- the hook reads `Fixes #12` lines."), CODE,
             "closing keyword outside the final paragraph"),
            ("counts a closing keyword in an indented code block",
             GOOD.replace("- #12: a deque has the same shape.", "- a deque:\n\n    Fixes #12\n"), CODE,
             "closing keyword outside the final paragraph"),
            ("counts a closing keyword in an HTML comment",
             GOOD.replace("## The rule\n", "## The rule\n\n<!-- Fixes #12 -->\n"), CODE,
             "closing keyword outside the final paragraph"),
            ("'<!--' in inline code is text, not a comment",
             GOOD.replace("- #12: a deque has the same shape.", "- the scan skips `<!--` here."), CODE, None),
            ("'<!--' in a fenced block is text, not a comment",
             GOOD.replace("- #12: a deque has the same shape.", "```\n<!--\n```"), CODE, None),
            ("a comment still hides a section",
             GOOD.replace("## The rule\n", "<!--\n## The rule\n-->\n"), CODE, "missing: the rule"),
            ("a closing keyword after a NUL byte is still read",
             "\0\n\nFixes #12\n\n" + GOOD, CODE, "closing keyword outside the final paragraph"),
            ("accepts the template's closing comment after the closing lines",
             GOOD.replace("Fixes #11.\n", "Fixes #11.\n\n<!-- Closing lines last -->\n"), CODE, None),
            ("accepts a colon closing line in the final paragraph",
             GOOD.replace("Fixes #11.", "Closes: #11"), CODE, None),
            ("accepts 'not only fixes' as no negation",
             GOOD.replace("Fixes #11.", "This not only fixes #11."), CODE, None),
            ("rejects an issue URL outside the final paragraph",
             "Fixes https://github.com/o/r/issues/11\n\n" + GOOD, CODE, "closing keyword outside the final paragraph"),
            ("rejects owner/repo#N outside the final paragraph",
             "Resolves o/r#11\n\n" + GOOD, CODE, "closing keyword outside the final paragraph"),
            ("a 3-backtick line does not close a 4-backtick fence",
             GOOD.replace("## The rule\n", "````\n```\n## The rule\n````\n\n## Scope\n"), CODE, "missing: the rule"),
            ("a heading indented 4 spaces is code, not a section",
             GOOD.replace("## The rule\n", "    ## The rule\n"), CODE, "missing: the rule"),
            ("accepts a heading with a closing run of '#'",
             GOOD.replace("## The rule\n", "## The rule ##\n"), CODE, None),
            ("ignores a keyword-like word", GOOD.replace("- #12: a deque", "- prefix #12: a deque"), CODE, None),
            ("accepts a docs-only change with the lighter shape", DOCS, ["docs/ai/SYNTAX.md"], None),
            ("rejects a docs-only change with no prose", "## What changed\n\nDocs.\n", ["docs/ai/SYNTAX.md"],
             "missing: what changed"),
            ("judges a test-only change as docs-only", DOCS, ["test/test_vec.blz"], None),
            ("judges tools/ as code", DOCS, ["tools/lint_x.sh"], "missing: the defect"),
            ("closing rules hold for docs-only too", "Fixes #3.\n\n" + DOCS, ["docs/ai/SYNTAX.md"],
             "closing keyword outside the final paragraph"),
        ]
        ok = 0
        judged = together(lambda case: run(case[1], case[2]), cases)
        for (name, body, files, want), errs in zip(cases, judged):
            good = (not errs) if want is None else any(want in e for e in errs)
            ok += good
            print(f"  {'✓' if good else '✗'} {name}")
            if not good:
                for e in errs or ["(no error)"]:
                    print(f"      {e}")
        # The bare template must fail on all five pieces, the verdict and the limits alike.
        # The template is required, not skipped: the merge train runs this
        # self-test as its canary, and a row it skips is a direction it does
        # not prove.
        if not os.path.exists(template):
            cases.append(None)
            print(f"  ✗ the pull request template is where the self-test reads it ({os.path.normpath(template)})")
        else:
            errs = run(open(template).read())
            pieces = sum(any(e.startswith(p) or f": {WHAT[p]}" in e for e in errs) for p in WHAT)
            pieces += any(e.startswith("verdict:") for e in errs)
            pieces += any(e.startswith("missing: the limits") for e in errs)
            good = pieces == 7
            ok += good
            cases.append(None)
            print(f"  {'✓' if good else '✗'} the bare template fails all five pieces, the verdict and the limits ({pieces}/7)")
            # ... and, each prompt answered and a verdict written, passes.
            # ... and asks for the limits in the words `asks_limits` looks for: reworded,
            # it would turn the question off for every branch that starts from it.
            good = LIMITS_NONE in open(template).read()
            ok += good
            cases.append(None)
            print(f"  {'✓' if good else '✗'} the template holds '{LIMITS_NONE}', which says the limits are asked for")
            filled = re.sub(r"(?m)^(## .*\n\n)<!--.*?-->", r"\1The answer, with 3 numbers in it: 1.2% and 40.",
                            open(template).read()) + "\nLimits: none\n\nFix-shape: rule\n\nFixes #11.\n"
            errs = run(filled)
            ok += not errs
            cases.append(None)
            print(f"  {'✓' if not errs else '✗'} the template, filled in, passes")
            for e in errs:
                print(f"      {e}")
        # Linear time, under a REAL limit: each body is at GitHub's limit (65,536
        # characters), built to make a backtracking pattern or a rescan take
        # quadratic or worse time, and judged by the checker in a subprocess
        # killed at the bound — a regression fails here, it does not hang.
        n = 65000
        hostile = {
            "a heading with a long whitespace run": "# a" + " " * n + "b\n",
            "a heading with whitespace before '#'": "## The rule" + " " * n + "#x\n",
            "a bold lead with a long whitespace run": "1. **" + " " * n + "\n",
            "an unclosed comment opener, repeated": "<!--" * (n // 4),
            "a negation word, repeated before a keyword": "not " * (n // 4) + "fixes #1\n",
            "closing references, repeated on one line": "fixes #1 " * (n // 9),
            "negated closing references, repeated on one line": "not fixes #1 " * (n // 13),
            "distinct verdict lines": "".join(f"Fix-shape:{k:x}\n" for k in range(n // 14)),
            "distinct patch verdicts": "".join(f"Fix-shape: patch DEBT(s{k:x})\n" for k in range(n // 30)),
            "limit lines, repeated": "Limit: x — y\n" * (n // 14),
            "a limit line with a long proof": "Limit: proven by " + "a" * n + " — x\n",
            "a limit line of slashes": "Limit: proven by " + "a/" * (n // 2) + " — x\n",
            "a limit line of dashes": "Limit: choice, costs" + " - " * (n // 3) + "\n",
            "a limit's lead, repeated": "1. *" * (n // 4) + "\n",
            "headings, one per line": "# a\n" * (n // 4),
            "headings, nested and repeated": "# a\n## b\n###### c\n" * (n // 20),
            "backticks, unpaired": "`" * n,
            "backtick runs of growing length": " ".join("`" * k for k in range(1, 360)),
            "comment openers inside code spans": "`<!--` " * (n // 8),
            "a long hex run": "a1" * (n // 2),
            "list markers, repeated": "- " * (n // 2),
            "a verdict lead with a long whitespace run": "Fix-shape:" + " " * n + "\n",
            "NUL bytes around a closing keyword": "\0" * (n // 2) + "Fixes #1\n" + "\0" * (n // 2),
        }
        # The bound is on the check's own CPU time: a busy machine stretches the
        # clock on the wall and not that. The wall's is far off, for a check that waits.
        bound = 3
        files_code = os.path.join(tmp, "files-code.txt")
        with open(files_code, "w") as f:
            f.write("src/codegen.blz\n")

        def timed(asked):
            k, body = asked
            path = os.path.join(tmp, f"hostile{k}.md")
            with open(path, "w", encoding="utf-8") as f:
                f.write(body)
            try:
                rc = subprocess.run(["bash", "-c", f'ulimit -t {bound}; exec "$@"', "_",
                                     sys.executable, os.path.abspath(__file__), "--body", path,
                                     "--files", files_code, "--roadmap", roadmap],
                                    capture_output=True, timeout=120).returncode
                good = rc in (0, 1)
                why = f"exit {rc}" if rc >= 0 else f"killed by signal {-rc}, at the bound"
            except subprocess.TimeoutExpired:
                good, why = False, "not done in 120 s"
            return good, why
        for name, (good, why) in zip(hostile, together(timed, enumerate(hostile.values()))):
            ok += good
            cases.append(None)
            print(f"  {'✓' if good else '✗'} linear: {name} ({why}, bound {bound} s of CPU time)")

        # A separator other than "\n" is part of a line, for grep and for the
        # checker alike: next to a closing keyword it never faults.
        for sep in ["\x0b", "\x0c", "\x1c", "\x1d", "\x1e", "\x85", "\u2028", "\u2029"]:
            body = GOOD.replace("Fixes #11.", f"{sep}Fixes{sep}#11.{sep} Closes #11{sep}")
            try:
                errs = run(body)
                good, why = not errs, "; ".join(errs)[:200]
            except CheckerFault as e:
                good, why = False, f"fault: {e}"
            ok += good
            cases.append(None)
            print(f"  {'✓' if good else '✗'} separator {sep!r} beside a closing keyword is judged, not a fault"
                  + ("" if good else f" — {why}"))

        # Fuzz: bodies drawn from the pieces every rule reads, separators and
        # multibyte text included. None may fault.
        rnd = random.Random(1229)
        alphabet = ["## The defect\n", "## The rule\n", "# x ##\n", "**Q?** ", "1. ", "- ", "> ",
                    "Fixes #1", "closes: #2", "Resolves o/r#3", "fixes https://github.com/o/r/issues/4",
                    "not ", "doesn't ", "not only ", "Fix-shape: rule\n", "Fix-shape: patch DEBT(x)\n",
                    "Limits: none\n", "Limit: proven by ", "Limit: choice, costs ", " — ",
                    "`", "``", "```\n", "````\n", "~~~\n", "<!--", "-->", "\n", "\n\n", "\r\n", "\r",
                    "\x0c", "\x0b", "\x85", "\u2028", "\u2029", "\0", "é", "İ", "ß", "🤖 Generated with",
                    "Escape: x (#1)\n", "Refs #5\n", "1,826 ", "8f5c61c7 ", "word ", " ", "\t"]
        faults = []
        # Few long bodies rather than many short ones: each judgement starts the
        # hook, and a splitlines() mutant of the closing scan fails 60 of these
        # exactly as it fails 300 bodies of 120 pieces, at a fifth of the cost.
        count = 60
        def fault_of(body):
            try:
                run(body)
            except CheckerFault as e:
                return str(e)[:120] or "a fault"
        # Drawn first, in order: the seed says which bodies they are.
        bodies = ["".join(rnd.choice(alphabet) for _ in range(rnd.randint(1, 400))) for _ in range(count)]
        for k, (body, e) in enumerate(zip(bodies, together(fault_of, bodies))):
            if e:
                faults.append((k, repr(body)[:120], e))
        good = not faults
        ok += good
        cases.append(None)
        print(f"  {'✓' if good else '✗'} fuzz: {count} bodies, seed 1229, none faults")
        for f in faults[:5]:
            print(f"      {f}")

        # The train's file list: a rename is its old path and its new one.
        repo = os.path.join(tmp, "repo")
        g = ["git", "-c", "user.name=t", "-c", "user.email=t@t", "-C", repo]
        subprocess.run(["git", "init", "-q", repo], check=True)
        os.makedirs(os.path.join(repo, "tools"))
        with open(os.path.join(repo, "tools", "x.sh"), "w") as f:
            f.write("echo x\n" * 20)
        subprocess.run(g + ["add", "-A"], check=True)
        subprocess.run(g + ["commit", "-qm", "a"], check=True)
        os.makedirs(os.path.join(repo, "docs"))
        subprocess.run(g + ["mv", "tools/x.sh", "docs/x.sh"], check=True)
        subprocess.run(g + ["commit", "-qm", "b"], check=True)
        listed = git_files("HEAD~1...HEAD", cwd=repo)
        good = sorted(listed) == ["docs/x.sh", "tools/x.sh"]
        ok += good
        cases.append(None)
        print(f"  {'✓' if good else '✗'} --git-range lists a rename at both ends ({listed})")
        rc = subprocess.run([sys.executable, os.path.abspath(__file__), "--git-range", "HEAD~1...HEAD",
                             "--roadmap", roadmap], input=DOCS.encode(), capture_output=True, cwd=repo).returncode
        good = rc == 1
        ok += good
        cases.append(None)
        print(f"  {'✓' if good else '✗'} so moving a file out of tools/ is judged as code (exit {rc}, want 1)")

        # Who is asked: the master the branch STARTED from, not what master or the branch
        # says now. A branch from before the rule passes without limits, when master has
        # the rule since and when the branch changes the template itself; one that has
        # taken a master with the rule is asked, and so is one that starts there.
        def commit(branch, path, text, *how):
            subprocess.run(g + ["checkout", "-q"] + list(how) + [branch], check=True)
            os.makedirs(os.path.dirname(os.path.join(repo, path)), exist_ok=True)
            with open(os.path.join(repo, path), "w") as f:
                f.write(text)
            subprocess.run(g + ["add", "-A"], check=True)
            subprocess.run(g + ["commit", "-qm", branch], check=True)
        subprocess.run(g + ["branch", "-M", "m"], check=True)
        commit("m", TEMPLATE, "## The rule\n")
        subprocess.run(g + ["branch", "before"], check=True)
        commit("old", "tools/a.sh", "a\n", "-b")
        commit("m", TEMPLATE, f"## The rule\n{LIMITS_NONE}\n")
        commit("new", "tools/b.sh", "b\n", "-b")
        commit("new", TEMPLATE, "## The rule\n")
        commit("old", TEMPLATE, f"{LIMITS_NONE}\n")
        def ask(branch, body):
            return subprocess.run([sys.executable, os.path.abspath(__file__), "--git-range", f"m...{branch}", "--roadmap", roadmap],
                                  input=body.encode(), capture_output=True, cwd=os.path.join(repo, "docs")).returncode
        bare = limited("")
        asked = [("a branch from before the rule is not asked for limits", "old", bare, 0),
                 ("nor is its 'Limit: 3 s' judged", "old", limited("Limit: 3 s"), 0),
                 ("its other pieces are", "old", drop(GOOD, "The rule"), 1),
                 ("a branch from a master with the rule is asked, whatever it does to the template", "new", bare, 1),
                 ("and passes with them", "new", GOOD, 0)]
        subprocess.run(g + ["checkout", "-q", "-b", "caught-up", "old"], check=True)
        subprocess.run(g + ["merge", "-q", "-X", "ours", "-m", "x", "m"], check=True, capture_output=True)
        asked.append(("a branch that has taken the rule's master is asked", "caught-up", bare, 1))
        asked.append(("a range with no such commit is a fault", "none", GOOD, 3))
        # Two merge bases: `stacked` merged a master that asks, and `under`, which it was
        # stacked on and which is from before the rule, landed afterwards. git lists the
        # newer first, so the one that asks comes once first and once last.
        def merge(into, what):
            subprocess.run(g + ["checkout", "-q", into], check=True)
            subprocess.run(g + ["merge", "-q", "--no-ff", "-m", "x", what], check=True, capture_output=True)
        for k, year in enumerate((2001, 2037)):
            subprocess.run(g + ["checkout", "-q", "-b", f"under{k}", "before"], check=True)
            subprocess.run(g + ["commit", "-q", "--allow-empty", "-m", "c"], check=True,
                           env=dict(os.environ, GIT_COMMITTER_DATE=f"{year}-01-01T00:00:00Z"))
            subprocess.run(g + ["checkout", "-q", "-b", f"stacked{k}"], check=True)
            merge(f"stacked{k}", "m")
            commit(f"stacked{k}", f"tools/d{k}.sh", "d\n")
            merge("m", f"under{k}")
            found = subprocess.run(g + ["merge-base", "--all", "m", f"stacked{k}"], check=True, capture_output=True, text=True, errors="replace").stdout.split()
            asked.append((f"two merge bases, the {('first', 'last')[k]} of which asks: asked", f"stacked{k}", bare,
                          1 if len(found) == 2 else f"1 with two bases, not {len(found)}"))
        for name, branch, body, want in asked:
            rc = ask(branch, body)
            ok += rc == want
            cases.append(None)
            print(f"  {'✓' if rc == want else '✗'} {name} (exit {rc}, want {want})")
        # git failing to read the template is a fault, not a master that did not ask.
        blob = subprocess.run(g + ["rev-parse", f"m:{TEMPLATE}"], check=True, capture_output=True, text=True, errors="replace").stdout.strip()
        os.remove(os.path.join(repo, ".git", "objects", blob[:2], blob[2:]))
        try:
            good, why = False, f"answered {asks_limits('m...new', cwd=repo)}"
        except CheckerFault as e:
            good, why = True, str(e)[:60]
        ok += good
        cases.append(None)
        print(f"  {'✓' if good else '✗'} a template git cannot read is a fault ({why})")
        for name, text, want in (("--base-template without the form: not asked", "## The rule\n", 0),
                                 ("--base-template with the form: asked", f"{LIMITS_NONE}\n", 1)):
            t = os.path.join(tmp, "base.md")
            with open(t, "w") as f:
                f.write(text)
            rc = subprocess.run([sys.executable, os.path.abspath(__file__), "--base-template", t, "--roadmap", roadmap],
                                input=bare.encode(), capture_output=True).returncode
            ok += rc == want
            cases.append(None)
            print(f"  {'✓' if rc == want else '✗'} {name} (exit {rc}, want {want})")

        # A fault is never a refusal: exit 1 is a refusal only, any fault exit 3.
        def run_main(*args, stdin=GOOD):
            return subprocess.run([sys.executable, os.path.abspath(__file__)] + list(args), input=stdin,
                                  capture_output=True, text=True).returncode
        files = os.path.join(tmp, "files.txt")
        with open(files, "w") as f:
            f.write("src/codegen.blz\n")
        bad_hook = os.path.join(tmp, "bad-hook")
        with open(bad_hook, "w") as f:
            f.write('case "$1" in --check-verdict) exit 0 ;; esac\nexit 2\n')
        refs_bad = os.path.join(tmp, "refs-bad-hook")
        with open(refs_bad, "w") as f:
            f.write(f'case "$1" in --closing-refs) exit 2 ;; esac\nexec bash {DEFAULT_HOOK} "$@"\n')
        faults = [
            ("a missing hook is a fault, not a pass", ["--files", files, "--hook", os.path.join(tmp, "none")], "x" * 100),
            ("a missing body file is a fault", ["--body", os.path.join(tmp, "none.md"), "--files", files], GOOD),
            ("--is-code answering 2 is a fault, not 'not code'", ["--files", files, "--hook", bad_hook], "x" * 100),
            ("--closing-refs answering 2 is a fault, not 'none'",
             ["--files", files, "--hook", refs_bad, "--roadmap", roadmap], GOOD),
        ]
        for name, args, stdin in faults:
            rc = run_main(*args, stdin=stdin)
            good = rc == 3
            ok += good
            cases.append(None)
            print(f"  {'✓' if good else '✗'} {name} (exit {rc}, want 3)")
        rc = run_main("--files", files, "--roadmap", roadmap, stdin=GOOD)
        good = rc == 0
        ok += good
        cases.append(None)
        print(f"  {'✓' if good else '✗'} the same command on a good body passes (exit {rc}, want 0)")
        rc = run_main("--files", files, "--roadmap", roadmap, stdin="x" * 100)
        good = rc == 1
        ok += good
        cases.append(None)
        print(f"  {'✓' if good else '✗'} and refuses a bad one with exit 1 (exit {rc})")
        # The ratchets, read by the hook's reader off two copies of a changed file.
        marked = '# Ratchet: x\nT = {"rss_kb": 0.10, "wall_s": 0.25}\n'
        for name, new, body, want in (
            ("refuses a raised ratchet the description does not explain", marked.replace("0.10", "0.20"), GOOD, "ratchet: b.py is loosened"),
            ("accepts it with a Ratchet-raised line", marked.replace("0.10", "0.20"),
             GOOD.replace("Fix-shape: rule", "Ratchet-raised: b.py the runner changed\n\nFix-shape: rule"), None),
            ("refuses a key swap that raises a key", marked.replace('{"rss_kb": 0.10, "wall_s": 0.25}', '{"wall_s": 0.10, "rss_kb": 0.25}'), GOOD, "ratchet:"),
            ("refuses a deleted ratchet file", None, GOOD, "ratchet:"),
            ("accepts a lowered ratchet", marked.replace("0.25", "0.20"), GOOD, None),
            ("refuses a second binding even with a Ratchet-raised line", marked + 'T["rss_kb"] = 0.9\n',
             GOOD.replace("Fix-shape: rule", "Ratchet-raised: b.py the runner changed\n\nFix-shape: rule"), "may not read as marked"),
        ):
            got = check(GOOD if body is GOOD else body, CODE, roadmap, DEFAULT_HOOK, copies=[("b.py", marked, new)])
            good = (not got) if want is None else any(want in e for e in got)
            ok += good
            cases.append(None)
            print(f"  {'✓' if good else '✗'} {name}" + ("" if good else f" — got {got}"))
        # The same from GitHub, a `gh` on PATH standing in for it: it answers from a
        # directory per commit, 404 for a file that is not there, and logs each request.
        stub, served = os.path.join(tmp, "bin"), os.path.join(tmp, "served")
        os.makedirs(stub)
        with open(os.path.join(stub, "gh"), "w") as f:
            f.write(f"""#!/usr/bin/env bash
url="${{!#}}"; path="${{url#*/contents/}}"; ref="${{path#*?ref=}}"; path="${{path%%\\?*}}"; path="${{path//%20/ }}"
echo "$ref $path" >> "{tmp}/requests"
[ "$path" = "$BROKEN" ] && [ "$(grep -c -- "$ref $path" "{tmp}/requests")" -le "$FAILS" ] && {{ echo "gh: Server Error (HTTP 502)" >&2; exit 1; }}
cat "{served}/$ref/$path" 2>/dev/null || {{ echo "gh: Not Found (HTTP 404)" >&2; exit 1; }}
""")
        os.chmod(os.path.join(stub, "gh"), 0o755)

        def serve(ref, path, text):
            to = os.path.join(served, ref, path)
            os.makedirs(os.path.dirname(to), exist_ok=True)
            with open(to, "w") as f:
                f.write(text)

        def from_api(paths, broken="", fails=0):
            open(os.path.join(tmp, "requests"), "w").close()
            with open(files, "w") as f:
                f.write("".join(p + "\n" for p in paths))
            r = subprocess.run([sys.executable, os.path.abspath(__file__), "--files", files, "--roadmap", roadmap,
                                "--api-copies", "o/r", "old", "new"], input=GOOD, capture_output=True, text=True,
                               env=dict(os.environ, PATH=stub + os.pathsep + os.environ["PATH"], BROKEN=broken, FAILS=str(fails)))
            return r, open(os.path.join(tmp, "requests")).read().split("\n")[:-1]
        many = [f"src/m{k}.blz" for k in range(988)] + [f"tools/s{k}.sh" for k in range(10)]
        for p in many:
            for ref in ("old", "new"):
                serve(ref, p, "x\n")
        serve("old", ".github/b.py", marked)
        serve("new", ".github/b.py", marked.replace("0.10", "0.30"))
        serve("old", "tools/gone.sh", "# Ratchet: x\nT=1\n")
        serve("new", "tools/new.sh", "# Ratchet: x\nT=1\n")
        serve("old", "tools/a b.sh", "# Ratchet: x\nT=1\n")
        serve("new", "tools/a b.sh", "# Ratchet: x\nT=2\n")
        for name, paths, want, says, requests, how in (
            ("1,000 changed files: only the 12 of a kind the reader reads are asked for, twice each, and a raise among them is refused",
             many + [".github/b.py", "tools/new.sh"], 1, "ratchet: .github/b.py is loosened", 24, {}),
            ("with no raise among them they pass", many + ["tools/new.sh"], 0, "has the shape", 22, {}),
            ("a file GitHub does not have at the head is one the change deletes", ["src/m1.blz", "tools/gone.sh"], 1, "tools/gone.sh is loosened", 2, {}),
            ("a path with a space is asked for by its name", ["tools/a b.sh"], 1, "tools/a b.sh is loosened", 2, {}),
            ("GitHub failing is a fault, not an absent file", ["src/m1.blz", "tools/gone.sh"], 3, "HTTP 502", None, {"broken": "tools/gone.sh", "fails": 99}),
            ("and one failure is tried again", ["src/m1.blz", "tools/s1.sh"], 0, "has the shape", 4, {"broken": "tools/s1.sh", "fails": 1}),
        ):
            r, asked_for = from_api(paths, **how)
            good = r.returncode == want and says in r.stdout + r.stderr and (requests is None or len(asked_for) == requests)
            ok += good
            cases.append(None)
            print(f"  {'✓' if good else '✗'} {name} (exit {r.returncode}, want {want}; {len(asked_for)} requests)")
            if not good:
                print(f"      {(r.stdout + r.stderr)[:400]}")
        print(f"  {ok}/{len(cases)}")
        return ok == len(cases)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--body", default="-")
    ap.add_argument("--files")
    ap.add_argument("--git-range", help="judge by the paths this range changes (git_files)")
    ap.add_argument("--base-template", help="the template at the merge base; with no 'Limits: none' in it the limits are not asked for")
    ap.add_argument("--roadmap", default=DEFAULT_ROADMAP)
    ap.add_argument("--hook", default=DEFAULT_HOOK)
    ap.add_argument("--api-copies", nargs=3, metavar=("OWNER/REPO", "BASE", "HEAD"),
                    help="read the ratchets' files at these two commits from GitHub (gh)")
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        print("lint_pr_body.py self-test:")
        return 0 if self_test() else 1
    try:
        raw = sys.stdin.buffer.read() if a.body == "-" else open(a.body, "rb").read()
        body = raw.decode("utf-8", "replace")
        files, limits = None, True
        if a.git_range:
            files, limits = git_files(a.git_range), asks_limits(a.git_range)
        elif a.files:
            files = [l.strip() for l in open(a.files, encoding="utf-8", errors="replace") if l.strip()]
        if a.base_template:
            limits = LIMITS_NONE in open(a.base_template, encoding="utf-8", errors="replace").read()
        copies = ()
        if a.git_range:
            copies = git_copies(a.git_range, readable(files, a.hook))
        elif a.api_copies:
            if files is None:
                raise CheckerFault("--api-copies goes with --files")
            marks = readable(files, a.hook)
            print(f"ratchets: {len(marks)} of {len(files)} changed paths are of a kind that can mark one; each is read at both commits",
                  file=sys.stderr)
            copies = api_copies(*a.api_copies, marks)
        errors = check(body, files, os.path.abspath(a.roadmap), a.hook, limits, copies)
    except Exception as e:  # noqa: BLE001 — every fault is a fault, never a refusal
        print(f"lint_pr_body.py: checker fault, nothing judged: {type(e).__name__}: {e}", file=sys.stderr)
        return 3
    if errors:
        print(f"{REFUSAL} (docs/ai/skills/09_github.md, .github/pull_request_template.md):")
        for e in errors:
            print(f"  ✗ {e}")
        return 1
    print("✓ the description has the shape" + ("" if limits else " (its limits are not asked for: its branch started before they were)"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
