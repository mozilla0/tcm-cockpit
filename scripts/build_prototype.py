#!/usr/bin/env python3
"""Baut aus docs/prototype/Main.dc.html (Design-Canvas-Format) eine eigenständige,
lokal lauffähige docs/prototype/index.html.

Aufruf:  python3 scripts/build_prototype.py
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "docs" / "prototype" / "Main.dc.html"
OUT = ROOT / "docs" / "prototype" / "index.html"

src = SRC.read_text(encoding="utf-8")

helmet = re.search(r"<helmet>(.*?)</helmet>", src, re.S).group(1)
body = re.search(r"</helmet>(.*?)</x-dc>", src, re.S).group(1)
logic = re.search(r"<script type=\"text/x-dc\"[^>]*>(.*?)</script>", src, re.S).group(1)

# Template als XML parsebar machen: leere Elemente schliessen, Kommentare entfernen
body = re.sub(r"<!--.*?-->", "", body, flags=re.S)
body = re.sub(r"<(input|br|img|hr)(\b[^>]*?)(?<!/)>", r"<\1\2/>", body)

BASE = r"""
// Minimale Laufzeit für das Design-Component-Format ({{holes}}, sc-if, sc-for, Events)
class DCLogic {
  constructor(props) { this.props = props || {}; this.state = {}; }
  setState(o) { Object.assign(this.state, typeof o === 'function' ? o(this.state) : o); scheduleRender(); }
  forceUpdate() { scheduleRender(); }
}
"""

RUNTIME = r"""
const tplText = document.getElementById('tpl').textContent;
const tplDoc = new DOMParser().parseFromString('<root>' + tplText + '</root>', 'application/xml');
if (tplDoc.querySelector('parsererror')) { document.body.textContent = 'Template-Fehler: ' + tplDoc.querySelector('parsererror').textContent; throw new Error('template'); }
const HOLE = /\{\{\s*([^}]+?)\s*\}\}/g;
function lookup(path, scope) {
  if (path === 'true') return true; if (path === 'false') return false;
  if (/^-?\d+(\.\d+)?$/.test(path)) return Number(path);
  const parts = path.split('.');
  let v = scope; for (const p of parts) { if (v == null) return undefined; v = v[p]; }
  return v;
}
function evalAttr(raw, scope) {
  const whole = raw.match(/^\{\{\s*([^}]+?)\s*\}\}$/);
  if (whole) return lookup(whole[1], scope);
  return raw.replace(HOLE, (_, p) => { const v = lookup(p, scope); return v == null ? '' : String(v); });
}
const EVENTS = { onClick: 'click', onChange: 'change', onInput: 'input' };
const PROPS = new Set(['checked', 'disabled', 'value']);
function renderNodes(nodes, scope, parent) { for (const n of nodes) renderNode(n, scope, parent); }
function renderNode(n, scope, parent) {
  if (n.nodeType === 3) { const t = n.nodeValue.replace(HOLE, (_, p) => { const v = lookup(p, scope); return v == null ? '' : String(v); }); parent.appendChild(document.createTextNode(t)); return; }
  if (n.nodeType !== 1) return;
  const tag = n.nodeName;
  if (tag === 'sc-if') { if (evalAttr(n.getAttribute('value'), scope)) renderNodes(n.childNodes, scope, parent); return; }
  if (tag === 'sc-for') {
    const list = evalAttr(n.getAttribute('list'), scope) || []; const as = n.getAttribute('as') || 'item';
    list.forEach((item, i) => renderNodes(n.childNodes, Object.assign(Object.create(scope), { [as]: item, $index: i }), parent));
    return;
  }
  const isSvg = tag === 'svg' || parent.namespaceURI === 'http://www.w3.org/2000/svg';
  const el = isSvg ? document.createElementNS('http://www.w3.org/2000/svg', tag) : document.createElement(tag);
  let deferredValue;
  for (const a of Array.from(n.attributes)) {
    if (a.name.startsWith('hint-')) continue;
    const v = evalAttr(a.value, scope);
    if (EVENTS[a.name]) { if (typeof v === 'function') el.addEventListener(EVENTS[a.name], v); continue; }
    if (PROPS.has(a.name) && !isSvg) { if (a.name === 'value') deferredValue = v; else el[a.name] = !!v; continue; }
    el.setAttribute(a.name, v == null ? '' : v);
  }
  renderNodes(n.childNodes, scope, el);
  if (deferredValue !== undefined) { el.value = deferredValue; if (tag === 'input') el.setAttribute('value', deferredValue); }
  parent.appendChild(el);
}
const component = new Component({});
const mount = document.getElementById('app');
let pending = false;
function scheduleRender() { if (pending) return; pending = true; queueMicrotask(() => { pending = false; render(); }); }
function render() {
  const y = window.scrollY;
  const frag = document.createDocumentFragment();
  renderNodes(tplDoc.documentElement.childNodes, component.renderVals(), frag);
  mount.replaceChildren(frag);
  window.scrollTo(0, y);
}
render();
"""

html = f"""<!doctype html>
<html lang="de-CH">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>TCM-Cockpit – klickbarer Prototyp</title>
{helmet.strip()}
</head>
<body>
<div id="app"></div>
<script type="text/x-template" id="tpl">{body}</script>
<script>
{BASE}
{logic.strip()}
{RUNTIME}
</script>
</body>
</html>
"""
OUT.write_text(html, encoding="utf-8")
print(f"geschrieben: {OUT.relative_to(ROOT)} ({len(html):,} Zeichen)")
