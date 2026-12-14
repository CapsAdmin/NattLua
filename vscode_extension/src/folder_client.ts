import {
  CancellationToken, EventEmitter, FormattingOptions, languages, OutputChannel, Range, TextDocument, window, WorkspaceFolder,
} from "vscode";
import {
  CloseAction,
  ErrorAction,
  ErrorHandler,
  LanguageClient,
  LanguageClientOptions,
  NotificationType,
} from "vscode-languageclient/node";
import { ChildProcessWithoutNullStreams, spawn } from "child_process";
import * as fs from "fs";
import { CallLog } from "./call_log";
import { formatDocumentWithProcess, FormatterMode } from "./formatter";
import { getArguments, getConfig, getExecutable, getWorkingDirectory } from "./settings";
import { ServerState, ServerStatus } from "./server_state";

export type Outputs = {
  lsp: OutputChannel;
  calls: OutputChannel;
  server: OutputChannel;
};

const MAX_SERVER_RESTARTS = 5;
const SERVER_RESTART_WINDOW_MS = 60_000;
const SERVER_RESTART_DELAY_MS = 1_000;

type Decoration = {
  range: { start: { line: number; character: number }; end: { line: number; character: number } };
  renderOptions: { backgroundColor: string; border?: string };
};

// one server for one folder of the workspace, as what a file requires is found from the folder of the project,
// and what one project declares is not what another project has. Without a folder (a file that is opened alone)
// it is the one server for every file
export class FolderClient {
  private readonly client: LanguageClient;
  private readonly selector: { scheme: string; language: string; pattern?: string }[];
  private readonly callLog: CallLog;
  private readonly label: string;
  private server: ChildProcessWithoutNullStreams | undefined;
  private restartTimestamps: number[] = [];
  private restartTimer: NodeJS.Timeout | undefined;
  private startPromise: Promise<void> | undefined;
  private stopped = false;
  private state: ServerState = "stopped";
  private detail: string | undefined;
  private readonly stateChanged = new EventEmitter<void>();
  public readonly onDidChangeState = this.stateChanged.event;
  private readonly decorationType = window.createTextEditorDecorationType({
    backgroundColor: "rgba(255, 255, 0, 0.2)",
  });

  constructor(public readonly folder: WorkspaceFolder | undefined, private readonly outputs: Outputs) {
    const scope = { folder };
    this.label = folder ? `[${folder.name}] ` : "";
    this.callLog = new CallLog(outputs.calls, this.label);
    // what the server works on is told by it, and it is only that while it is running
    this.callLog.onProgress = (kind, message) => {
      if (this.state === "ready" || this.state === "analyzing") {
        this.setState(kind === "begin" ? "analyzing" : "ready", kind === "begin" ? message : undefined);
      }
    };

    const pattern = folder ? `${folder.uri.fsPath.replace(/\\/g, "/")}/**/*` : undefined;
    // the plain lua files are the ones of the language of another extension unless they are asked for
    const languageIds = getConfig(scope).get<boolean>("analyzeLuaFiles", true) ? ["nattlua", "lua"] : ["nattlua"];
    this.selector = languageIds.map(language => ({ scheme: "file", language, pattern }));

    const executable = getExecutable(scope);
    const args = getArguments(scope);
    const workingDirectory = getWorkingDirectory(scope);

    if (!fs.existsSync(workingDirectory)) {
      window.showWarningMessage(`NattLua: Working directory '${workingDirectory}' not found. Defaulting to workspace root.`);
    }

    const errorHandler: ErrorHandler = {
      error: (error, message, count) => {
        this.log(`LSP Error: ${message} (${count}) - ${error.message}`);
        if ((count ?? 0) <= 3) return { action: ErrorAction.Continue };
        return { action: ErrorAction.Shutdown };
      },
      closed: () => {
        this.log("LSP connection closed.");
        this.setState("starting");
        this.scheduleRestart("connection closed");
        return { action: CloseAction.DoNotRestart };
      },
    };

    const clientOptions: LanguageClientOptions = {
      documentSelector: this.selector,
      workspaceFolder: folder,
      synchronize: { configurationSection: "nattlua" },
      // what is seen is known before any of the documents that are open are sent, so the ones that are not seen are
      // not looked at
      initializationOptions: () => ({ visibleUris: this.visibleUris() }),
      middleware: {
        provideDocumentFormattingEdits: async (
          document: TextDocument,
          options: FormattingOptions,
          token: CancellationToken,
          next,
        ) => {
          const mode = (getConfig({ document }).get<string>("formattingMode") || "process") as FormatterMode;

          if (mode === "lsp") {
            return next(document, options, token);
          }

          try {
            return await formatDocumentWithProcess(document, token);
          } catch (err: any) {
            const message = err?.message || String(err);

            if (mode === "auto") {
              this.log(`Process formatter failed for ${document.fileName}; falling back to LSP: ${message}`);
              return next(document, options, token);
            }

            this.log(`Process formatter failed for ${document.fileName}: ${message}`);

            if (!token.isCancellationRequested) {
              window.showErrorMessage(`NattLua formatter failed: ${message}`);
            }

            return [];
          }
        },
      },
      errorHandler,
    };

    this.client = new LanguageClient(
      "nattlua",
      `NattLua Client${folder ? ` (${folder.name})` : ""}`,
      async () => {
        try {
          const server = spawn(executable, args, { cwd: workingDirectory, shell: true });
          this.server = server;
          server.on("error", (err) => {
            outputs.server.appendLine(`${this.label}SERVER SPAWN ERROR: ` + err.toString());
            window.showErrorMessage(`Failed to start NattLua server: ${err.message}. Make sure '${executable}' is installed and in your PATH.`);
          });
          server.on("exit", (code, signal) => {
            outputs.server.appendLine(`${this.label}SERVER EXIT: code=${code ?? "null"} signal=${signal ?? "null"}`);
          });

          const reader = server.stderr; // stderr is the channel of the protocol, stdout is for what the server prints
          reader.setEncoding("utf8");
          reader.on("data", (str: string) => {
            outputs.lsp.appendLine(`${this.label}>>\n` + str);
            this.callLog.serverToClient(str);
          });

          server.stdout.setEncoding("utf8");
          server.stdout.on("data", (str: string) => outputs.server.append(str));

          const writer = server.stdin;
          const originalWrite = writer._write;
          writer._write = (chunk: any, encoding: BufferEncoding, callback: (error?: Error | null) => void): void => {
            const text = chunk.toString();
            outputs.lsp.appendLine(`${this.label}<<\n` + text);
            this.callLog.clientToServer(text);
            originalWrite.call(writer, chunk, encoding, callback);
          };

          return { reader, writer };
        } catch (e) {
          window.showErrorMessage(`NattLua Critical Error: ${e}`);
          throw e;
        }
      },
      clientOptions,
    );

    this.client.onNotification(new NotificationType<{ uri: string; decorations: Decoration[] }>("nattlua/textDecoration"), (params) => {
      const editor = window.visibleTextEditors.find(editor => editor.document.uri.toString() === params.uri);

      if (!editor) {
        return;
      }

      const render = (decoration: Decoration) => ({
        before: {
          backgroundColor: decoration.renderOptions.backgroundColor,
          border: decoration.renderOptions.border,
        },
      });

      editor.setDecorations(this.decorationType, params.decorations.map(decoration => ({
        range: new Range(
          decoration.range.start.line, decoration.range.start.character,
          decoration.range.end.line, decoration.range.end.character,
        ),
        renderOptions: { dark: render(decoration), light: render(decoration) },
      })));
    });
  }

  private setState(state: ServerState, detail?: string) {
    if (this.state === state && this.detail === detail) {
      return;
    }

    this.state = state;
    this.detail = detail;
    this.stateChanged.fire();
  }

  public status(): ServerStatus {
    return { name: this.folder?.name ?? "", state: this.state, detail: this.detail };
  }

  // whether the document is one of this server
  public matches(document: TextDocument): boolean {
    return languages.match(this.selector, document) > 0;
  }

  public showClientOutput() {
    this.client.outputChannel.show(true);
  }

  private log(message: string) {
    this.outputs.lsp.appendLine(`${this.label}${message}`);
  }

  public visibleUris(): string[] {
    return window.visibleTextEditors
      .filter(editor => languages.match(this.selector, editor.document) > 0)
      .map(editor => editor.document.uri.toString());
  }

  public sendVisibleEditors() {
    if (this.client.isRunning()) {
      void this.client.sendNotification("nattlua/visibleEditors", { uris: this.visibleUris() });
    }
  }

  private scheduleRestart(reason: string) {
    if (this.stopped) {
      return;
    }

    const cutoff = Date.now() - SERVER_RESTART_WINDOW_MS;
    this.restartTimestamps = this.restartTimestamps.filter(timestamp => timestamp >= cutoff);

    if (this.restartTimestamps.length >= MAX_SERVER_RESTARTS) {
      const message = `${this.label}NattLua server restart limit reached (${MAX_SERVER_RESTARTS} retries in ${SERVER_RESTART_WINDOW_MS / 1000} seconds).`;
      this.log(message);
      this.setState("failed");
      window.showErrorMessage(message);
      return;
    }

    this.restartTimestamps.push(Date.now());

    if (this.restartTimer) {
      clearTimeout(this.restartTimer);
    }

    this.log(`Scheduling NattLua server restart (${this.restartTimestamps.length}/${MAX_SERVER_RESTARTS}) due to: ${reason}`);
    this.restartTimer = setTimeout(() => {
      this.restartTimer = undefined;
      void this.start(`restart: ${reason}`);
    }, SERVER_RESTART_DELAY_MS);
  }

  public async start(reason: string): Promise<void> {
    if (this.stopped || this.client.isRunning()) {
      return;
    }

    if (this.startPromise) {
      return this.startPromise;
    }

    this.startPromise = (async () => {
      this.log(`Starting NattLua server (${reason})`);
      this.setState("starting");

      try {
        await this.client.start();

        // the start can be over after the connection was closed, and what is told of that is not that it is ready
        if (this.client.isRunning() && this.state === "starting") {
          this.log(`NattLua server started successfully (${reason})`);
          this.setState("ready");
          this.sendVisibleEditors();
        } else {
          this.log(`NattLua server was closed when it started (${reason})`);
        }
      } catch (err: any) {
        const message = err?.message || String(err);
        this.log(`NattLua failed to start (${reason}): ${message}`);
        this.scheduleRestart(`start failure: ${message}`);
      } finally {
        this.startPromise = undefined;
      }
    })();

    return this.startPromise;
  }

  public async stop(): Promise<void> {
    this.stopped = true;

    if (this.restartTimer) {
      clearTimeout(this.restartTimer);
      this.restartTimer = undefined;
    }

    this.decorationType.dispose();
    this.setState("stopped");

    try {
      if (this.client.isRunning()) {
        await this.client.stop();
      }
    } finally {
      if (this.server && !this.server.killed) {
        this.server.kill("SIGTERM");
      }
    }
  }
}
