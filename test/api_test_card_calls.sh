#!/usr/bin/env bash
# docs/ai/CARD.md lists the prelude's calls as text that no compiler reads, and a
# model takes them literally. Each call there is made, with as many arguments, by
# a test that compiles it against std/: test_card_facts.blz or
# test_card_process.blz. So a call added to the card, renamed or given another
# count of arguments fails here until a test holds it.
# EVIDENCE(card-calls-prelude): each call of the card's first list is made by a test with as many arguments
# EVIDENCE(card-calls-process): each call of the process list is made by a test with as many arguments
# EVIDENCE(card-calls-closures): each call of the closure list is made by a test with as many arguments
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - docs/ai/CARD.md test/test_card_facts.blz test/test_card_process.blz <<'PY'
import re,sys
card=open(sys.argv[1],encoding='utf-8').read(); test=''.join(open(p,encoding='utf-8').read() for p in sys.argv[2:])
test=re.sub(r'//[^\n]*','',test)
def args(s,i):
    d=0;n=0;q=None;body=''
    for j in range(i,len(s)):
        c=s[j]
        if q:
            body+=c
            if c=='\\': continue
            if c==q: q=None
            continue
        if c in '"\'': q=c; body+=c; continue
        if c in '([{<' and not (c=='<' and s[j-1]==' '): d+=1
        elif c in ')]}>' and not (c=='>' and s[j-1] in ' -'): d-=1
        if d==0: break
        if c==',' and d==1: n+=1
        if j>i: body+=c
    return 0 if not body.strip() else n+1
blocks=re.findall(r'^```text\n(.*?)^```',card,re.S|re.M)
recv={'s':None,'v':None,'m':None,'sb':None,'c':None,'p':None,'out':None,'String':'String','Vec':'Vec','HashMap':'HashMap','StringBuilder':'StringBuilder','File':'File','Command':'Command'}
calls=[]
for b in blocks:
    for m in re.finditer(r'(?<![\w.])(?:([A-Za-z]+)\.)([A-Za-z]\w*)\(',b):
        r,name=m.group(1),m.group(2)
        if r in recv: calls.append((r,name,args(b,m.end()-1)))
    # a second call of a chain: .filter(f).map(g)
    for m in re.finditer(r'\)\.([A-Za-z]\w*)\(',b):
        calls.append((')',m.group(1),args(b,m.end()-1)))
    # and a way to end a chain, written without a receiver: .sum()
    for m in re.finditer(r'(?<=\s)\.([A-Za-z]\w*)\(',b):
        calls.append((')',m.group(1),args(b,m.end()-1)))
missing=[]
for r,name,n in calls:
    pre=r+r'\.' if recv.get(r) else r'\.'
    found={args(test,m.end()-1) for m in re.finditer((r'(?<![\w.])' if recv.get(r) else '')+pre+name+r'\(',test)}
    if n not in found: missing.append((r,name,n,sorted(found)))
# a list that reads as nothing would hold nothing
if len(calls) < 50: sys.exit(f"FAIL: only {len(calls)} calls read from the card's lists")
for r, name, n, found in missing:
    print(f"FAIL: the card lists {r}.{name} with {n} argument(s), and no test makes that call (found with {found or 'no call'})")
sys.exit(1 if missing else 0)
PY
echo "OK: each call the card lists is made by a test"
