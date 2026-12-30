// The page of the approval server (ISSUE-018; vault 05_DESIGN/paczka-z-komputera.md → Page on the computer), kept as
// text in Dart: the repos take no .html file (friendsheet-agents personal-data.md). Style D, light and dark by the
// system. No outside address: everything comes from this computer.
const String approvalPage = r'''
<!DOCTYPE html>
<html lang="pl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Zdjęcia do dziennika</title>
<style>
@font-face { font-family: Nunito; font-weight: 400; src: url(font/Nunito-Regular.ttf); }
@font-face { font-family: Nunito; font-weight: 700; src: url(font/Nunito-Bold.ttf); }
@font-face { font-family: Nunito; font-weight: 900; src: url(font/Nunito-Black.ttf); }
:root {
  color-scheme: light dark;
  --bg: #ffffff; --surface: #f6f7f6; --text: #2f3a33; --muted: #5f6a64; --line: #868f89;
  --accent: #19821c; --lip: #0f5c14; --on: #ffffff; --error: #c62828;
  --chosen: #ddf1ff; --on-chosen: #0d4e73; --chosen-line: #1c8fd0;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #131c1a; --surface: #1c2825; --text: #ecf3ef; --muted: #a9b9b2; --line: #71837b;
    --accent: #58c452; --lip: #3c8f37; --on: #0a2a0c; --error: #ff8a80;
    --chosen: #0f3047; --on-chosen: #d3eeff; --chosen-line: #3db2f0;
  }
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--text); font: 400 16px/1.4 Nunito, system-ui, sans-serif; height: 100vh; display: flex; flex-direction: column; }
header { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; padding: 14px 20px; }
h1 { font-size: 22px; font-weight: 900; margin: 0 12px 0 0; }
button { font: 700 15px Nunito, system-ui, sans-serif; color: var(--text); background: var(--bg); border: 2px solid var(--line); border-radius: 14px; padding: 9px 14px; cursor: pointer; min-height: 44px; }
button:focus-visible, input:focus-visible { outline: 3px solid var(--text); outline-offset: 2px; }
button[aria-pressed=true] { border-color: var(--chosen-line); background: var(--chosen); color: var(--on-chosen); }
button.main { background: var(--accent); color: var(--on); border: 0; border-bottom: 4px solid var(--lip); font-weight: 900; }
button:disabled { opacity: .5; cursor: default; }
main { flex: 1; min-height: 0; display: grid; grid-template-columns: minmax(0, 1.5fr) minmax(320px, 1fr); gap: 20px; padding: 0 20px 12px; }
.photo { min-height: 0; background: var(--surface); border-radius: 16px; display: flex; align-items: center; justify-content: center; overflow: hidden; }
.photo img { max-width: 100%; max-height: 100%; object-fit: contain; }
.side { min-height: 0; overflow: auto; display: flex; flex-direction: column; gap: 10px; padding-right: 4px; }
.side > * { flex-shrink: 0; }
.muted { color: var(--muted); font-size: 14px; }
.meeting { display: block; width: 100%; text-align: left; }
.meeting .name { font-weight: 700; display: block; }
.meeting .who { font-weight: 400; font-size: 14px; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
.meeting .do { font-weight: 700; font-size: 14px; display: block; }
.still { border: 2px solid var(--line); border-radius: 14px; padding: 9px 14px; }
.meeting.main .name { font-weight: 900; }
.unreadable { padding: 20px; text-align: center; font-weight: 700; }
h2 { font-size: 15px; font-weight: 700; color: var(--accent); margin: 10px 0 0; }
input::placeholder { color: var(--muted); opacity: 1; }
input { font: 400 16px Nunito, system-ui, sans-serif; width: 100%; padding: 11px 14px; border-radius: 14px; border: 2px solid var(--line); background: var(--surface); color: var(--text); }
.row { display: flex; flex-wrap: wrap; gap: 10px; }
footer { display: flex; flex-wrap: wrap; align-items: center; gap: 12px; padding: 12px 20px 16px; border-top: 1px solid var(--line); }
.empty { grid-column: 1 / -1; align-self: center; justify-self: center; font-weight: 700; }
#error { color: var(--error); font-weight: 700; }
#saved { display: flex; align-items: center; gap: 12px; }
#result { flex-basis: 100%; }
#result p { margin: 2px 0; overflow-wrap: anywhere; }
#result p:first-child { font-weight: 900; }
@media (max-width: 800px) { body { height: auto; } main { grid-template-columns: 1fr; } .photo { height: 50vh; } }
</style>
</head>
<body>
<header><h1>Zdjęcia do dziennika</h1><div id="tabs" class="row" role="group" aria-label="Które zdjęcia"></div></header>
<main id="main"></main>
<footer>
  <button class="main" id="build"></button>
  <span id="status" class="muted" role="status"></span><span id="saved" role="status"></span><span id="error" role="alert"></span>
  <div id="result" role="status"></div>
</footer>
<script>
const TABS = [['todo', 'Do zatwierdzenia'], ['sure', 'Pewne'], ['none', 'Bez spotkania'], ['done', 'Gotowe']];
let data, tab = 'todo', at = {todo: 0, sure: 0, none: 0, done: 0}, last = null, query = '';
const $ = (id) => document.getElementById(id);
const el = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };
const plural = (n, one, few, many) => n === 1 ? one : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14)) ? few : many;
const photosText = (n) => n + ' ' + plural(n, 'zdjęcie', 'zdjęcia', 'zdjęć');
const kind = (p) => p.decided ? 'done' : p.certainty === 'sure' ? 'sure' : p.certainty === 'proposed' ? 'todo' : 'none';
const inTab = (t) => data.photos.filter((p) => kind(p) === t);
// A file the browser cannot open will not get into the package either.
const target = (p) => p.broken ? null : p.decided ? p.meeting : p.certainty === 'sure' ? p.proposal : null;
const dayNumber = (d) => Date.parse(d + 'T00:00:00Z') / 864e5;

async function call(path, body) {
  const r = await fetch(path, body === undefined ? {} : {method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(body)});
  if (!r.ok) throw new Error(await r.text());
  return r.json();
}
let saving = false;
async function decide(p, meeting, clear) {
  if (saving) return;
  saving = true;
  $('error').textContent = '';
  try {
    await call('decision', {photo: p.i, meeting, clear: !!clear});
    p.decided = !clear; p.meeting = clear ? null : meeting;
    if (meeting) last = meeting;
    query = '';
    if (clear) { tab = kind(p); at[tab] = inTab(tab).indexOf(p); $('saved').replaceChildren(); }
    else {
      at.done = inTab('done').indexOf(p);
      const undo = el('button', {textContent: 'Cofnij (Z)'}); undo.onclick = () => decide(p, null, true);
      justDecided = p;
      $('saved').replaceChildren(el('span', {className: 'muted', textContent: 'Zapisano: ' + (meeting ? data.byId[meeting].name : 'pominięte')}), undo);
    }
    if (clear) justDecided = null;
    draw();
  } catch (e) { $('error').textContent = 'Nie zapisano decyzji. Czy narzędzie na komputerze dalej działa?'; }
  finally { saving = false; }
}
let justDecided = null;
const who = (m) => m.day + (m.people.length ? ' · ' + m.people.join(', ') : '');
function meetingButton(p, m, main) {
  const b = el('button', {className: 'meeting' + (main ? ' main' : ''), title: who(m)});
  if (main) b.append(el('span', {className: 'do', textContent: 'To spotkanie (Enter)'}));
  b.append(el('span', {className: 'name', textContent: m.name + (!main && m.id === last ? ' · ostatnio wybrane' : '')}), el('span', {className: main ? 'who' : 'who muted', textContent: who(m)}));
  b.onclick = () => decide(p, m.id);
  return b;
}
function side(p) {
  const s = el('div', {className: 'side'}), by = data.byId;
  s.append(el('div', {}, el('strong', {textContent: p.file}), el('div', {className: 'muted', textContent: p.day ? 'zrobione ' + p.day : 'dzień nieznany'})));
  const buttons = el('div', {className: 'row'});
  if (p.decided) {
    s.append(el('h2', {textContent: 'Twoja decyzja'}), el('div', {textContent: p.meeting ? by[p.meeting].name + ' · ' + by[p.meeting].day : 'Pominięte — nie wejdzie do dziennika'}));
    const undo = el('button', {textContent: 'Cofnij decyzję'}); undo.onclick = () => decide(p, null, true); buttons.append(undo);
  }
  if (p.broken) { if (p.decided) s.append(buttons); return s; }
  const shown = new Set(p.decided && p.meeting ? [p.meeting] : []);
  if (!p.decided && p.proposal && by[p.proposal]) {
    const m = by[p.proposal];
    if (p.certainty === 'sure') s.append(el('h2', {textContent: 'Pewne — wejdzie samo, nic nie musisz robić'}), el('div', {className: 'meeting still'}, el('span', {className: 'name', textContent: m.name}), el('span', {className: 'who muted', textContent: who(m)})));
    else s.append(el('h2', {textContent: 'Czy to to spotkanie?'}), meetingButton(p, m, true));
    shown.add(p.proposal);
  }
  const skip = el('button', {textContent: 'Pomiń zdjęcie (P)'}); skip.onclick = () => decide(p, null);
  if (!p.decided || p.meeting) buttons.append(skip);
  if (buttons.childElementCount) s.append(buttons);
  const box = el('input', {type: 'search', placeholder: 'Szukaj spotkania: nazwa, osoba, 2024-06', value: query});
  box.setAttribute('aria-label', 'Szukaj spotkania');
  const found = el('div', {style: 'display: flex; flex-direction: column; gap: 10px'});
  const near = [];
  if (last && !shown.has(last)) { near.push(by[last]); shown.add(last); }
  if (p.day) for (const m of data.meetings) if (!shown.has(m.id) && Math.abs(dayNumber(m.day) - dayNumber(p.day)) <= 3) { near.push(m); shown.add(m.id); }
  // Without words: the meetings of those days; with words: what matches them.
  const search = () => {
    query = box.value; found.replaceChildren();
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    if (!words.length) { near.slice(0, 12).forEach((m) => found.append(meetingButton(p, m))); return; }
    const hits = data.meetings.filter((m) => words.every((w) => m.text.includes(w)));
    hits.slice(0, 20).forEach((m) => found.append(meetingButton(p, m)));
    if (hits.length === 0 || hits.length > 20) found.append(el('div', {className: 'muted', textContent: hits.length === 0 ? 'Nic nie pasuje.' : 'Pierwsze 20 z ' + hits.length + '. Dopisz słowo, żeby zawęzić.'}));
  };
  box.oninput = search; s.append(el('h2', {textContent: p.decided || p.proposal ? 'Inne spotkanie' : 'Które to spotkanie?'}), box, found); search();
  return s;
}
function step(by) { const n = inTab(tab).length; if (n) { at[tab] = (at[tab] + by + n) % n; query = ''; draw(); } }
function draw() {
  $('tabs').replaceChildren(...TABS.map(([t, label]) => {
    const b = el('button', {textContent: (t === tab ? '✓ ' : '') + label + ' ' + inTab(t).length}); b.setAttribute('aria-pressed', t === tab); b.onclick = () => { tab = t; query = ''; draw(); }; return b;
  }));
  const list = inTab(tab); at[tab] = Math.max(0, Math.min(at[tab], list.length - 1));
  const p = list[at[tab]];
  if (!p) $('main').replaceChildren(el('div', {className: 'empty', textContent: tab === 'todo' ? 'Wszystko zatwierdzone. Możesz zbudować paczkę.' : 'Nic tu nie ma.'}));
  else {
    const image = p.broken ? el('div', {className: 'unreadable', textContent: 'Nie da się otworzyć tego pliku. Nie wejdzie do paczki.'}) : el('img', {src: 'photo/' + p.i, alt: 'Zdjęcie ' + (at[tab] + 1) + ' z ' + list.length});
    if (!p.broken) image.onerror = () => { p.broken = true; draw(); };
    const prev = el('button', {textContent: '← Poprzednie'}), next = el('button', {textContent: 'Następne →'});
    prev.onclick = () => step(-1); next.onclick = () => step(1);
    const s = side(p); s.prepend(el('div', {className: 'row'}, prev, el('span', {className: 'muted', style: 'align-self: center', textContent: (at[tab] + 1) + ' z ' + list.length}), next));
    $('main').replaceChildren(el('div', {className: 'photo'}, image), s);
  }
  const n = data.photos.filter(target).length;
  $('build').textContent = 'Zbuduj paczkę (' + photosText(n) + ')'; $('build').disabled = n === 0 || data.building;
}
addEventListener('keydown', (e) => {
  if (!data || e.target.tagName === 'INPUT' || e.ctrlKey || e.metaKey || e.altKey) return;
  const p = inTab(tab)[at[tab]], key = e.key.toLowerCase();
  // A key held down turns pages, but never decides: every photo is looked at.
  if (e.repeat && !key.startsWith('arrow')) { if (key === 'enter') e.preventDefault(); return; }
  if (key === 'arrowright') step(1); else if (key === 'arrowleft') step(-1);
  else if (key === 'z' && justDecided) decide(justDecided, null, true);
  else if (p && !p.broken && key === 'p') decide(p, null);
  else if (p && !p.broken && key === 'enter' && e.target.tagName !== 'BUTTON' && !p.decided && p.certainty === 'proposed' && data.byId[p.proposal]) decide(p, p.proposal);
  else return;
  e.preventDefault();
});
$('build').onclick = async () => {
  data.building = true; draw(); $('error').textContent = ''; $('result').replaceChildren(); $('saved').replaceChildren(); justDecided = null;
  const timer = setInterval(async () => { try { const s = await call('progress'); if (data.building) $('status').textContent = 'Przygotowuję zdjęcia: ' + s.done + ' z ' + s.all + '…'; } catch (_) {} }, 700);
  try {
    const waiting = inTab('todo').length + inTab('none').length;
    const r = await call('build', {});
    const left = [waiting ? waiting + ' bez Twojej decyzji' : '', r.unreadable ? r.unreadable + ' nie do otwarcia' : ''].filter(Boolean);
    $('result').replaceChildren(...['Paczka gotowa: ' + photosText(r.photos) + ', ' + r.megabytes + ' MB', r.path,
      'Skopiuj ten plik kablem do telefonu, na przykład do folderu Pobrane. Potem w aplikacji: ⋮ → Stan danych → Wczytaj paczkę zdjęć.',
      ...(left.length ? ['Poza paczką: ' + left.join(' · ') + '.'] : [])].map((t) => el('p', {textContent: t})));
  } catch (e) { $('error').textContent = 'Paczka się nie zbudowała. Spróbuj jeszcze raz.'; }
  finally { clearInterval(timer); data.building = false; $('status').textContent = ''; draw(); }
};
call('data').then((d) => {
  data = d; data.byId = Object.fromEntries(d.meetings.map((m) => [m.id, m]));
  d.meetings.forEach((m) => { m.text = (m.name + ' ' + m.day + ' ' + m.people.join(' ')).toLowerCase(); });
  tab = (TABS.find(([t]) => inTab(t).length) || TABS[0])[0]; draw();
}).catch(() => { $('error').textContent = 'Nie udało się wczytać zdjęć. Uruchom narzędzie jeszcze raz.'; });
</script>
</body>
</html>
''';
