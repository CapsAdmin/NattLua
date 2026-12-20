import { commands, Disposable, EventEmitter, ExtensionContext, TextDocument, window, workspace } from "vscode";
import { FolderClient, Outputs } from "./folder_client";
import { SERVER_SETTINGS } from "./settings";
import { ServerStatus } from "./server_state";
import { StatusBar } from "./status_bar";
import { checkDocument } from "./check";

// the servers that are running, one for each folder of the workspace
class Servers {
  private clients = new Map<string, FolderClient>();
  private subscriptions = new Map<string, Disposable>();
  private readonly changed = new EventEmitter<void>();
  // told when what a server is doing is not what it was, and when there are other servers
  public readonly onDidChange = this.changed.event;

  constructor(public readonly outputs: Outputs) {}

  public statuses(): ServerStatus[] {
    return Array.from(this.clients.values()).map(client => client.status());
  }

  // whether the document is one that a server is for
  public matches(document: TextDocument): boolean {
    return Array.from(this.clients.values()).some(client => client.matches(document));
  }

  public showClientOutput(document?: TextDocument) {
    const clients = Array.from(this.clients.values());
    const client = (document && clients.find(candidate => candidate.matches(document))) || clients[0];
    client?.showClientOutput();
  }

  private forget(key: string) {
    this.subscriptions.get(key)?.dispose();
    this.subscriptions.delete(key);
    this.clients.delete(key);
  }

  // starts what is not running for the folders that are there, and stops what is for the folders that are not
  public async sync() {
    const folders = workspace.workspaceFolders ?? [];
    const wanted = folders.length > 0
      ? folders.map(folder => ({ key: folder.uri.toString(), folder }))
      : [{ key: "", folder: undefined }];

    for (const [key, client] of Array.from(this.clients)) {
      if (!wanted.some(entry => entry.key === key)) {
        this.forget(key);
        this.changed.fire();
        await client.stop();
      }
    }

    await Promise.all(wanted.filter(entry => !this.clients.has(entry.key)).map(entry => {
      const client = new FolderClient(entry.folder, this.outputs);
      this.clients.set(entry.key, client);
      this.subscriptions.set(entry.key, client.onDidChangeState(() => this.changed.fire()));
      this.changed.fire();
      return client.start("start");
    }));
  }

  public async restart() {
    const clients = Array.from(this.clients.values());

    for (const key of Array.from(this.clients.keys())) {
      this.forget(key);
    }

    await Promise.all(clients.map(client => client.stop()));
    await this.sync();
  }

  public sendVisibleEditors() {
    for (const client of this.clients.values()) {
      client.sendVisibleEditors();
    }
  }

  public async stop() {
    const clients = Array.from(this.clients.values());

    for (const key of Array.from(this.clients.keys())) {
      this.forget(key);
    }

    await Promise.all(clients.map(client => client.stop()));
  }
}

let servers: Servers | undefined;

export async function activate(context: ExtensionContext) {
  servers = new Servers({
    lsp: window.createOutputChannel("NattLua LSP Channel"),
    calls: window.createOutputChannel("NattLua LSP Calls"),
    server: window.createOutputChannel("NattLua Server"),
  });
  const running = servers;
  const checkOutput = window.createOutputChannel("NattLua Check");
  const statusBar = new StatusBar(running);
  const documentOfEditor = () => window.activeTextEditor?.document;

  const showOutput = async () => {
    const choice = await window.showQuickPick(
      [
        { label: "Language client", description: "what the client says of the server", show: () => running.showClientOutput(documentOfEditor()) },
        { label: "Calls", description: "every request and how long it took", show: () => running.outputs.calls.show(true) },
        { label: "Server", description: "what the server prints", show: () => running.outputs.server.show(true) },
        { label: "Check", description: "the last of nattlua check", show: () => checkOutput.show(true) },
      ],
      { placeHolder: "NattLua output" },
    );

    choice?.show();
  };

  const checkFile = async () => {
    const document = documentOfEditor();

    if (!document || document.uri.scheme !== "file" || !running.matches(document)) {
      window.showInformationMessage("NattLua: open a nattlua or lua file to check it.");
      return;
    }

    window.setStatusBarMessage("NattLua: checking " + document.fileName, checkDocument(document, checkOutput));
  };

  // the server offers it as a source action, which is applied without the menu of source actions
  const inferParameterTypes = async () => {
    const document = documentOfEditor();

    if (!document || !running.matches(document)) {
      window.showInformationMessage("NattLua: open a nattlua or lua file to infer the types of its parameters.");
      return;
    }

    await commands.executeCommand("editor.action.sourceAction", { kind: "source.inferParameterTypes", apply: "first" });
  };

  const restart = async () => {
    await running.restart();
  };

  context.subscriptions.push(
    statusBar,
    checkOutput,
    running.onDidChange(() => statusBar.refresh()),
    window.onDidChangeActiveTextEditor(() => statusBar.refresh()),
    commands.registerCommand("nattlua.restartServer", restart),
    commands.registerCommand("nattlua.showOutput", showOutput),
    commands.registerCommand("nattlua.checkFile", checkFile),
    commands.registerCommand("nattlua.inferParameterTypes", inferParameterTypes),
    commands.registerCommand("nattlua.showMenu", async () => {
      const choice = await window.showQuickPick(
        [
          { label: "$(debug-restart) Restart Server", run: restart },
          { label: "$(output) Show Output", run: showOutput },
          { label: "$(checklist) Check Current File", run: checkFile },
          { label: "$(symbol-parameter) Infer Parameter Types", run: inferParameterTypes },
          { label: "$(settings-gear) Settings", run: async () => void (await commands.executeCommand("workbench.action.openSettings", "nattlua")) },
        ],
        { placeHolder: "NattLua" },
      );

      await choice?.run();
    }),
    workspace.onDidChangeWorkspaceFolders(() => void running.sync()),
    window.onDidChangeVisibleTextEditors(() => running.sendVisibleEditors()),
    workspace.onDidChangeConfiguration(event => {
      if (SERVER_SETTINGS.some(setting => event.affectsConfiguration(`nattlua.${setting}`))) {
        void running.restart();
      }
    }),
  );

  await running.sync();
}

export async function deactivate(): Promise<void> {
  await servers?.stop();
}
