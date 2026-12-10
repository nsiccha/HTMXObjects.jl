// FlatPPL lexical highlighting for CodeMirror's stream parser. The rules follow
// the canonical TextMate grammar of flatppl-grammars (textmate/
// flatppl.tmLanguage.json): `#` and `###` comments, `%` and `%%%` doc-comments
// (prose, with an optional `md`/`typ` tag), strings, numbers, member access and
// operators. Its words come from the vendored keyword-lists.json, from which
// upstream generates every one of its grammars. Highlighting, not parsing.
import lists from './vendor/flatppl-grammars/keyword-lists.json' with {type: 'json'};

// Each upstream word category's CodeMirror token. The model-building vocabulary
// reads as keywords, distributions and predefined sets as types, and ordinary
// functions stay unstyled, as builtins are in the Julia, R and Python modes.
export const categoryStyles = {
  'special-operation': 'keyword', 'measure-combinator': 'keyword',
  'analysis-operation': 'keyword', 'higher-order': 'keyword',
  'selector-keyword': 'keyword', 'reserved-name': 'keyword',
  'kernel': 'typeName', 'predefined-set': 'typeName',
  'set-constructor': 'builtin', 'builtin-function': 'builtin',
  'constant': 'number',
};

const words = new Map();
for (const {tm_key, tm_suffix, words: list} of lists.categories) {
  // A new upstream category must be given a style here, not dropped silently;
  // build.mjs imports this module, so the build fails on one.
  if (!(tm_key in categoryStyles)) throw Error(`FlatPPL word category ${tm_key} has no highlighting style`);
  // A suffix limits the words to calls, e.g. `real(x)` but not a binding `real`.
  const call = tm_suffix ? new RegExp(`^(?:${tm_suffix})`) : null;
  for (const word of list) words.set(word, {style: categoryStyles[tm_key], call});
}
// Word operators (`in`) are keywords.
for (const op of lists.operators) if (/^\w+$/.test(op)) words.set(op, {style: 'keyword', call: null});

const docFence = /^[ \t]*%%%(?:md|typ)?[ \t]*$/, docClose = /^[ \t]*%%%[ \t]*$/;
const commentFence = /^[ \t]*###[ \t]*$/;
const digits = '[0-9]+(?:_[0-9]+)*', exponent = `(?:[eE][+-]?${digits})`;
const number = new RegExp(`^(?:0x[0-9a-fA-F]+(?:_[0-9a-fA-F]+)*|${digits}(?:\\.(?:${digits})?)?${exponent}?)`);
const leadingDotNumber = new RegExp(`^\\.${digits}${exponent}?`);

function string(stream, state) {
  let escaped = false, ch;
  while ((ch = stream.next()) != null) {
    if (ch === '"' && !escaped) { state.string = false; return 'string'; }
    escaped = !escaped && ch === '\\';
  }
  state.string = true;  // a string may span lines
  return 'string';
}

export const flatppl = {
  name: 'flatppl',
  startState: () => ({block: null, string: false}),
  token(stream, state) {
    if (state.block) {
      const doc = state.block === 'doc';
      if (stream.sol() && stream.match(doc ? docClose : commentFence)) state.block = null;
      else stream.skipToEnd();
      return doc ? 'docComment' : 'comment';
    }
    if (state.string) return string(stream, state);
    if (stream.sol()) {
      if (stream.match(docFence)) { state.block = 'doc'; return 'docComment'; }
      if (stream.match(commentFence)) { state.block = 'comment'; return 'comment'; }
    }
    if (stream.eatSpace()) return null;
    const ch = stream.peek();
    if (ch === '%') { stream.skipToEnd(); return 'docComment'; }
    if (ch === '#') { stream.skipToEnd(); return 'comment'; }
    if (stream.eat('"')) return string(stream, state);
    if (stream.match(number)) return 'number';
    if (ch === '.') {
      if (!/[\w.]/.test(stream.string.charAt(stream.pos - 1)) && stream.match(leadingDotNumber)) return 'number';
      if (stream.match(/^\.(?:==|!=|<=|>=|&&|\|\||[+\-*\/^<>!])/) || stream.match(/^\.(?=\()/)) return 'operator';
      // A field or axis name, never a keyword: `.real`, `[.i, .k]`, `.sigma^`.
      if (stream.match(/^\.(?:[a-zA-Z][a-zA-Z0-9_]*[a-zA-Z0-9]|[a-zA-Z])[\^_]?/)) return 'propertyName';
    }
    const name = stream.match(/^[a-zA-Z_][a-zA-Z0-9_]*/);
    if (name) {
      const word = name[0];
      // Placeholders `_x_` and the hole `_`.
      if (word === '_' || /^_[a-zA-Z][a-zA-Z0-9_]*_$/.test(word)) return 'variable-2';
      const known = words.get(word);
      if (known && (!known.call || stream.match(known.call, false))) return known.style;
      return 'variable';
    }
    // Bindings: `=`, `~`, the aggregate `:=` and the lambda `->`.
    if (stream.match(/^(?::=|->|~)/)) return 'keyword';
    if (stream.match(/^(?:==|!=|<=|>=|&&|\|\|)/)) return 'operator';
    if (stream.eat('=')) return 'keyword';
    if (stream.match(/^[+\-*\/^<>!:]/)) return 'operator';
    stream.next();
    return null;
  },
  languageData: {commentTokens: {line: '#'}},
};
