import { ExtensionContext, window, workspace } from "vscode";
import { FolderClient, Outputs } from "./folder_client";
import { SERVER_SETTINGS } from "./settings";

// the servers that are running, one for each folder of the workspace
class Servers {
  private clients = new Map<string, FolderClient>();

  constructor(private readonly outputs: Outputs) {}

  // starts what is not running for the folders that are there, and stops what is for the folders that are not
  public async sync() {
    const folders = workspace.workspaceFolders ?? [];
    const wanted = folders.length > 0
      ? folders.map(folder => ({ key: folder.uri.toString(), folder }))
      : [{ key: "", folder: undefined }];

    for (const [key, client] of Array.from(this.clients)) {
      if (!wanted.some(entry => entry.key === key)) {
        this.clients.delete(key);
        await client.stop();
      }
    }

    await Promise.all(wanted.filter(entry => !this.clients.has(entry.key)).map(entry => {
      const client = new FolderClient(entry.folder, this.outputs);
      this.clients.set(entry.key, client);
      return client.start("start");
    }));
  }

  public async restart() {
    const clients = Array.from(this.clients.values());
    this.clients.clear();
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
    this.clients.clear();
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

  context.subscriptions.push(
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
