// Language tables and detection shared by the renderer (render.js) and the source-view highlighter (highlight.js).
export const AUTO_SUBSET = ['python', 'javascript', 'typescript', 'swift', 'kotlin', 'java', 'go', 'rust', 'c', 'cpp', 'csharp',
  'ruby', 'php', 'bash', 'shell', 'sql', 'json', 'yaml', 'xml', 'css', 'scss', 'markdown', 'dockerfile', 'ini', 'diff',
  'objectivec', 'lua', 'r', 'dart', 'makefile', 'graphql', 'powershell'];
export const PRESETS = [['python', 'Python'], ['javascript', 'JavaScript'], ['typescript', 'TypeScript'], ['swift', 'Swift'],
  ['kotlin', 'Kotlin'], ['java', 'Java'], ['go', 'Go'], ['rust', 'Rust'], ['c', 'C'], ['cpp', 'C++'], ['csharp', 'C#'],
  ['ruby', 'Ruby'], ['php', 'PHP'], ['bash', 'Bash'], ['sql', 'SQL'], ['json', 'JSON'], ['yaml', 'YAML'], ['xml', 'HTML, XML'],
  ['css', 'CSS'], ['markdown', 'Markdown'], ['dockerfile', 'Dockerfile'], ['diff', 'Diff']];
export const ALIASES = { js: 'javascript', jsx: 'javascript', mjs: 'javascript', ts: 'typescript', tsx: 'typescript', py: 'python',
  sh: 'bash', shell: 'bash', zsh: 'bash', console: 'bash', yml: 'yaml', html: 'xml', svg: 'xml', plist: 'xml', 'c++': 'cpp',
  cs: 'csharp', 'c#': 'csharp', rb: 'ruby', kt: 'kotlin', golang: 'go', rs: 'rust', md: 'markdown', docker: 'dockerfile',
  patch: 'diff', plaintext: 'text', txt: 'text', plain: 'text', puml: 'plantuml', tex: 'latex', math: 'latex', katex: 'latex',
  objc: 'objectivec', jsonc: 'json', stacktrace: 'text' };
export const MERMAID_RE = /^\s*(graph|flowchart|sequenceDiagram|classDiagram|stateDiagram(-v2)?|erDiagram|gantt|pie|journey|gitGraph|mindmap|timeline|quadrantChart|sankey-beta|xychart-beta|block-beta|requirementDiagram|kanban|architecture-beta|C4Context)\b/;
export const PUML_RE = /^\s*@start(uml|mindmap|wbs|gantt|salt|json|yaml)\b/;

export function normalize(declared) {
  const l = (declared || '').trim().split(/\s+/)[0].toLowerCase();
  return ALIASES[l] || l;
}

// Guesses the language of a block without one. Heuristics first (a two-line shell snippet scores as an Apache
// config across all languages), then highlightAuto over a short list of popular languages.
export function detect(hljs, code) {
  const t = code.trim();
  if (!t) return 'text';
  if (MERMAID_RE.test(code)) return 'mermaid';
  if (PUML_RE.test(code)) return 'plantuml';
  if (/^#!.*\b(ba|z)?sh\b/.test(t) || /^\s*\$ \w/m.test(t) || /^\s*(git|brew|npm|yarn|pnpm|cd|sudo|curl|docker|kubectl|pip|swift|xcodebuild) /.test(t)) return 'bash';
  if (/^[[{]/.test(t)) { try { JSON.parse(t); return 'json'; } catch (e) { /* not JSON */ } }
  const r = hljs.highlightAuto(code, AUTO_SUBSET);
  return r.relevance >= 5 && r.language ? (r.language === 'shell' ? 'bash' : r.language) : 'text';
}
