#!/usr/bin/env python3
"""Checks the word splitter against notes/splitter-corpus/*.txt (hand-marked sentences).

  python3 scripts/splitter-check.py out.json [files...]     (default: every corpus file)
  python3 scripts/splitter-check.py --rows [out-folder]     the split-* rows scripts/evals.sh records
  LY_BIN=path/to/LongyanReader overrides the build (default .build/release/LongyanReader).
  LONGYAN_BREAKER=tagger|runs|chars scores another tokenizer under the same rules (the
  Windows app's, none, one character each; Segmenter.swift). --rows runs Apple's and the
  tagger itself. No model is used.

Corpus lines: a space is a boundary a learner needs, "_" one that may or may not be there
(看_完, 这_个), "␣" a real space in the text. Punctuation always separates. A unit is wrong in
phrase mode when a row cuts inside it or runs across its edge, or when no row holds one of its
letters or Chinese characters (the U of U盘, PUA); a character is wrong in click
mode when the word it opens does. Also counted: characters of one word that open different
words (i/i+1), and clicks that open neither the phrase row over them nor a part of it
(老实 in the row 老实说 is a part). Failures go to out.json.

Marking: a unit is what a learner should look up as one thing to get the right entry. Where
both cuts lead to a right entry both pass (verb + complement, number + measure, a compound
whose parts mean the same). A join that changes the meaning is an error even when the joined
word exists (一起 in 发生了一起事故). Names are one unit. issue5.txt holds issue #5's sentences.
A Latin word of two or more characters is a unit when the dictionary has it (PUA); iPhone,
a lone letter and a number are not. latin.txt holds words with letters or digits in them
(U盘, B站, 3D打印机).
formatting.raw is unmarked text for looking at odd input by hand; it isn't scored.
This is a test set: never train the tagger (Resources/splitter.tsv) on it.
"""
import sys, os, subprocess, re, json
import tempfile
WT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
S = tempfile.mkdtemp()
BIN = os.environ.get('LY_BIN', WT + '/.build/release/LongyanReader')
CWD = os.environ.get('LY_CWD', WT)
def cjk(c):
    o = ord(c); return 0x4E00<=o<=0x9FFF or 0x3400<=o<=0x4DBF or o==0x3007 or 0x20000<=o<=0x323AF or 0xF900<=o<=0xFAFF
def load_dict():
    d=set()
    for f in ('cedict_ts.u8','extra-words.u8'):
        for l in open(WT+'/Resources/'+f, encoding='utf8'):
            if l.startswith('#'): continue
            p=l.split(' ',2)
            if len(p)>=2: d.add(p[0]); d.add(p[1])
    return d
def parse_gold(line):
    """returns raw, hard set, opt set (boundary positions in raw, between chars)"""
    raw=[]; hard=set(); opt=set()
    for ch in line.rstrip('\n'):
        if ch==' ': hard.add(len(raw))
        elif ch=='_': opt.add(len(raw))
        elif ch=='␣': hard.add(len(raw)); raw.append(' '); hard.add(len(raw))
        else: raw.append(ch)
    raw=''.join(raw)
    # non-CJK chars: boundaries around punctuation are hard; inside latin/digit runs irrelevant
    for i,c in enumerate(raw):
        if not cjk(c) and not c.isalnum(): hard.add(i); hard.add(i+1)
    hard.add(0); hard.add(len(raw))
    return raw, hard, opt-hard
def latin(c):
    return c.isascii() and c.isalpha()
def units(raw, hard, D):
    """Units with Chinese in them, and Latin words of two or more characters that the dictionary has (PUA)."""
    hs=sorted(hard); out=[]
    for a,b in zip(hs,hs[1:]):
        if any(cjk(c) for c in raw[a:b]) or (b-a>1 and raw[a:b] in D and any(latin(c) for c in raw[a:b])): out.append((a,b))
    return out
def run(args, path):
    p=subprocess.run([BIN,'--segment-file',path]+args, cwd=CWD, capture_output=True, text=True, env=dict(os.environ))
    if p.returncode!=0: sys.exit('splitter-check: %s failed: %s' % (BIN, p.stderr.strip()[-300:]))
    return p.stdout.split('\n')
def align(raw, toks):
    pos=0; out=[]
    for t in toks:
        i=raw.find(t,pos)
        if i<0: raise Exception('align '+raw+' '+t)
        out.append((i,i+len(t))); pos=i+len(t)
    return out
def ok_range(a,b,hard,opt,raw):
    # range must not cross a hard boundary, and ends must be on hard/opt
    if any(a<h<b for h in hard): return False
    return (a in hard or a in opt) and (b in hard or b in opt)
def parse_clicks(line, raw):
    parts=line.split(' '); items=[]; i=0
    while i<len(parts):
        if parts[i]=='' : items.append(' '); i+=2
        else: items.append(parts[i]); i+=1
    return items
def click_ranges(raw,i,w):
    return [(i-k,i-k+len(w)) for k in range(len(w)) if i-k>=0 and raw[i-k:i-k+len(w)]==w]
def main(files):
    D=load_dict(); res={}
    for f in files:
        cat=os.path.basename(f)[:-4]
        lines=[l for l in open(f,encoding='utf8').read().split('\n') if l.strip()]
        G=[parse_gold(l) for l in lines]
        rp=S+'/raw/'+cat+'.txt'; os.makedirs(S+'/raw',exist_ok=True)
        open(rp,'w',encoding='utf8').write('\n'.join(g[0] for g in G)+'\n')
        ph=run([],rp); cl=run(['clicks'],rp)
        r=dict(sent=len(G),units=0,ph_bad_units=0,ph_bad_sent=0,chars=0,cl_bad=0,cl_bad_sent=0,incons=0,phclick=0,nondict=0,fails=[],rows=ph[:len(G)])
        for n,(raw,hard,opt) in enumerate(G):
            toks=ph[n].split(' ') if ph[n] else []
            tr=align(raw,toks)
            us=units(raw,hard,D); r['units']+=len(us)
            bad=[]
            for (a,b) in us:
                inside=[t for t in tr if t[0]<b and t[1]>a]
                # A letter or Chinese character of the unit that no row holds is wrong too (the U of U盘).
                lost=any((cjk(raw[i]) or latin(raw[i])) and not any(x<=i<y for x,y in inside) for i in range(a,b))
                if not inside or lost or any(not ok_range(x,y,hard,opt,raw) for x,y in inside):
                    bad.append((raw[a:b],' '.join(raw[x:y] for x,y in inside)))
            # dedupe by offending token set
            r['ph_bad_units']+=len(bad); r['ph_bad_sent']+=bool(bad)
            nd=[raw[x:y] for x,y in tr if y-x>1 and raw[x:y] not in D and all(cjk(c) for c in raw[x:y])]
            r['nondict']+=len(nd)
            items=parse_clicks(cl[n],raw)
            assert len(items)==len(raw),(raw,items)
            cbad=[]; inc=[]; pc=[]
            chosen=[]
            for i,w in enumerate(items):
                if not cjk(raw[i]): chosen.append(None); continue
                r['chars']+=1
                cands=click_ranges(raw,i,w)
                good=[c for c in cands if ok_range(c[0],c[1],hard,opt,raw)]
                c=(good or cands)[0]; chosen.append(c)
                if not good: cbad.append((i,raw[i],w))
                # phrase token covering i
                pt=[t for t in tr if t[0]<=i<t[1]]
                if pt and not any(pt[0][0]<=a and b<=pt[0][1] for a,b in cands): pc.append((raw[i],w,raw[pt[0][0]:pt[0][1]]))
            for i,c in enumerate(chosen):
                if c is None: continue
                for j in range(c[0],c[1]):
                    if j!=i and chosen[j] is not None and chosen[j]!=c and all(k!=c for k in click_ranges(raw,j,items[j])):
                        inc.append((raw[i],items[i],raw[j],items[j]))
            cnd=sorted(set(w for i,w in enumerate(items) if cjk(raw[i]) and len(w)>1 and w not in D))
            r['cl_bad']+=len(cbad); r['cl_bad_sent']+=bool(cbad); r['incons']+=len(inc); r['phclick']+=len(pc)
            if bad or cbad or inc or pc or nd or cnd:
                r['fails'].append(dict(n=n+1,raw=raw,phrase=ph[n],ph_bad=bad,cl_bad=cbad,incons=inc,ph_vs_click=pc,nondict=nd,click_nondict=cnd))
        res[cat]=r
    return res
def corpus():
    return sorted(__import__('glob').glob(WT+'/notes/splitter-corpus/*.txt'))
def total(res,key):
    return sum(r[key] for r in res.values())
def rows(folder):
    """The rows scripts/evals.sh compares with its baseline: name, right, total, no timing."""
    out={}
    for name,breaker in (('apple',''),('tagger','tagger')):
        os.environ['LONGYAN_BREAKER']=breaker
        out[name]=res=main(corpus())
        if folder: json.dump(res,open(folder+'/split-'+name+'.json','w'),ensure_ascii=False,indent=1)
    a,t=out['apple'],out['tagger']
    def row(n,right,of): print('%s\t%d\t%d\t-' % (n,right,of))
    for name,res in out.items():
        row('split-phrase-'+name, total(res,'units')-total(res,'ph_bad_units'), total(res,'units'))
        row('split-click-'+name, total(res,'chars')-total(res,'cl_bad'), total(res,'chars'))
    # Sentences whose phrase rows are the same on the Mac's tokenizer and the Windows one.
    row('split-mac-vs-win', sum(x==y for c in a for x,y in zip(a[c]['rows'],t[c]['rows'])), total(a,'sent'))
    # Characters whose click opens the phrase row over them or a part of it (Apple's tokenizer).
    row('split-click-vs-rows', total(a,'chars')-total(a,'phclick'), total(a,'chars'))
if __name__=='__main__':
    if len(sys.argv)>1 and sys.argv[1]=='--rows':
        rows(sys.argv[2] if len(sys.argv)>2 else None); sys.exit(0)
    res=main(sys.argv[2:] or corpus())
    json.dump(res,open(sys.argv[1],'w'),ensure_ascii=False,indent=1)
    print('cat sent units ph_bad_units ph_bad_sent chars cl_bad cl_bad_sent incons ph!=click nondict')
    for c,r in res.items():
        print(c,r['sent'],r['units'],r['ph_bad_units'],r['ph_bad_sent'],r['chars'],r['cl_bad'],r['cl_bad_sent'],r['incons'],r['phclick'],r['nondict'])
    keys=('sent','units','ph_bad_units','ph_bad_sent','chars','cl_bad','cl_bad_sent','incons','phclick','nondict')
    print('total',*[total(res,k) for k in keys])
