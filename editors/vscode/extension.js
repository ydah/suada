'use strict';

const vscode = require('vscode');
const { LanguageClient } = require('vscode-languageclient/node');
const { randomBytes } = require('node:crypto');
const { dirname } = require('node:path');

let client;

async function activate(context) {
  const deckSelector = [
    { scheme: 'file', language: 'suada' },
    { scheme: 'file', language: 'markdown', pattern: '**/deck.md' },
    { scheme: 'file', language: 'markdown', pattern: '**/*.suada.md' }
  ];
  client = new LanguageClient('suada', 'Suada', {
    command: 'suada', args: ['lsp']
  }, { documentSelector: [...deckSelector, { scheme: 'file', language: 'css' }, { scheme: 'file', pattern: '**/suada.yml' }] });
  await client.start();

  let panel, source, timer, generation = 0;
  function update() {
    clearTimeout(timer);
    const ticket = ++generation;
    if (!panel || !source) return;
    timer = setTimeout(async () => {
      const result = await client.sendRequest('suada/preview', {
        textDocument: { uri: source.document.uri.toString() },
        position: client.code2ProtocolConverter.asPosition(source.selection.active)
      }).catch(() => null);
      if (ticket !== generation || !panel) return;
      if (result) {
        result.assets = Object.fromEntries(Object.entries(result.assets).map(([key, value]) =>
          [key, panel.webview.asWebviewUri(vscode.Uri.parse(value)).toString()]));
      }
      await panel.webview.postMessage({ slide: result, generation: ticket, selected: source.selection.active.line });
    }, 50);
  }

  context.subscriptions.push(vscode.commands.registerCommand('suada.preview', () => {
    const editor = vscode.window.activeTextEditor;
    if (!editor || !vscode.languages.match(deckSelector, editor.document)) {
      vscode.window.showInformationMessage('Open a Suada deck to preview it.');
      return;
    }
    if (panel) panel.dispose();
    source = editor;
    panel = vscode.window.createWebviewPanel('suada.preview', 'Suada Preview', { viewColumn: vscode.ViewColumn.Beside, preserveFocus: true }, {
      enableScripts: true, localResourceRoots: [context.extensionUri, vscode.Uri.file(dirname(source.document.fileName))]
    });
    context.subscriptions.push(panel);
    const webview = panel.webview;
    const nonce = randomBytes(16).toString('hex');
    const script = webview.asWebviewUri(vscode.Uri.joinPath(context.extensionUri, 'preview.js'));
    panel.onDidDispose(() => { panel = undefined; source = undefined; clearTimeout(timer); generation++; });
    webview.onDidReceiveMessage(async message => {
      if (message.ready) { update(); return; }
      const line = message.line;
      if (message.generation !== generation || !source || !Number.isInteger(line) || line < 0 || line >= source.document.lineCount) return;
      const editor = await vscode.window.showTextDocument(source.document, source.viewColumn);
      const position = new vscode.Position(line, 0);
      editor.selection = new vscode.Selection(position, position);
      editor.revealRange(new vscode.Range(position, position));
    });
    webview.html = `<!doctype html><html><head>
      <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-${nonce}'; style-src 'unsafe-inline'; img-src ${webview.cspSource} data:; media-src ${webview.cspSource}; font-src ${webview.cspSource}; base-uri 'none'; form-action 'none'">
      <style>body{margin:0;padding:0;overflow:hidden}main{transform-origin:top left}p{padding:1em}</style>
      </head><body><main></main><aside style="position:fixed;bottom:0;background:var(--vscode-editor-background);max-height:40vh;overflow:auto">
        <label>Motion <input id="seek" type="range" min="0" max="100" value="100" disabled></label>
        <span id="status"></span></aside><script nonce="${nonce}" src="${script}"></script></body></html>`;
  }), vscode.window.onDidChangeTextEditorSelection(event => {
    if (event.textEditor === source) update();
  }), vscode.workspace.onDidChangeTextDocument(event => {
    if (source) update();
  }));
}

function deactivate() { return client && client.stop(); }
module.exports = { activate, deactivate };
