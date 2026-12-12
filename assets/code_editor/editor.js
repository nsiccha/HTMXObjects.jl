import {EditorState, Text} from '@codemirror/state';
import {EditorView, keymap, lineNumbers, highlightActiveLineGutter, drawSelection,
  highlightActiveLine, highlightSpecialChars} from '@codemirror/view';
import {defaultKeymap, history, historyKeymap, isolateHistory} from '@codemirror/commands';
import {StreamLanguage, syntaxHighlighting, bracketMatching,
  indentOnInput} from '@codemirror/language';
import {searchKeymap, highlightSelectionMatches} from '@codemirror/search';
import {closeBrackets, closeBracketsKeymap} from '@codemirror/autocomplete';
import {setDiagnostics, lintGutter, lintKeymap} from '@codemirror/lint';
import {julia} from '@codemirror/legacy-modes/mode/julia';
import {r} from '@codemirror/legacy-modes/mode/r';
import {python} from '@codemirror/legacy-modes/mode/python';
import {clike} from '@codemirror/legacy-modes/mode/clike';
import {classHighlighter} from '@lezer/highlight';
import {flatppl} from './flatppl.js';

// Use CodeMirror's C-like lexer for Stan's lexical syntax, with Stan's block/type
// vocabulary. This is highlighting, not parsing or validation of a Stan model.
const words = text => Object.fromEntries(text.split(' ').map(word => [word, true]));
const stan = clike({
  keywords: words('functions data transformed parameters model generated quantities for in while if else return break continue profile target'),
  types: words('void int real vector row_vector matrix array complex complex_vector complex_row_vector complex_matrix ordered positive_ordered simplex unit_vector corr_matrix cov_matrix cholesky_factor_corr cholesky_factor_cov tuple'),
  builtin: words('print reject get_lp increment_log_prob'),
  isOperatorChar: /[+\-*&%=<>!?|\/~^]/,
});
const languages = {julia, stan, r, python, flatppl};
const selector = '[data-htmxo-code-editor]';

// One runtime, even when several swapped fragments carry the inline bundle.
if (!window.htmxoCodeEditor) {
  const editors = new Map();
  const pending = new WeakSet();
  const savedValues = new WeakMap();
  const isolateControls = scope => {
    for (const control of [
      ...(scope.matches?.('input, select, textarea, button') ? [scope] : []),
      ...scope.querySelectorAll?.('input, select, textarea, button') || [],
    ]) if (control.closest('[data-code-editor-host]')) control.setAttribute('form', '');
  };
  const text = entry => entry.view.state.doc.toString();
  const descendants = scope => [
    ...(scope.matches?.(selector) ? [scope] : []),
    ...scope.querySelectorAll?.(selector) || [],
  ];
  const report = (root, error) => {
    console.error('code_editor:', error);
    root.dispatchEvent(new CustomEvent('htmxo:code-editor-error', {bubbles: true, detail: {error}}));
  };
  const find = sourceId => {
    const matches = [...editors.values()].filter(e => e.root.isConnected && e.config.source_id === sourceId);
    // Never choose a different card when a caller accidentally duplicates an id.
    return matches.length === 1 ? matches[0] : null;
  };
  function offset(doc, line, column) {
    if (!Number.isSafeInteger(line) || line < 1 || line > doc.lines ||
        !Number.isSafeInteger(column) || column < 1) return null;
    const row = doc.line(line);
    let index = 0, col = 1;
    // Columns count Unicode scalar values, not UTF-8 bytes or UTF-16 units.
    for (const scalar of row.text) {
      if (col === column) break;
      index += scalar.length;
      col++;
    }
    return col === column ? row.from + index : null;
  }
  function diagnostic(entry, d) {
    if (!d || d.source_id !== entry.config.source_id || typeof d.message !== 'string' ||
        !['error', 'warning', 'info', 'hint'].includes(d.severity ?? 'error')) return null;
    const from = offset(entry.view.state.doc, d.line, d.column);
    const to = offset(entry.view.state.doc, d.end_line ?? d.line, d.end_column ?? d.column);
    if (from === null || to === null || to < from) return null;
    return {from, to, severity: d.severity ?? 'error', message: d.message};
  }
  function applyDiagnostics(entry, diagnostics, value) {
    if (value !== text(entry) || !Array.isArray(diagnostics)) return false;
    const converted = diagnostics.map(d => diagnostic(entry, d));
    if (converted.some(d => d === null)) return false;
    entry.diagnostics = converted;
    entry.diagnosticValue = value;
    entry.view.dispatch(setDiagnostics(entry.view.state, converted));
    entry.view.contentDOM.setAttribute('aria-invalid', String(converted.some(d => d.severity === 'error')));
    const buttons = diagnostics.map((d, index) => {
      const button = document.createElement('button');
      button.type = 'button';
      button.dataset.codeEditorFocus = entry.config.source_id;
      button.dataset.diagnosticIndex = String(index);
      button.textContent = `${d.line}:${d.column} — ${d.message}`;
      return button;
    });
    entry.diagnosticList.replaceChildren(...buttons);
    return true;
  }
  function notify(entry, type) {
    entry.field.dispatchEvent(new Event(type, {bubbles: true}));
  }
  function sync(entry) {
    entry.field.value = text(entry);
    entry.fallback.value = entry.field.value;
  }
  function change(entry) {
    if (entry.changed) {
      entry.changed = false;
      notify(entry, 'change');
    }
  }
  function destroy(root) {
    pending.delete(root);
    const entry = editors.get(root);
    if (!entry) return;
    sync(entry);
    savedValues.set(root, {value: text(entry), fallback: entry.fallback.value});
    entry.listeners.abort();
    entry.view.destroy();
    entry.host.replaceChildren();
    entry.host.hidden = true;
    entry.field.remove();
    entry.fallback.name = entry.config.name;
    entry.fallback.hidden = false;
    root.removeAttribute('data-code-editor-ready');
    editors.delete(root);
  }
  function mount(root) {
    if (!root.isConnected || editors.has(root)) return;
    const fallback = root.querySelector('textarea');
    const host = root.querySelector('[data-code-editor-host]');
    const diagnosticList = root.querySelector('[data-code-editor-diagnostics]');
    // A head script can see the root while the parser is still inside the
    // textarea. Leave the native field untouched until all three children exist.
    if (!fallback || !host || !diagnosticList) {
      pending.add(root);
      return;
    }
    pending.delete(root);
    let entry;
    try {
      const config = JSON.parse(root.getAttribute('data-htmxo-code-editor'));
      if (!(config.language in languages) && config.language !== 'text') throw Error('Unsupported editor language');
      // Preserve text typed into the fallback before assets arrive.
      const saved = savedValues.get(root);
      const value = saved && fallback.value === saved.fallback ? saved.value :
        fallback.value === fallback.defaultValue ? config.value : fallback.value;
      const field = document.createElement('input');
      field.type = 'hidden';
      field.name = config.name;
      field.value = value;
      entry = {root, config, fallback, host, diagnosticList, field, changed: false,
        diagnostics: [], diagnosticValue: value, listeners: new AbortController()};
      const extensions = [
        EditorState.lineSeparator.of('\n'), EditorState.readOnly.of(config.readonly),
        EditorView.editable.of(!config.readonly),
        EditorView.contentAttributes.of({
          'aria-label': config.label, 'aria-labelledby': config.label_id,
          'aria-readonly': String(config.readonly), 'tabindex': '0',
        }),
        lineNumbers(), highlightActiveLineGutter(), drawSelection(), highlightSpecialChars(),
        history(), indentOnInput(), bracketMatching(), closeBrackets(), highlightActiveLine(),
        highlightSelectionMatches(), syntaxHighlighting(classHighlighter), lintGutter(),
        // Tab remains browser focus navigation; CodeMirror's normal indentation
        // commands are available through Ctrl-[ / Ctrl-]. No keyboard trap.
        keymap.of([...closeBracketsKeymap, ...defaultKeymap, ...historyKeymap, ...searchKeymap, ...lintKeymap]),
        EditorView.updateListener.of(update => {
          if (!update.docChanged) return;
          sync(entry);
          entry.changed = true;
          entry.diagnostics = [];
          entry.diagnosticValue = null;
          entry.diagnosticList.replaceChildren();
          entry.view.contentDOM.setAttribute('aria-invalid', 'false');
          // Clear after the current update; CodeMirror forbids nested dispatch.
          queueMicrotask(() => {
            if (editors.get(root) === entry && entry.diagnosticValue === null)
              entry.view.dispatch(setDiagnostics(entry.view.state, []));
          });
          notify(entry, 'input');
        }),
        EditorView.domEventHandlers({blur() { change(entry); }}),
      ];
      if (config.language !== 'text') extensions.push(StreamLanguage.define(languages[config.language]));
      host.hidden = false;
      entry.view = new EditorView({parent: host, state: EditorState.create({doc: Text.of(value.split('\n')), extensions})});
      // The named field below is the component's single form/event boundary.
      // Native contenteditable events and search-panel controls stay internal.
      for (const type of ['input', 'change']) host.addEventListener(type, event => event.stopPropagation(), {signal: entry.listeners.signal});
      isolateControls(host);
      // Only remove the functioning native form control after construction works.
      root.append(field);
      fallback.removeAttribute('name');
      fallback.hidden = true;
      editors.set(root, entry);
      root.setAttribute('data-code-editor-ready', '');
      if (value === config.value && !applyDiagnostics(entry, config.diagnostics, config.value))
        report(root, Error('Invalid or stale source diagnostics'));
    } catch (error) {
      if (entry?.view) entry.view.destroy();
      entry?.listeners.abort();
      entry?.field.remove();
      host.replaceChildren();
      host.hidden = true;
      fallback.hidden = false;
      if (entry) fallback.name = entry.config.name;
      editors.delete(root);
      root.removeAttribute('data-code-editor-ready');
      report(root, error);
    }
  }
  function init(scope = document) { descendants(scope).forEach(mount); }
  const api = {
    mount: init,
    destroy(scope) { descendants(scope).forEach(destroy); },
    getValue(sourceId) { const entry = find(sourceId); return entry ? text(entry) : null; },
    setValue(sourceId, value) {
      const entry = find(sourceId);
      if (!entry || typeof value !== 'string') return false;
      if (value !== text(entry)) entry.view.dispatch({changes: {from: 0, to: entry.view.state.doc.length, insert: Text.of(value.split('\n'))}, annotations: isolateHistory.of('full')});
      return true;
    },
    setDiagnostics(sourceId, diagnostics, value) {
      const entry = find(sourceId);
      return !!entry && applyDiagnostics(entry, diagnostics, value);
    },
    focusDiagnostic(sourceId, index) {
      const entry = find(sourceId);
      if (!entry || entry.diagnosticValue !== text(entry) || !Number.isSafeInteger(index)) return false;
      const d = entry.diagnostics[index];
      if (!d) return false;
      entry.view.dispatch({selection: {anchor: d.from, head: d.to}, effects: EditorView.scrollIntoView(d.from, {y: 'center'})});
      entry.view.focus();
      return true;
    },
  };
  window.htmxoCodeEditor = api;
  document.addEventListener('htmx:load', e => init(e.detail?.elt || e.target));
  document.addEventListener('htmx:beforeCleanupElement', e => api.destroy(e.detail?.elt || e.target));
  document.addEventListener('focusin', e => isolateControls(e.target), true);
  document.addEventListener('reset', e => queueMicrotask(() => {
    if (e.defaultPrevented) return;
    for (const entry of editors.values()) if (entry.fallback.form === e.target) {
      api.setValue(entry.config.source_id, entry.config.value);
      entry.changed = false;
      applyDiagnostics(entry, entry.config.diagnostics, entry.config.value);
    }
  }));
  document.addEventListener('click', e => {
    const button = e.target.closest?.('[data-code-editor-focus]');
    if (button && api.focusDiagnostic(button.dataset.codeEditorFocus, Number(button.dataset.diagnosticIndex))) e.preventDefault();
    const label = e.target.closest?.('label[data-code-editor-label]');
    if (label) { const entry = editors.get(label.closest(selector)); if (entry) { e.preventDefault(); entry.view.focus(); } }
  });
  // Also cover native DOM removal and fragments inserted without HTMX. There is
  // one observer for the page; each editor's own DOM listeners die with its view.
  new MutationObserver(records => {
    for (const [root] of editors) if (!root.isConnected) destroy(root);
    for (const {target, addedNodes} of records) {
      // The parser adds the remaining children to the existing root, which
      // won't appear among the added nodes a second time.
      if (addedNodes.length && pending.has(target)) mount(target);
      for (const node of addedNodes) if (node.nodeType === 1) { isolateControls(node); init(node); }
    }
  }).observe(document.documentElement, {subtree: true, childList: true});
  document.addEventListener('DOMContentLoaded', () => init(), {once: true});
}
window.htmxoCodeEditor.mount(document);
