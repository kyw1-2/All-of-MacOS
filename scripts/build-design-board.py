#!/usr/bin/env python3
"""Build the AOM design review board from docs/design-board.json.

  build-design-board.py [build] [--json PATH] [--out PATH]   write docs/design-board.html
  build-design-board.py check [--json PATH] [--out PATH]     exit 1 if the HTML is not what build writes
  build-design-board.py import SNAPSHOT_DIR [--json PATH]    the CI snapshot set (ui-snapshots.yml artifacts)
                                                             becomes each screen's "after" images (WebP, cwebp)
  build-design-board.py table [--json PATH]                  the ledger's status table (Markdown), from the JSON

The JSON is the only place a screen's status lives (spec: docs/AOM-7.34-수정현황-보고-개선-명세서.md §5).
The page embeds the data and its own CSS/JS; images stay external, so the HTML stays under 300 KB.
"""
import html
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_JSON = ROOT / "docs" / "design-board.json"
DEFAULT_OUT = ROOT / "docs" / "design-board.html"
MOCKUP_CSS = pathlib.Path(__file__).resolve().parent / "design-board-mockup.css"

STATUSES = ("implemented", "verified", "partial", "unstarted")
LABELS = {"implemented": "구현", "verified": "실기기 확인", "partial": "부분", "unstarted": "미착수"}
MARKS = {"implemented": "●", "verified": "✓", "partial": "◐", "unstarted": "○"}

# BRD-06: the board's palette; check-design-board.py measures every pair it uses.
PALETTE = {
    "light": {"ground": "#F4F4F0", "surface": "#FFFFFF", "ink": "#1D2421", "sub": "#4F5852", "muted": "#5A635E",
              "border": "#7E877F", "accent": "#24564A", "onAccent": "#FFFFFF",
              "implemented": "#1F7A4D", "verified": "#2456A4", "partial": "#8A5A00", "unstarted": "#5A635E"},
    "dark": {"ground": "#161A18", "surface": "#202523", "ink": "#EDF0EB", "sub": "#BAC2BC", "muted": "#A7B0A9",
             "border": "#7E877F", "accent": "#8CC7B5", "onAccent": "#10201B",
             "implemented": "#5BC48C", "verified": "#8AB4F8", "partial": "#E0B35A", "unstarted": "#A7B0A9"},
}
FOCUS = "#156ED5"


def css_vars(colors):
    return ";".join(f"--{k}:{v}" for k, v in colors.items())


BOARD_CSS = """
*{box-sizing:border-box}
:root{%(light)s;color-scheme:light}
@media (prefers-color-scheme:dark){:root:not([data-theme=light]){%(dark)s;color-scheme:dark}}
:root[data-theme=dark]{%(dark)s;color-scheme:dark}
html,body{margin:0;background:var(--ground);color:var(--ink)}
body{font:13px/1.55 -apple-system,BlinkMacSystemFont,"Apple SD Gothic Neo","Segoe UI",sans-serif}
.mono{font:12px ui-monospace,SFMono-Regular,Menlo,monospace;font-variant-numeric:tabular-nums}
a{color:var(--accent)}
button,select,input{font:inherit;color:var(--ink)}
:focus-visible{outline:3px solid %(focus)s;outline-offset:2px}
[hidden]{display:none!important}
.shell{display:grid;grid-template-columns:248px minmax(0,1fr);max-width:1680px;margin:0 auto;min-height:100vh}
.rail{position:sticky;top:0;height:100vh;overflow:auto;border-right:1px solid var(--border);padding:20px 16px;background:var(--surface)}
.brand{font:600 12px ui-monospace,SFMono-Regular,Menlo,monospace;letter-spacing:.06em;color:var(--sub);margin:0 0 14px}
.brand b{display:block;color:var(--ink)}
.counts{display:grid;grid-template-columns:1fr 1fr;gap:6px;margin:0 0 8px}
.count{display:flex;align-items:baseline;gap:8px;border:1px solid var(--border);border-radius:8px;padding:6px 10px;text-align:left;background:var(--surface);cursor:pointer}
.count b{font:600 16px ui-monospace,SFMono-Regular,Menlo,monospace;font-variant-numeric:tabular-nums;white-space:nowrap}
.count span{font:500 12px/1.3 -apple-system,BlinkMacSystemFont,"Apple SD Gothic Neo",sans-serif;color:var(--sub)}
.count[aria-pressed=true]{border-color:var(--accent);box-shadow:inset 0 0 0 1px var(--accent)}
.filterall{width:100%%;margin:0 0 12px;padding:6px 8px;border:1px solid var(--border);border-radius:8px;background:var(--surface);cursor:pointer;font-weight:500;font-size:12px}
.filterall[aria-pressed=true]{background:var(--accent);color:var(--onAccent);border-color:var(--accent)}
#list{list-style:none;margin:0;padding:0}
#list button{display:flex;align-items:center;justify-content:space-between;gap:8px;width:100%%;padding:7px 10px;border:0;border-radius:7px;background:transparent;text-align:left;cursor:pointer;font-size:13px}
#list button:hover{background:var(--ground)}
#list button[aria-current=true]{background:var(--accent);color:var(--onAccent)}
#list button[aria-current=true] .mark{color:inherit}
#list small{font-size:12px;color:var(--sub)}
#list button[aria-current=true] small{color:inherit}
.mark{font-size:13px}
.mark.implemented{color:var(--implemented)}.mark.verified{color:var(--verified)}.mark.partial{color:var(--partial)}.mark.unstarted{color:var(--unstarted)}
main{min-width:0;padding:0 clamp(16px,3vw,56px) 48px}
.top{position:sticky;top:0;z-index:5;min-height:56px;display:flex;align-items:center;justify-content:space-between;gap:16px;background:var(--ground);border-bottom:1px solid var(--border)}
.top .tools{display:flex;gap:10px;align-items:center}
.top label{font-weight:500;font-size:12px;display:flex;gap:6px;align-items:center;white-space:nowrap}
.top p{margin:0}
select,input[type=search]{border:1px solid var(--border);border-radius:7px;padding:5px 9px;background:var(--surface)}
input[type=search]{width:200px}
.screenhead{display:flex;align-items:baseline;gap:14px;flex-wrap:wrap;margin:22px 0 2px}
h1{font-size:26px;font-weight:700;margin:0;letter-spacing:-.01em}
.badge{font-weight:600;font-size:13px;padding:2px 10px;border:1px solid currentColor;border-radius:999px}
.badge.implemented{color:var(--implemented)}.badge.verified{color:var(--verified)}.badge.partial{color:var(--partial)}.badge.unstarted{color:var(--unstarted)}
.headline{margin:4px 0 14px;color:var(--sub);font-size:13px}
.viewbar{display:flex;align-items:center;gap:14px;flex-wrap:wrap;margin:0 0 12px}
.seg{display:inline-flex;border:1px solid var(--border);border-radius:8px;overflow:hidden}
.seg button{border:0;background:var(--surface);padding:5px 12px;cursor:pointer;font-weight:500;font-size:12px}
.seg button+button{border-left:1px solid var(--border)}
.seg button[aria-pressed=true]{background:var(--accent);color:var(--onAccent)}
.hint{color:var(--sub);font-size:12px}
.compare{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:16px;max-width:1180px}
.compare.single{grid-template-columns:minmax(0,1fr)}
figure{margin:0;min-width:0}
figcaption{font-weight:600;font-size:13px;margin:0 0 6px}
.frame{position:relative;width:100%%;aspect-ratio:1024/674;overflow:hidden;border:1px solid var(--border);border-radius:9px;background:var(--surface);cursor:zoom-in}
.frame.aux{background:var(--ground)}
.frame img{display:block;width:100%%;height:100%%;object-fit:contain}
.frame.aux img{width:var(--pw);height:auto;max-height:100%%;position:absolute;left:50%%;top:50%%;transform:translate(-50%%,-50%%)}
#stage{position:absolute;left:0;top:0;width:1024px;height:674px;transform-origin:0 0;overflow:hidden}
.zoomed{position:fixed!important;inset:24px;z-index:20;aspect-ratio:auto;width:auto;overflow:auto;cursor:zoom-out;box-shadow:0 0 0 100vmax rgba(0,0,0,.55)}
.zoomed img{width:150%%;height:auto;max-height:none;object-fit:initial}
.zoomed #stage{transform:scale(1.5)!important}
.notice{border:1px solid var(--border);border-radius:8px;padding:8px 12px;background:var(--surface);font-size:13px}
.notes{display:grid;grid-template-columns:1fr 1fr;gap:16px;margin:18px 0 0;max-width:1180px}
.notes section{background:var(--surface);border:1px solid var(--border);border-radius:9px;padding:12px 14px}
.notes h2{font-size:13px;font-weight:600;margin:0 0 4px}
.notes p{margin:0;font-size:13px}
.notes p+p{margin-top:6px}
.foot{color:var(--sub);font-size:12px;margin:10px 0 0;max-width:1180px}
.foot b{font-weight:500;color:var(--ink)}
#print{display:none}
@media (max-width:1199px){.compare{grid-template-columns:minmax(0,1fr)}.top .hint{display:none}}
@media (max-width:899px){.shell{grid-template-columns:1fr}.rail{position:static;height:auto;border-right:0;border-bottom:1px solid var(--border)}
 #list{display:flex;flex-wrap:wrap;gap:4px}#list button{width:auto}.notes{grid-template-columns:1fr}input[type=search]{width:140px}}
@media print{
 .shell{display:none}#print{display:block}
 .page{break-after:page;padding:12px 0}
 .page h1{font-size:22px}.page .frame{cursor:default;aspect-ratio:auto}.page .frame img{height:auto}
 .page .compare{grid-template-columns:1fr 1fr}.page .notes{grid-template-columns:1fr 1fr}
 .badge{border-width:1px}
}
""" % {"light": css_vars(PALETTE["light"]), "dark": css_vars(PALETTE["dark"]), "focus": FOCUS}

BOARD_JS = r"""
const D=JSON.parse(document.getElementById('data').textContent),S=D.screens;
const el=id=>document.getElementById(id);
const LABEL=%(labels)s,MARK=%(marks)s;
const st={i:0,view:'both',theme:matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light',after:'auto',filter:'all',q:''};
function badge(s){let t=MARK[s.status]+' '+LABEL[s.status];if(s.status==='partial')t+=' ('+s.missing+')';else if(s.status==='implemented')t+=', 실기기 대기';return t}
function afterKind(s){if(st.after!=='auto'&&(st.after==='design'||s.images.after))return st.after;return(s.status==='unstarted'||!s.images.after)?'design':'actual'}
function visible(){const q=st.q.trim().toLowerCase();return S.map((s,i)=>i).filter(i=>{const s=S[i];
 if(st.filter!=='all'&&s.status!==st.filter)return false;if(!q)return true;
 return[s.name,s.headline,s.observed,s.direction].join(' ').toLowerCase().includes(q)})}
function counts(){const c={};Object.keys(LABEL).forEach(k=>c[k]=0);S.forEach(s=>c[s.status]++);
 el('counts').innerHTML='';Object.keys(LABEL).forEach(k=>{const b=document.createElement('button');b.className='count';
 b.setAttribute('aria-pressed',st.filter===k);b.title=LABEL[k]+'만 보기';
 b.innerHTML='<b class="mark '+k+'">'+MARK[k]+' '+c[k]+'</b><span>'+LABEL[k]+'</span>';
 b.onclick=()=>{st.filter=st.filter===k?'all':k;renderList()};el('counts').appendChild(b)});
 el('all').setAttribute('aria-pressed',st.filter==='all');el('all').textContent='전체 '+S.length+'개 화면'}
function renderList(){counts();const ol=el('list');ol.innerHTML='';visible().forEach(i=>{const s=S[i],li=document.createElement('li'),b=document.createElement('button');
 b.setAttribute('aria-current',i===st.i);b.innerHTML='<span>'+s.name+(s.aux?' <small>보조 창</small>':'')+'</span><span class="mark '+s.status+'" aria-label="'+LABEL[s.status]+'">'+MARK[s.status]+'</span>';
 b.onclick=()=>go(i);li.appendChild(b);ol.appendChild(li)})}
function sizeStage(){const f=el('afterframe');if(f.clientWidth&&!f.classList.contains('zoomed'))el('stage').style.transform='scale('+f.clientWidth/1024+')';
 el('narrownotice').hidden=innerWidth>=900}
function frameClass(id,s){const f=el(id);f.className='frame'+(s.aux?' aux':'');f.style.setProperty('--pw',Math.min(100,100*s.width/1024)+'%%')}
function draw(){const s=S[st.i],t=st.theme;document.documentElement.dataset.theme=t;el('theme').value=t;
 el('name').textContent=s.name;el('badge').className='badge '+s.status;el('badge').textContent=badge(s);el('headline').textContent=s.headline;
 document.title=s.name+' | AOM 화면 비교';
 for(const k of['observed','direction','move','act','check','narrow'])el(k).textContent=s[k]||'';
 el('source').textContent=s.source[0];el('source').href=s.source[1];
 frameClass('beforeframe',s);el('before').src=s.images.before[t];el('before').alt=s.name+', 7.33.0, '+(t==='dark'?'다크':'라이트');
 frameClass('afterframe',s);const k=afterKind(s);el('aftercap').textContent=k==='actual'?D.version+' CI 스냅샷':'개편 시안';
 el('after').hidden=k!=='actual';el('stage').hidden=k==='actual';
 if(k==='actual'){el('after').src=s.images.after[t];el('after').alt=s.name+', '+D.version+', '+(t==='dark'?'다크':'라이트')}
 else{el('stage').className=t;el('stage').innerHTML=s.design}
 document.querySelectorAll('#aftertoggle button').forEach(b=>{b.disabled=b.dataset.after==='actual'&&!s.images.after;b.setAttribute('aria-pressed',b.dataset.after===k)});
 el('left').hidden=st.view==='after';el('right').hidden=st.view==='before';el('compare').className='compare'+(st.view==='both'?'':' single');
 document.querySelectorAll('[data-view]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.view===st.view));
 renderList();sizeStage();history.replaceState(null,'','#'+s.id+'/'+st.view+'/'+t);try{localStorage.setItem('aom-board-screen',s.id)}catch(e){}}
function go(i){st.i=(i+S.length)%%S.length;st.after='auto';unzoom();draw()}
function step(d){const v=visible();if(!v.length)return;const p=v.indexOf(st.i);go(v[(p<0?0:p+d+v.length)%%v.length])}
function find(name){name=(name||'').toLowerCase();return S.findIndex(s=>s.id===name||s.name.toLowerCase()===name)}
function restore(){const h=decodeURIComponent(location.hash.slice(1)).split('/');let i=find(h[0]);
 if(i<0){try{i=find(localStorage.getItem('aom-board-screen'))}catch(e){}}st.i=i<0?0:i;
 if(['both','before','after'].includes(h[1]))st.view=h[1];if(['light','dark'].includes(h[2]))st.theme=h[2]}
function zoom(f){if(f.classList.contains('zoomed')){unzoom();return}unzoom();f.classList.add('zoomed')}
function unzoom(){document.querySelectorAll('.zoomed').forEach(f=>f.classList.remove('zoomed'));sizeStage()}
el('beforeframe').onclick=e=>zoom(e.currentTarget);el('afterframe').onclick=e=>zoom(e.currentTarget);
document.querySelectorAll('[data-view]').forEach(b=>b.onclick=()=>{st.view=b.dataset.view;draw()});
document.querySelectorAll('#aftertoggle button').forEach(b=>b.onclick=()=>{st.after=b.dataset.after;draw()});
el('theme').onchange=()=>{st.theme=el('theme').value;draw()};
el('all').onclick=()=>{st.filter='all';renderList()};
el('search').oninput=()=>{st.q=el('search').value;renderList()};
addEventListener('keydown',e=>{const typing=e.target.matches('input,select,textarea');
 if(e.key==='Escape'){if(document.querySelector('.zoomed'))unzoom();else if(typing||st.q){el('search').value='';st.q='';el('search').blur();renderList()}return}
 if(typing||e.metaKey||e.ctrlKey||e.altKey)return;
 const k=e.key;if(k==='j'||k==='J'||k==='ArrowDown'){step(1);e.preventDefault()}else if(k==='k'||k==='K'||k==='ArrowUp'){step(-1);e.preventDefault()}
 else if(k==='1'||k==='2'||k==='3'){st.view=['both','before','after'][+k-1];draw()}
 else if(k==='t'||k==='T'){st.theme=st.theme==='dark'?'light':'dark';draw()}
 else if(k==='/'){el('search').focus();e.preventDefault()}});
addEventListener('hashchange',()=>{restore();draw()});new ResizeObserver(sizeStage).observe(el('afterframe'));
addEventListener('beforeprint',()=>{const p=el('print');p.innerHTML='';S.forEach(s=>{const t=st.theme,k=s.images.after&&s.status!=='unstarted';
 const sec=document.createElement('section');sec.className='page';
 sec.innerHTML='<h1></h1> <span class="badge '+s.status+'"></span><p class="headline"></p><div class="compare"><figure><figcaption>7.33.0</figcaption><div class="frame"><img alt=""></div></figure>'+
 '<figure><figcaption>'+(k?D.version:'개편 시안 (이미지 없음)')+'</figcaption><div class="frame">'+(k?'<img alt="">':'')+'</div></figure></div><div class="notes"><section><h2>관찰</h2><p></p></section><section><h2>방향</h2><p></p></section><section><h2>이동과 상호작용</h2><p></p></section><section><h2>검수 기준</h2><p></p></section></div>';
 sec.querySelector('h1').textContent=s.name;sec.querySelector('.badge').textContent=badge(s);sec.querySelector('.headline').textContent=s.headline;
 const imgs=sec.querySelectorAll('img');imgs[0].src=s.images.before[t];if(k)imgs[1].src=s.images.after[t];
 const ps=sec.querySelectorAll('.notes p');ps[0].textContent=s.observed;ps[1].textContent=s.direction;ps[2].textContent=s.move+' '+s.act;ps[3].textContent=s.check;p.appendChild(sec)})});
restore();draw();
""" % {"labels": json.dumps(LABELS, ensure_ascii=False), "marks": json.dumps(MARKS, ensure_ascii=False)}


def load(path):
    return json.loads(pathlib.Path(path).read_text(encoding="utf-8"))


def render(doc):
    build = f'{doc["version"]} · {doc["revision"]} · CI {doc["ciRun"]}'
    base = doc["baseline"]
    baseline = f'기준 {base["version"]} · {base["revision"]} · CI {base["ciRun"]}'
    data = json.dumps(doc, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")
    mockup = MOCKUP_CSS.read_text(encoding="utf-8")
    return f"""<!doctype html>
<html lang="ko">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="generator" content="scripts/build-design-board.py">
<title>AOM 화면 비교 보드</title>
<style>{BOARD_CSS.strip()}
{mockup.strip()}</style>
</head>
<body>
<div class="shell">
<aside class="rail" aria-label="화면 목록">
<p class="brand"><b>ALL OF MACOS</b>DESIGN REVIEW</p>
<div class="counts" id="counts" role="group" aria-label="상태별 개수" aria-live="polite"></div>
<button class="filterall" id="all" aria-pressed="true"></button>
<ol id="list"></ol>
</aside>
<main>
<header class="top">
<p class="mono">{html.escape(build)} <span class="hint">({html.escape(baseline)})</span></p>
<div class="tools">
<label>외관 <select id="theme"><option value="light">라이트</option><option value="dark">다크</option></select></label>
<input id="search" type="search" placeholder="검색 /" aria-label="화면 검색">
</div>
</header>
<div class="screenhead"><h1 id="name"></h1><span id="badge" class="badge" aria-live="polite"></span></div>
<p class="headline" id="headline"></p>
<div class="viewbar">
<div class="seg" role="group" aria-label="보기"><button data-view="both">1 나란히</button><button data-view="before">2 이전</button><button data-view="after">3 이후</button></div>
<div class="seg" id="aftertoggle" role="group" aria-label="이후에 보일 것"><button data-after="actual">실제</button><button data-after="design">시안</button></div>
<span class="hint">J/K 화면, 1 2 3 보기, T 외관, / 검색, 이미지를 누르면 1.5배</span>
</div>
<p class="notice" id="narrownotice" hidden>폭이 좁아 화면이 작게 보입니다. 데스크톱에서 열어 주세요.</p>
<div class="compare" id="compare">
<figure id="left"><figcaption>{html.escape(base["version"])} CI 스냅샷</figcaption><div class="frame" id="beforeframe"><img id="before" alt="" loading="lazy"></div></figure>
<figure id="right"><figcaption id="aftercap"></figcaption><div class="frame" id="afterframe"><img id="after" alt="" loading="lazy"><div id="stage" lang="en"></div></div></figure>
</div>
<div class="notes">
<section><h2>관찰</h2><p id="observed"></p></section>
<section><h2>방향</h2><p id="direction"></p></section>
<section><h2>이동과 상호작용</h2><p id="move"></p><p id="act"></p></section>
<section><h2>검수 기준</h2><p id="check"></p></section>
</div>
<p class="foot"><b>좁은 폭</b> <span id="narrow"></span></p>
<p class="foot">참조 <a id="source"></a></p>
</main>
</div>
<div id="print"></div>
<script id="data" type="application/json">{data}</script>
<script>{BOARD_JS.strip()}</script>
</body>
</html>
"""


def args_value(argv, name, default):
    return pathlib.Path(argv[argv.index(name) + 1]) if name in argv else default


def png_size(path):
    """(width, height) from a PNG's IHDR."""
    head = pathlib.Path(path).read_bytes()[:24]
    if head[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path} is not a PNG")
    return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")


def webp_size(path):
    """(width, height) from a WebP's first chunk (VP8, VP8L or VP8X)."""
    data = pathlib.Path(path).read_bytes()[:40]
    if data[:4] != b"RIFF" or data[8:12] != b"WEBP":
        raise ValueError(f"{path} is not a WebP")
    chunk = data[12:16]
    if chunk == b"VP8X":
        return 1 + int.from_bytes(data[24:27], "little"), 1 + int.from_bytes(data[27:30], "little")
    if chunk == b"VP8 ":
        return int.from_bytes(data[26:28], "little") & 0x3FFF, int.from_bytes(data[28:30], "little") & 0x3FFF
    if chunk == b"VP8L":
        bits = int.from_bytes(data[21:25], "little")
        return (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1
    raise ValueError(f"{path}: unknown WebP chunk {chunk!r}")


def snapshot_file(snapshot_dir, screen, mode):
    """The CI picture of a screen: main pages are each run's window 0, the
    Settings, launcher and menu bar panel runs show the main window first
    (w0) and their own window after it (`window` in the JSON, P1-08)."""
    return snapshot_dir / f"aom-ui-snapshots-{mode}" / f'{screen["snapshot"]}-{mode}-w{screen.get("window", 0)}.png'


def requested_width(screen):
    """7.37 (D6): the width a main-window snapshot asks for ("tab01-1320x860"),
    which the window now really has; a tool window's picture has its own
    window's width (`width`)."""
    import re
    found = re.search(r"-(\d+)x\d+$", screen["snapshot"])
    return int(found.group(1)) if found and not screen.get("aux") else screen["width"]


def import_snapshots(snapshot_dir, json_path):
    """All or nothing (P1-08): every screen's light and dark picture must be
    there and as wide as the window it shows, or nothing changes. 7.37: the
    after pictures' width is kept apart (`afterWidth`) — 7.33's before
    pictures stay 1024 wide; a 1320 pt window is 1320 since 7.37 (D6)."""
    import shutil
    import tempfile
    doc = load(json_path)
    board = json_path.parent / "images" / "board"
    problems, staged = [], {}
    with tempfile.TemporaryDirectory() as temporary:
        for screen in doc["screens"]:
            for mode in ("light", "dark"):
                png = snapshot_file(snapshot_dir, screen, mode)
                if not png.exists():
                    problems.append(f'{screen["id"]}/{mode}: {png.name} is missing')
                    continue
                width, _ = png_size(png)
                expected = requested_width(screen)
                if width != expected:
                    problems.append(f'{screen["id"]}/{mode}: {png.name} is {width} px wide, the window is {expected}'
                                    " (a different window, or a size the runner's screen didn't hold?)")
                    continue
                out = pathlib.Path(temporary) / f'{screen["id"]}-after-{mode}.webp'
                subprocess.run(["cwebp", "-quiet", "-q", "80", "-m", "6", str(png), "-o", str(out)], check=True)
                staged[(screen["id"], mode)] = out
        if problems:
            raise SystemExit("nothing imported:\n" + "\n".join(problems))
        for (screen_id, mode), out in staged.items():
            shutil.move(str(out), board / out.name)
    for screen in doc["screens"]:
        screen["images"]["after"] = {mode: f'images/board/{screen["id"]}-after-{mode}.webp' for mode in ("light", "dark")}
        if requested_width(screen) != screen["width"]:
            screen["afterWidth"] = requested_width(screen)
        else:
            screen.pop("afterWidth", None)
    json_path.write_text(json.dumps(doc, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f'{len(doc["screens"])} screens: after images from {snapshot_dir}')


def table(doc):
    """The ledger's copy of the status (spec §8: the JSON is the original)."""
    counts = {k: sum(1 for s in doc["screens"] if s["status"] == k) for k in STATUSES}
    lines = [" / ".join(f"{LABELS[k]} {v}" for k, v in counts.items()), "",
             "| # | 화면 | 상태 | 실기기 | 빠진 것 |", "|---|---|---|---|---|"]
    for n, s in enumerate(doc["screens"], 1):
        lines.append(f'| {n:02d} | {s["name"]} | {MARKS[s["status"]]} {LABELS[s["status"]]} | '
                     f'{"✓" if s.get("verifiedOnDevice") else "—"} | {s.get("missing") or "—"} |')
    return "\n".join(lines)


def main(argv):
    command = argv[1] if len(argv) > 1 and not argv[1].startswith("--") else "build"
    json_path = args_value(argv, "--json", DEFAULT_JSON)
    out = args_value(argv, "--out", DEFAULT_OUT)
    if command == "table":
        print(table(load(json_path)))
        return 0
    if command == "import":
        import_snapshots(pathlib.Path(argv[2]), json_path)
        command = "build"
    page = render(load(json_path))
    if command == "check":
        current = out.read_text(encoding="utf-8") if out.exists() else ""
        if current != page:
            print(f"{out} is not what {DEFAULT_JSON.name} builds; run scripts/build-design-board.py", file=sys.stderr)
            return 1
        print(f"{out.name} is current ({len(page.encode())} bytes)")
        return 0
    out.write_text(page, encoding="utf-8")
    print(f"wrote {out} ({len(page.encode())} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
