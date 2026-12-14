import { Disposable, StatusBarAlignment, TextDocument, ThemeColor, window } from "vscode";
import { ServerStatus, summarize } from "./server_state";

// what the servers are doing is shown while a document that they are for is the one that is edited, and a click on it is the
// commands
export class StatusBar implements Disposable {
  private readonly item = window.createStatusBarItem(StatusBarAlignment.Right, 100);

  constructor(
    private readonly servers: { statuses(): ServerStatus[]; matches(document: TextDocument): boolean },
  ) {
    this.item.name = "NattLua";
    this.item.command = "nattlua.showMenu";
  }

  public refresh() {
    const editor = window.activeTextEditor;

    if (!editor || !this.servers.matches(editor.document)) {
      this.item.hide();
      return;
    }

    const summary = summarize(this.servers.statuses());
    this.item.text = summary.text;
    this.item.tooltip = summary.tooltip;
    this.item.backgroundColor = summary.severity === "error" ? new ThemeColor("statusBarItem.errorBackground") : undefined;
    this.item.show();
  }

  public dispose() {
    this.item.dispose();
  }
}
