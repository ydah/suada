'use strict';

const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { runInNewContext } = require('node:vm');
const { test } = require('node:test');

test('the extension starts suada lsp, follows the cursor and reveals Alt-clicked source', async () => {
  const callbacks = {};
  const requests = [];
  const uri = { toString: () => 'file:///slides/deck.md' };
  const editor = { document: { uri, fileName: '/slides/deck.md', lineCount: 20 },
    selection: { active: { line: 5, character: 2 } }, revealRange: range => { callbacks.revealed = range; } };
  let resolvePreview;
  const nextPreview = () => new Promise(resolve => { resolvePreview = resolve; });
  const webview = { cspSource: 'https://local.test', asWebviewUri: value => value,
    postMessage: value => resolvePreview(value), onDidReceiveMessage: fn => { callbacks.message = fn; } };
  const panel = { webview, onDidDispose: fn => { callbacks.dispose = fn; }, dispose: () => callbacks.dispose() };
  const vscode = {
    languages: { match: () => 10 }, Uri: { joinPath: () => 'preview.js', parse: value => value, file: value => value },
    ViewColumn: { Beside: 2 }, Position: class { constructor(line) { this.line = line; } },
    Selection: class { constructor(position) { this.active = position; } }, Range: class { constructor(position) { this.start = position; } },
    commands: { registerCommand: (_, fn) => { callbacks.open = fn; } },
    window: { activeTextEditor: editor, createWebviewPanel: () => panel, showTextDocument: async () => editor,
      onDidChangeTextEditorSelection: fn => { callbacks.select = fn; } },
    workspace: { onDidChangeTextDocument: () => {} }
  };
  class LanguageClient {
    constructor(_id, _name, server) {
      assert.equal(server.command, 'suada');
      assert.equal(server.transport, undefined);
      assert.deepEqual([...server.args], ['lsp']);
      this.code2ProtocolConverter = { asPosition: value => value };
    }
    async start() {}
    async stop() {}
    async sendRequest(method, { position }) {
      requests.push([method, position.line]);
      return { html: '<section>slide</section>', assets: {} };
    }
  }
  const module = { exports: {} };
  const imports = { vscode, 'vscode-languageclient/node': { LanguageClient } };
  const code = readFileSync(require.resolve('../../editors/vscode/extension'), 'utf8');
  runInNewContext(code, { module, setTimeout, clearTimeout, require: key => imports[key] || require(key) });
  await module.exports.activate({ extensionUri: uri, subscriptions: [] });
  callbacks.open();
  assert.match(webview.html, /Content-Security-Policy/);
  const first = nextPreview();
  callbacks.message({ ready: true });
  const original = await first;
  assert.equal(original.slide.html, '<section>slide</section>');
  assert.ok(Number.isInteger(original.generation));
  const second = nextPreview();
  editor.selection.active.line = 8;
  callbacks.select({ textEditor: editor });
  const current = await second;
  assert.deepEqual(requests, [['suada/preview', 5], ['suada/preview', 8]]);
  await callbacks.message({ line: 5, generation: original.generation });
  assert.equal(callbacks.revealed, undefined);
  await callbacks.message({ line: 99, generation: current.generation });
  assert.equal(callbacks.revealed, undefined);
  await callbacks.message({ line: 12, generation: current.generation });
  assert.equal(callbacks.revealed.start.line, 12);
  panel.dispose();
  await module.exports.deactivate();
});
