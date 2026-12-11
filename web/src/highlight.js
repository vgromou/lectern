// Source-view highlighter run in JavaScriptCore: returns highlight.js scopes as flat UTF-16 ranges.
import hljs from 'highlight.js';
import { detect, normalize } from './lang.js';

const SCOPES = ['keyword', 'built_in', 'type', 'literal', 'number', 'string', 'regexp', 'comment', 'title', 'attr', 'attribute',
  'meta', 'variable', 'property', 'params', 'symbol', 'section', 'bullet', 'name', 'tag', 'addition', 'deletion', 'quote', 'doctag',
  'selector-tag', 'selector-class', 'selector-id', 'template-variable', 'subst', 'link', 'emphasis', 'strong', 'code'];

function walk(node, scope, pos, out) {
  for (const c of node.children) {
    if (typeof c === 'string') {
      if (scope >= 0 && c.length) out.push(pos, c.length, scope);
      pos += c.length;
    } else {
      const s = c.scope ? SCOPES.indexOf(c.scope.split('.')[0]) : -1;
      pos = walk(c, s >= 0 ? s : scope, pos, out);
    }
  }
  return pos;
}

// lang: a declared fence language ('' when none). Returns { lang, ranges: [start, length, scopeIndex, …] }.
globalThis.lecternHighlight = (code, declared, override) => {
  let lang = override || normalize(declared);
  if (!lang) lang = detect(hljs, code);
  if (lang === 'text' || !hljs.getLanguage(lang)) return { lang, ranges: [] };
  const r = hljs.highlight(code, { language: lang, ignoreIllegals: true });
  const out = [];
  walk(r._emitter.rootNode, -1, 0, out);
  return { lang, ranges: out };
};
globalThis.lecternScopes = SCOPES;
