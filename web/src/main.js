// Lectern Markdown renderer: markdown-it with dialect plugins, highlight.js, lazy Mermaid and KaTeX.
// Runs inside WKWebView from bundled files only; talks to Swift through `webkit.messageHandlers.lectern`.
import MarkdownIt from 'markdown-it';
import footnote from 'markdown-it-footnote';
import mark from 'markdown-it-mark';
import deflist from 'markdown-it-deflist';
import attrs from 'markdown-it-attrs';
import container from 'markdown-it-container';
import taskLists from 'markdown-it-task-lists';
import frontMatter from 'markdown-it-front-matter';
import alerts from 'markdown-it-github-alerts';
import sub from 'markdown-it-sub';
import sup from 'markdown-it-sup';
import hljs from 'highlight.js';
import { PRESETS, ALIASES, detect as detectLanguage } from './lang.js';

const SAFE_URL = /^(https?:|mailto:|#|lectern:|data:image\/)/i;

let S = {};               // localized strings from Swift
let opts = {};            // last render options
let blocks = [];          // code blocks of the current document
let remote = [];          // remote images waiting for a click (or the setting)
let mermaidState = 'idle';
let katexState = 'idle';
const katexQueue = [];

const post = (m) => { try { window.webkit.messageHandlers.lectern.postMessage(m); } catch (e) { /* tests */ } };
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const hash = (s) => { let h = 5381; for (let i = 0; i < s.length; i++) h = ((h << 5) + h + s.charCodeAt(i)) | 0; return (h >>> 0).toString(16); };
const isDark = () => window.matchMedia('(prefers-color-scheme: dark)').matches;

// Same ids as MarkdownAnalysis.slug in Swift: "h-" + lowercased letters and digits joined by "-", made unique.
function slug(title, used) {
  let out = '', dash = false;
  for (const ch of title.toLowerCase()) {
    if (/[\p{L}\p{N}]/u.test(ch)) { if (dash && out) out += '-'; out += ch; dash = false; } else dash = true;
  }
  const base = 'h-' + (out || 'x');
  let id = base, k = 2;
  while (used.has(id)) id = base + '-' + (k++);
  used.add(id);
  return id;
}

// ---------- Preprocessing: MkDocs admonitions, Azure `::: mermaid`, `$$` blocks ----------

function preprocess(text) {
  const lines = text.replace(/\r\n?/g, '\n').split('\n');
  const out = [];
  let fence = null;
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i];
    const f = /^\s*(```+|~~~+)/.exec(l);
    if (fence) { out.push(l); if (f && f[1][0] === fence[0] && f[1].length >= fence.length && !l.trim().slice(f[1].length)) fence = null; continue; }
    if (f) { fence = f[1]; out.push(l); continue; }
    // !!! note "Title"  /  ??? tip  /  ???+ warning
    const ad = /^(!!!|\?\?\?\+?)\s+([\w-]+)(?:\s+"([^"]*)")?\s*$/.exec(l);
    if (ad) {
      const body = [];
      while (i + 1 < lines.length && (/^( {4}|\t)/.test(lines[i + 1]) || (lines[i + 1].trim() === '' && i + 2 < lines.length && /^( {4}|\t)/.test(lines[i + 2])))) {
        i++; body.push(lines[i].replace(/^( {4}|\t)/, ''));
      }
      const kind = ad[1] === '!!!' ? ad[2] : (ad[1] === '???+' ? 'details-open-' : 'details-') + ad[2];
      out.push('::::: ' + kind + (ad[3] !== undefined ? ' ' + ad[3] : ''), ...body, ':::::');
      continue;
    }
    // [[_TOC_]] on its own line (GitLab, Azure DevOps): filled in after rendering.
    if (l.trim() === '[[_TOC_]]') { out.push('<nav class="toc" data-toc></nav>', ''); continue; }
    // Obsidian foldable callouts "> [!note]-" render as plain alerts.
    if (/^\s*>\s*\[![\w-]+\][-+]/.test(l)) { out.push(l.replace(/^(\s*>\s*\[![\w-]+\])[-+]/, '$1')); continue; }
    // ::: mermaid … ::: (Azure DevOps)
    if (/^:::\s*mermaid\s*$/.test(l)) {
      const body = [];
      while (i + 1 < lines.length && !/^:::\s*$/.test(lines[i + 1])) { i++; body.push(lines[i]); }
      i++;
      out.push('```mermaid', ...body, '```');
      continue;
    }
    // $$ … $$ display math
    if (/^\s*\$\$/.test(l)) {
      const one = /^\s*\$\$(.+)\$\$\s*$/.exec(l);
      if (one) { out.push('```math', one[1].trim(), '```'); continue; }
      if (/^\s*\$\$\s*$/.test(l)) {
        const body = [];
        let j = i + 1;
        while (j < lines.length && !/^\s*\$\$\s*$/.test(lines[j])) { body.push(lines[j]); j++; }
        if (j < lines.length) { out.push('```math', ...body, '```'); i = j; continue; }
      }
    }
    out.push(l);
  }
  return out.join('\n');
}

// ---------- Inline rules ----------

function mathInline(md) {
  md.inline.ruler.before('escape', 'math_inline', (state, silent) => {
    const src = state.src, pos = state.pos;
    if (src.charCodeAt(pos) !== 0x24 /* $ */) return false;
    let start, end, close;
    if (src[pos + 1] === '`') { // GitLab $`…`$
      close = src.indexOf('`$', pos + 2);
      if (close < 0) return false;
      start = pos + 2; end = close; close += 2;
    } else {
      if (src[pos + 1] === '$' || /\s/.test(src[pos + 1] || ' ')) return false;
      if (pos > 0 && /[\w\\]/.test(src[pos - 1])) return false;
      let j = pos + 1;
      for (;;) {
        j = src.indexOf('$', j);
        if (j < 0) return false;
        if (src[j - 1] !== '\\' && !/\s/.test(src[j - 1]) && !/\d/.test(src[j + 1] || '')) break;
        j++;
      }
      start = pos + 1; end = j; close = j + 1;
    }
    if (!silent) { const t = state.push('math_inline', 'span', 0); t.content = src.slice(start, end); }
    state.pos = close;
    return true;
  });
  md.renderer.rules.math_inline = (t, i) => `<span class="math-inline" data-tex="${esc(t[i].content)}">${esc(t[i].content)}</span>`;
}

// [[Page]], [[Page|Label]], ![[image.png]], %%comment%%, issue IDs ABC-123 / ABC-A-12, spoilers ||…|| and >!…!<.
function textRules(md, f) {
  md.core.ruler.after('text_join', 'lectern_text', (state) => {
    for (const block of state.tokens) {
      if (block.type !== 'inline' || !block.children) continue;
      const out = [];
      let inLink = 0;
      for (const t of block.children) {
        if (t.type === 'link_open') inLink++;
        if (t.type === 'link_close') inLink--;
        if (t.type !== 'text' || inLink) { out.push(t); continue; }
        let s = t.content;
        if (f.wikiLinks) s = s.replace(/%%[\s\S]*?%%/g, '');
        const re = new RegExp([
          f.wikiLinks ? '(!?)\\[\\[([^\\]|]+)(?:\\|([^\\]]+))?\\]\\]' : '(?!x)x()()()',
          f.issueLinks ? '\\b([A-Z][A-Z0-9]{1,9}-(?:A-)?\\d+)\\b' : '(?!x)x()',
          f.spoilers ? '\\|\\|([^|]+?)\\|\\||>!([^!]+?)!<' : '(?!x)x()()',
        ].join('|'), 'g');
        let last = 0, m;
        const push = (type, content) => { const n = new state.Token(type, '', 0); n.content = content; out.push(n); };
        while ((m = re.exec(s))) {
          if (m.index > last) push('text', s.slice(last, m.index));
          if (m[2] !== undefined && m[2] !== '') {
            const target = m[2].trim(), label = (m[3] || target).trim();
            if (m[1] === '!' && /\.(png|jpe?g|gif|webp|svg|heic)$/i.test(target)) push('html_inline', `<img src="${esc(encodeURI(target))}" alt="${esc(label)}">`);
            else push('html_inline', `<span class="wikilink" title="${esc(S.wikiLink || '')}">${esc(label)}</span>`);
          } else if (m[4]) {
            push('html_inline', `<span class="issue" title="${esc(S.issue || '')}">${esc(m[4])}</span>`);
          } else if (m[5] || m[6]) {
            push('html_inline', `<span class="spoiler" tabindex="0" title="${esc(S.spoiler || '')}">${esc(m[5] || m[6])}</span>`);
          } else push('text', m[0]);
          last = re.lastIndex;
        }
        if (last === 0) { t.content = s; out.push(t); continue; }
        if (last < s.length) push('text', s.slice(last));
      }
      block.children = out;
    }
  });
}

// [[_TOC_]] (GitLab, Azure DevOps): the headings Swift found, H2–H3.
function tocHTML() {
  const items = (opts.headings || []).filter((h) => h.level >= 2 && h.level <= 3)
    .map((h) => `<li class="toc-l${h.level}"><a href="#${esc(h.slug)}">${esc(h.title)}</a></li>`).join('');
  return items ? `<ul>${items}</ul>` : '';
}

// ::: tip Title, ::: details Title, and MkDocs blocks rewritten by preprocess().
function admonitions(md) {
  const KINDS = { note: 'note', info: 'note', abstract: 'note', summary: 'note', tip: 'tip', hint: 'tip', success: 'tip',
    important: 'important', warning: 'warning', caution: 'caution', attention: 'warning', danger: 'caution', error: 'caution',
    failure: 'caution', bug: 'caution', example: 'note', quote: 'note', question: 'note', faq: 'note' };
  const titleOf = (kind, rest) => rest || (S.alerts && S.alerts[KINDS[kind] || 'note']) || kind.charAt(0).toUpperCase() + kind.slice(1);
  const render = (tokens, idx) => {
    const t = tokens[idx];
    const m = /^\s*([\w-]+)\s*(.*)$/.exec(t.info) || ['', 'note', ''];
    let kind = m[1].toLowerCase(), rest = m[2].trim();
    if (t.nesting !== 1) return t.markup.length && /^details/.test(t.meta || '') ? '</div></details>\n' : '</div>\n';
    if (kind === 'details' || kind.startsWith('details-')) {
      const open = kind.startsWith('details-open-');
      kind = kind.replace(/^details-(open-)?/, '');
      t.meta = 'details';
      const cls = kind === 'details' ? 'details' : 'admonition admonition-' + (KINDS[kind] || 'note');
      tokens.find((x, j) => j > idx && x.type.endsWith('_close') && x.nesting === -1 && x.markup === t.markup && !x.meta && (x.meta = 'details'));
      return `<details class="${cls}"${open ? ' open' : ''}><summary>${esc(kind === 'details' ? (rest || S.details || 'Details') : titleOf(kind, rest))}</summary><div>`;
    }
    return `<div class="admonition admonition-${KINDS[kind] || 'note'}"><p class="admonition-title">${esc(titleOf(kind, rest))}</p><div>`;
  };
  for (const marker of [':::', ':::::']) {
    md.use(container, marker === ':::' ? 'lectern' : 'lectern5', { marker: ':', validate: (p) => /^\s*[\w-]+/.test(p), render });
  }
}

// ---------- Code blocks ----------

function langName(id) {
  if (id === 'text') return S.plainText || 'Plain Text';
  if (id === 'mermaid') return 'Mermaid';
  if (id === 'plantuml') return 'PlantUML';
  if (id === 'latex') return S.latex || 'LaTeX';
  const p = PRESETS.find((x) => x[0] === id);
  if (p) return p[1];
  const l = hljs.getLanguage(id);
  return (l && l.name) || id;
}

function blockInfo(code, declaredRaw, override) {
  const declared = declaredRaw ? (ALIASES[declaredRaw.toLowerCase()] || declaredRaw.toLowerCase()) : '';
  let lang = override || declared;
  let mode = override ? 'manual' : declared ? 'declared' : 'auto';
  if (!lang) {
    lang = detectLanguage(hljs, code);
  }
  if (lang !== 'text' && !['mermaid', 'plantuml', 'latex'].includes(lang) && !hljs.getLanguage(lang)) lang = declared ? 'text' : lang;
  const diagram = lang === 'mermaid' ? 'mermaid' : lang === 'plantuml' ? 'plantuml' : lang === 'latex' ? 'math' : null;
  return { lang, mode, diagram, declared };
}

function codeHTML(code, lang) {
  if (lang === 'text' || !hljs.getLanguage(lang)) return esc(code);
  try { return hljs.highlight(code, { language: lang, ignoreIllegals: true }).value; } catch (e) { return esc(code); }
}

function fenceRule(md) {
  md.renderer.rules.fence = (tokens, idx) => {
    const t = tokens[idx];
    const code = t.content.replace(/\n$/, '');
    const declaredRaw = (t.info || '').trim().split(/\s+/)[0] || '';
    const index = blocks.length;
    const h = hash(code);
    const key = h + ':' + blocks.filter((b) => b.hash === h).length;
    const info = blockInfo(code, declaredRaw, (opts.langs || {})[key]);
    blocks.push({ index, key, hash: h, code, ...info, view: info.diagram ? 'diagram' : 'code' });
    return blockHTML(blocks[index]);
  };
  md.renderer.rules.code_block = (tokens, idx) => `<pre class="plain"><code>${esc(tokens[idx].content.replace(/\n$/, ''))}</code></pre>\n`;
}

const ICON_COPY = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"><rect x="8" y="8" width="12" height="12" rx="2.5"/><path d="M16 8V6.5A2.5 2.5 0 0 0 13.5 4h-7A2.5 2.5 0 0 0 4 6.5v7A2.5 2.5 0 0 0 6.5 16H8"/></svg>';
const ICON_DONE = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
const ICON_DOWN = '<svg width="9" height="9" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"><path d="M6 9l6 6 6-6"/></svg>';

function blockHTML(b) {
  const badge = b.mode === 'auto' ? `<span class="badge" title="${esc(S.autoTip)}">${esc(S.auto)}</span>`
    : b.mode === 'manual' ? `<span class="badge" title="${esc(S.manualTip)}">${esc(S.manual)}</span>` : '';
  const seg = b.diagram ? `<div class="seg" role="group"><button data-act="diagram" class="${b.view === 'diagram' ? 'on' : ''}">${esc(b.diagram === 'math' ? S.formula : S.diagram)}</button><button data-act="code" class="${b.view === 'code' ? 'on' : ''}">${esc(S.code)}</button></div>` : '';
  return `<figure class="code" data-index="${b.index}" data-view="${b.view}">
<div class="code-head"><button class="lang" data-act="lang" title="${esc(S.changeLanguage)}">${esc(langName(b.lang))}${ICON_DOWN}</button>${badge}<span class="spacer"></span>${seg}<button class="copy" data-act="copy" title="${esc(S.copyCode)}">${ICON_COPY}<span>${esc(S.copy)}</span></button></div>
<pre><code class="hljs">${codeHTML(b.code, b.lang)}</code></pre>${b.diagram ? `<div class="diagram" aria-live="polite"><span class="note">${esc(S.rendering)}</span></div>` : ''}
</figure>\n`;
}

// ---------- Rendering ----------

function makeMd(f, dialect) {
  const md = new MarkdownIt({ html: true, linkify: true, typographer: false });
  if (!f.tables) md.disable('table');
  if (!f.strikethrough) md.disable('strikethrough');
  const extended = dialect === 'auto' || dialect === 'pandoc' || dialect === 'docusaurus' || dialect === 'azureDevOps' || dialect === 'gitLab';
  md.use(attrs, { allowedAttributes: ['id', 'class', 'width', 'height', 'style', 'title'] });
  if (f.footnotes) md.use(footnote);
  if (f.highlight) md.use(mark);
  if (extended) { md.use(deflist); md.use(sub); md.use(sup); }
  if (f.taskLists) md.use(taskLists, { enabled: false, label: true });
  if (f.frontMatter) md.use(frontMatter, (fm) => { md.__frontMatter = fm; });
  if (f.alerts) md.use(alerts, { markers: '*', titles: S.alerts || {} });
  if (extended || dialect === 'obsidian') admonitions(md);
  mathInline(md);
  textRules(md, f);
  fenceRule(md);

  const defaultImage = md.renderer.rules.image;
  md.renderer.rules.image = (tokens, idx, o, env, self) => {
    const t = tokens[idx];
    const src = t.attrGet('src') || '';
    if (/^https?:/i.test(src)) {
      const id = 'rimg' + remote.length;
      remote.push({ id, src, alt: self.renderInlineAsText(t.children || [], o, env), width: t.attrGet('width') });
      let host = src; try { host = new URL(src).host; } catch (e) { /* keep */ }
      return `<span class="remote-img" id="${id}"><button data-act="image" title="${esc(src)}">${esc((S.loadImage || 'Load image from %@').replace('%@', host))}</button></span>`;
    }
    return defaultImage(tokens, idx, o, env, self);
  };
  return md;
}

function frontMatterCard(raw) {
  const rows = [];
  for (const line of raw.split('\n')) {
    const m = /^([^:#][^:]*):\s*(.*)$/.exec(line);
    if (m) rows.push(`<dt>${esc(m[1].trim())}</dt><dd>${esc(m[2].trim().replace(/^["']|["']$/g, ''))}</dd>`);
  }
  return rows.length ? `<dl class="props">${rows.join('')}</dl>` : '';
}

// Removes scripts, frames and event handlers from raw HTML in the document (only a safe set of tags stays live).
function sanitize(root) {
  root.querySelectorAll('script,iframe,object,embed,frame,frameset,link,meta,base,form,input:not([type=checkbox]),textarea,select,button:not([data-act])').forEach((n) => n.remove());
  root.querySelectorAll('*').forEach((el) => {
    for (const a of Array.from(el.attributes)) {
      const n = a.name.toLowerCase();
      if (n.startsWith('on')) el.removeAttribute(a.name);
      else if ((n === 'href' || n === 'src' || n === 'xlink:href') && !SAFE_URL.test(a.value) && /^\s*[a-z][\w+.-]*:/i.test(a.value)) el.removeAttribute(a.name);
    }
  });
}

function render(text, o) {
  opts = o || {};
  S = opts.strings || {};
  blocks = []; remote = [];
  const f = {};
  for (const k of opts.features || []) f[k] = true;
  document.documentElement.style.setProperty('--font-size', (opts.fontSize || 16) + 'px');
  document.body.classList.toggle('wide', !!opts.wide);
  let base = document.querySelector('base');
  if (opts.base) { if (!base) { base = document.createElement('base'); document.head.appendChild(base); } base.href = opts.base; }
  const md = makeMd(f, opts.dialect || 'auto');
  const env = {};
  let html = md.render(preprocess(text), env);
  if (md.__frontMatter !== undefined) html = frontMatterCard(md.__frontMatter) + html;
  const article = document.getElementById('doc');
  const tpl = document.createElement('template');
  tpl.innerHTML = html;
  sanitize(tpl.content);
  // Heading ids for the table of contents.
  // Ids come from the Swift outline (same slugs) so the table of contents and the page agree;
  // a heading Swift didn't see (raw HTML, a dialect quirk) gets its own slug.
  const used = new Set();
  const known = opts.headings || [];
  let next = 0;
  const norm = (x) => x.replace(/\s+/g, ' ').trim().toLowerCase();
  tpl.content.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach((h) => {
    const text = norm(h.textContent), level = +h.tagName[1];
    let j = -1;
    for (let k = next; k < Math.min(known.length, next + 4); k++) { if (norm(known[k].title) === text) { j = k; break; } }
    if (j < 0 && next < known.length && known[next].level === level) j = next;
    if (j >= 0 && !used.has(known[j].slug)) { h.id = known[j].slug; used.add(h.id); next = j + 1; }
    else h.id = slug(h.textContent.trim(), used);
  });
  tpl.content.querySelectorAll('nav[data-toc]').forEach((n) => { n.innerHTML = tocHTML(); });
  tpl.content.querySelectorAll('img[width$="%"]').forEach((img) => { img.style.width = img.getAttribute('width'); img.removeAttribute('width'); });
  tpl.content.querySelectorAll('table').forEach((t) => { const w = document.createElement('div'); w.className = 'table-wrap'; t.replaceWith(w); w.appendChild(t); });
  article.replaceChildren(tpl.content);
  searchState = null;
  renderDiagrams();
  renderInlineMath();
  if (opts.remoteImages) remote.forEach((r) => post({ type: 'image', id: r.id, src: r.src }));
  if (opts.scrollTo) scrollToId(opts.scrollTo, false);
  else {
    pinned = null;
    if (opts.scrollY != null) window.scrollTo(0, opts.scrollY);
    reportActive(true);
  }
  return { blocks: blocks.length, headings: used.size };
}

// ---------- Diagrams and math (lazy) ----------

function loadScript(src) {
  return new Promise((resolve, reject) => { const s = document.createElement('script'); s.src = src; s.onload = resolve; s.onerror = reject; document.head.appendChild(s); });
}
function loadCSS(href) { const l = document.createElement('link'); l.rel = 'stylesheet'; l.href = href; document.head.appendChild(l); }

function figure(i) { return document.querySelector(`figure.code[data-index="${i}"]`); }

function setDiagramHTML(i, html, isError) {
  const fig = figure(i); if (!fig) return;
  const box = fig.querySelector('.diagram');
  box.innerHTML = html;
  fig.classList.toggle('failed', !!isError);
}

async function ensureMermaid() {
  if (mermaidState === 'ready') return true;
  if (mermaidState === 'failed') return false;
  if (mermaidState === 'idle') {
    mermaidState = loadScript('lectern://app/mermaid.min.js').then(() => { mermaidState = 'ready'; }, () => { mermaidState = 'failed'; });
  }
  await mermaidState;
  return mermaidState === 'ready';
}

async function ensureKatex() {
  if (katexState === 'ready') return true;
  if (katexState === 'failed') return false;
  if (katexState === 'idle') {
    loadCSS('lectern://app/katex/katex.min.css');
    katexState = loadScript('lectern://app/katex/katex.min.js').then(() => { katexState = 'ready'; }, () => { katexState = 'failed'; });
  }
  await katexState;
  return katexState === 'ready';
}

let mermaidSeq = 0;
async function renderMermaid(list) {
  if (!list.length || !(await ensureMermaid())) { list.forEach((b) => setDiagramHTML(b.index, `<span class="note">${esc(S.diagramFailed)}</span>`, true)); return; }
  window.mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', theme: isDark() ? 'dark' : 'default', fontFamily: '-apple-system, system-ui, sans-serif' });
  for (const b of list) {
    try {
      const { svg } = await window.mermaid.render('mmd' + (mermaidSeq++), b.code);
      setDiagramHTML(b.index, svg);
    } catch (e) {
      setDiagramHTML(b.index, `<span class="note">${esc(S.diagramFailed)}</span>`, true);
      document.querySelectorAll('[id^="dmmd"]').forEach((n) => n.remove());
    }
  }
}

async function renderMath(list) {
  if (!list.length) return;
  if (!(await ensureKatex())) { list.forEach((b) => setDiagramHTML(b.index, `<span class="note">${esc(S.diagramFailed)}</span>`, true)); return; }
  for (const b of list) {
    const box = document.createElement('div');
    try { window.katex.render(b.code, box, { displayMode: true, throwOnError: false }); setDiagramHTML(b.index, box.innerHTML); }
    catch (e) { setDiagramHTML(b.index, `<span class="note">${esc(S.diagramFailed)}</span>`, true); }
  }
}

async function renderInlineMath() {
  const spans = Array.from(document.querySelectorAll('.math-inline[data-tex]'));
  if (!spans.length || !(await ensureKatex())) return;
  for (const s of spans) { try { window.katex.render(s.dataset.tex, s, { throwOnError: false }); } catch (e) { /* keep source */ } }
}

function renderDiagrams() {
  renderMermaid(blocks.filter((b) => b.diagram === 'mermaid'));
  renderMath(blocks.filter((b) => b.diagram === 'math'));
  blocks.filter((b) => b.diagram === 'plantuml').forEach((b) => post({ type: 'plantuml', index: b.index, source: b.code }));
}

// Swift answers PlantUML requests: { svg } | { error } | { consent: true }.
function setPlantUML(index, r) {
  const fig0 = figure(index); if (fig0) { const n = fig0.querySelector('.pnote'); if (n) n.remove(); }
  if (r.svg) {
    if (fig0) { fig0.dataset.view = 'diagram'; fig0.querySelectorAll('.seg button').forEach((x) => x.classList.toggle('on', x.dataset.act === 'diagram')); if (blocks[index]) blocks[index].view = 'diagram'; }
    const box = document.createElement('div'); box.innerHTML = r.svg;
    sanitize(box);
    setDiagramHTML(index, box.innerHTML);
  } else if (r.consent) {
    // No local plantuml and no consent for a server: show the source with a hint.
    const fig = figure(index); if (!fig) return;
    fig.dataset.view = 'code';
    fig.querySelectorAll('.seg button').forEach((x) => x.classList.toggle('on', x.dataset.act === 'code'));
    const b = blocks[index]; if (b) b.view = 'code';
    if (!fig.querySelector('.pnote')) {
      const n = document.createElement('div'); n.className = 'pnote';
      n.innerHTML = `<span class="note">${esc(S.plantumlLocal)}</span> <button class="link" data-act="plantuml-server">${esc(S.plantumlServer)}</button>`;
      fig.querySelector('.code-head').after(n);
    }
    setDiagramHTML(index, `<span class="note">${esc(S.plantumlLocal)}</span>`, true);
  } else {
    setDiagramHTML(index, `<span class="note">${esc(r.error || S.diagramFailed)}</span>`, true);
  }
}

window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => {
  renderMermaid(blocks.filter((b) => b.diagram === 'mermaid'));
});

// ---------- Interaction ----------

let langMenu = null;
function closeLangMenu() { if (langMenu) { langMenu.remove(); langMenu = null; post({ type: 'inputFocus', on: false }); } }

function openLangMenu(fig, btn) {
  closeLangMenu();
  const b = blocks[+fig.dataset.index];
  const menu = document.createElement('div');
  menu.className = 'lang-menu';
  menu.innerHTML = `<input type="search" placeholder="${esc(S.findLanguage)}"><div class="items"></div>`;
  const items = menu.querySelector('.items');
  const all = hljs.listLanguages().map((l) => [l, (hljs.getLanguage(l) && hljs.getLanguage(l).name) || l]).sort((a, c) => a[1].localeCompare(c[1]));
  const base = [['auto', S.autoDetect], ...PRESETS, ['text', S.plainText], ['mermaid', 'Mermaid'], ['plantuml', 'PlantUML'], ['latex', S.latex]];
  const fill = (q) => {
    const list = q ? [...base, ...all].filter((x, i, arr) => x[1].toLowerCase().includes(q) && arr.findIndex((y) => y[0] === x[0]) === i) : base;
    const cur = b.mode === 'manual' ? b.lang : 'auto';
    items.innerHTML = list.slice(0, 80).map(([id, name]) => `<button data-lang="${esc(id)}"><span class="check">${id === cur ? '✓' : ''}</span>${esc(name)}</button>`).join('');
  };
  fill('');
  const input = menu.querySelector('input');
  input.addEventListener('input', () => fill(input.value.trim().toLowerCase()));
  input.addEventListener('keydown', (e) => { if (e.key === 'Escape') closeLangMenu(); if (e.key === 'Enter') { const first = items.querySelector('button'); if (first) first.click(); } });
  items.addEventListener('click', (e) => {
    const x = e.target.closest('button[data-lang]'); if (!x) return;
    setLanguage(b, x.dataset.lang === 'auto' ? null : x.dataset.lang);
    closeLangMenu();
  });
  fig.appendChild(menu);
  menu.style.left = btn.offsetLeft + 'px';
  post({ type: 'inputFocus', on: true });
  setTimeout(() => input.focus(), 0);
}

function setLanguage(b, lang) {
  const info = blockInfo(b.code, b.declared, lang);
  Object.assign(b, info, { view: info.diagram ? 'diagram' : 'code' });
  const fig = figure(b.index);
  const tpl = document.createElement('template'); tpl.innerHTML = blockHTML(b).trim();
  fig.replaceWith(tpl.content.firstChild);
  if (b.diagram === 'mermaid') renderMermaid([b]);
  else if (b.diagram === 'math') renderMath([b]);
  else if (b.diagram === 'plantuml') post({ type: 'plantuml', index: b.index, source: b.code });
  post({ type: 'lang', key: b.key, lang: lang || '' });
}

document.addEventListener('click', (e) => {
  const act = e.target.closest('[data-act]');
  if (langMenu && !e.target.closest('.lang-menu')) closeLangMenu();
  if (act) {
    const fig = act.closest('figure.code');
    const b = fig ? blocks[+fig.dataset.index] : null;
    switch (act.dataset.act) {
      case 'copy':
        post({ type: 'copy', text: b.code });
        act.innerHTML = ICON_DONE + `<span>${esc(S.copied)}</span>`;
        setTimeout(() => { act.innerHTML = ICON_COPY + `<span>${esc(S.copy)}</span>`; }, 1500);
        break;
      case 'lang': if (!langMenu) openLangMenu(fig, act); e.stopPropagation(); break;
      case 'diagram': case 'code':
        b.view = act.dataset.act; fig.dataset.view = b.view;
        fig.querySelectorAll('.seg button').forEach((x) => x.classList.toggle('on', x.dataset.act === b.view));
        break;
      case 'plantuml-server': post({ type: 'plantumlServer', index: b.index, source: b.code }); break;
      case 'image': {
        const span = act.closest('.remote-img');
        const r = remote.find((x) => x.id === span.id);
        act.disabled = true; act.textContent = S.loading || '…';
        post({ type: 'image', id: r.id, src: r.src });
        break;
      }
      case 'open': post({ type: 'open', url: act.dataset.url }); break;
    }
    e.preventDefault();
    return;
  }
  const sp = e.target.closest('.spoiler');
  if (sp) { sp.classList.toggle('shown'); return; }
  const a = e.target.closest('a[href]');
  if (a) {
    e.preventDefault();
    const href = a.getAttribute('href');
    if (href.startsWith('#')) { scrollToId(decodeURIComponent(href.slice(1)), true); return; }
    post({ type: 'open', url: a.href });
  }
});

document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && langMenu) closeLangMenu();
});

function setImage(id, r) {
  const span = document.getElementById(id); if (!span) return;
  const item = remote.find((x) => x.id === id);
  if (r.data) {
    const img = document.createElement('img');
    img.src = r.data; img.alt = item ? item.alt : '';
    if (item && item.width) { if (/%$/.test(item.width)) img.style.width = item.width; else img.width = +item.width; }
    span.replaceWith(img);
  } else {
    span.innerHTML = `<span class="note">${esc(r.error || S.imageFailed)}</span> <button class="link" data-act="open" data-url="${esc(item ? item.src : '')}">${esc(S.openInBrowser)}</button>`;
  }
}

// ---------- Scrolling and the active heading ----------

function headings() { return Array.from(document.querySelectorAll('#doc h1, #doc h2, #doc h3, #doc h4, #doc h5, #doc h6')); }

function scrollToId(id, smooth) {
  const el = document.getElementById(id);
  if (!el) return;
  const top = el.getBoundingClientRect().top + window.scrollY - (opts.topInset || 0) - 12;
  window.scrollTo({ top, behavior: smooth ? 'smooth' : 'auto' });
  // The chosen heading stays active while the page scrolls to it (and after, when the page ends before it
  // reaches the top), until the reader scrolls on their own.
  pinned = id;
  lastActive = id;
  post({ type: 'active', id });
}

let lastActive = null, ticking = false, pinned = null;
for (const t of ['wheel', 'keydown', 'mousedown', 'touchstart']) {
  window.addEventListener(t, () => { pinned = null; }, { passive: true, capture: true });
}
function activeId() {
  const hs = headings();
  const line = (opts.topInset || 0) + 24;
  let cur = hs.length ? hs[0].id : null;
  for (const h of hs) { if (h.getBoundingClientRect().top <= line) cur = h.id; else break; }
  return cur;
}
function reportActive(force) {
  if (pinned && !force) return;
  const id = activeId();
  if (force || id !== lastActive) { lastActive = id; post({ type: 'active', id }); }
}
window.addEventListener('scroll', () => {
  if (ticking) return;
  ticking = true;
  requestAnimationFrame(() => { ticking = false; reportActive(false); post({ type: 'scroll', y: Math.round(window.scrollY) }); });
}, { passive: true });

// ---------- Search ----------

let searchState = null;

function clearMarks() {
  document.querySelectorAll('#doc mark.hit').forEach((m) => { const p = m.parentNode; p.replaceChild(document.createTextNode(m.textContent), m); p.normalize(); });
  searchState = null;
}

function search(query) {
  clearMarks();
  const q = query.toLowerCase();
  if (q.length < 2) return { count: 0, sections: {}, results: [] };
  const root = document.getElementById('doc');
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => {
      if (n.nodeType === 1) {
        if (n.matches('.code-head, .lang-menu, .diagram, script, style, svg, .katex-mathml')) return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_SKIP;
      }
      return NodeFilter.FILTER_ACCEPT;
    },
  });
  const texts = [];
  let section = null, title = '';
  const sectionOf = new Map();
  for (let n = walker.nextNode(); n; n = walker.nextNode()) {
    const h = n.parentElement.closest('h1,h2,h3,h4,h5,h6');
    if (h) { section = h.id; title = h.textContent; }
    texts.push(n); sectionOf.set(n, [section, title]);
  }
  const marks = [], sections = {}, results = [];
  for (const node of texts) {
    const s = node.nodeValue, low = s.toLowerCase();
    let i = low.indexOf(q);
    if (i < 0) continue;
    const [sec, ttl] = sectionOf.get(node);
    const parts = [];
    let last = 0;
    while (i >= 0) {
      parts.push([last, i]);
      if (results.length < 300) results.push({ section: sec, title: ttl, before: s.slice(Math.max(0, i - 30), i), hit: s.slice(i, i + q.length), after: s.slice(i + q.length, i + q.length + 50) });
      if (sec) sections[sec] = (sections[sec] || 0) + 1;
      last = i + q.length;
      i = low.indexOf(q, last);
    }
    const frag = document.createDocumentFragment();
    for (const [from, at] of parts) {
      if (at > from) frag.appendChild(document.createTextNode(s.slice(from, at)));
      const m = document.createElement('mark'); m.className = 'hit'; m.textContent = s.slice(at, at + q.length);
      frag.appendChild(m); marks.push(m);
    }
    if (last < s.length) frag.appendChild(document.createTextNode(s.slice(last)));
    node.parentNode.replaceChild(frag, node);
  }
  searchState = { marks, current: -1 };
  return { count: marks.length, sections, results };
}

function setCurrent(i) {
  if (!searchState || !searchState.marks.length) return;
  const old = searchState.marks[searchState.current];
  if (old) old.classList.remove('current');
  searchState.current = i;
  const m = searchState.marks[i];
  if (!m) return;
  m.classList.add('current');
  const fig = m.closest('figure.code');
  if (fig && fig.dataset.view === 'diagram') { fig.dataset.view = 'code'; }
  const d = m.closest('details'); if (d) d.open = true;
  const r = m.getBoundingClientRect();
  const top = (opts.topInset || 0) + 40, bottom = window.innerHeight - (opts.bottomInset || 0) - 40;
  pinned = null;
  if (r.top < top || r.bottom > bottom) window.scrollTo({ top: window.scrollY + r.top - window.innerHeight / 3, behavior: 'smooth' });
}

// ---------- API for Swift ----------

window.lectern = {
  render,
  search,
  setCurrent,
  clearSearch: clearMarks,
  scrollTo: (id) => scrollToId(id, true),
  setFontSize: (px) => { opts.fontSize = px; document.documentElement.style.setProperty('--font-size', px + 'px'); },
  setWide: (on) => { opts.wide = on; document.body.classList.toggle('wide', on); },
  setInsets: (top, bottom) => { opts.topInset = top; opts.bottomInset = bottom; document.documentElement.style.setProperty('--top-inset', top + 'px'); document.documentElement.style.setProperty('--bottom-inset', bottom + 'px'); },
  setPlantUML,
  setImage,
  activeHeading: () => activeId(),
  scrollY: () => window.scrollY,
  plainText: () => document.getElementById('doc').innerText,
  html: () => {
    const c = document.getElementById('doc').cloneNode(true);
    c.querySelectorAll('.code-head, .lang-menu, .diagram, mark.hit').forEach((n) => { if (n.matches('mark')) n.replaceWith(n.textContent); else n.remove(); });
    return c.innerHTML;
  },
  blockCount: () => blocks.length,
  diagramStates: () => blocks.filter((b) => b.diagram).map((b) => { const f = figure(b.index); return { kind: b.diagram, ok: !!(f && f.querySelector('.diagram svg, .diagram .katex')), failed: !!(f && f.classList.contains('failed')) }; }),
};
post({ type: 'ready' });
