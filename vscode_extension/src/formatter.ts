import { CancellationToken, Range, TextDocument, TextEdit } from "vscode";
import { ChildProcessWithoutNullStreams, spawn } from "child_process";
import { basename } from "path";
import { folderOf, getArguments, getConfig, getExecutable, getWorkingDirectory, resolve } from "./settings";

export type FormatterMode = "process" | "lsp" | "auto";

type FormatterInvocation = {
  executable: string;
  args: string[];
  workingDirectory: string;
};

const deriveFormatterInvocation = (document: TextDocument): FormatterInvocation | undefined => {
  const scope = { document, folder: folderOf(document) };
  const config = getConfig(scope);
  const formatterExecutableSetting = config.get<string>("formatterExecutable") || "";
  const formatterArgumentsSetting = config.get<string[]>("formatterArguments") || [];
  const executable = formatterExecutableSetting.trim().length > 0
    ? resolve(formatterExecutableSetting, scope)
    : getExecutable(scope);
  const baseArgs = formatterArgumentsSetting.length > 0
    ? formatterArgumentsSetting.map(arg => resolve(arg, scope))
    : getArguments(scope);
  const args = [...baseArgs];

  if (formatterArgumentsSetting.length === 0) {
    const lspArgIndex = args.lastIndexOf("lsp");

    if (lspArgIndex >= 0) {
      args[lspArgIndex] = "fmt";
    } else if (basename(executable).toLowerCase().includes("nattlua")) {
      args.push("fmt");
    } else {
      return undefined;
    }
  }

  args.push("-");
  args.push(`--stdin-path=${JSON.stringify(document.fileName)}`);

  return { executable, args, workingDirectory: getWorkingDirectory(scope) };
};

const runFormatterProcess = (
  invocation: FormatterInvocation,
  input: string,
  token: CancellationToken,
): Promise<string> => {
  return new Promise((resolvePromise, rejectPromise) => {
    const formatter: ChildProcessWithoutNullStreams = spawn(invocation.executable, invocation.args, {
      cwd: invocation.workingDirectory,
      shell: true,
    });
    let stdout = "";
    let stderr = "";
    let settled = false;

    const finish = (callback: () => void) => {
      if (settled) {
        return;
      }

      settled = true;
      cancelSubscription.dispose();
      callback();
    };

    const cancelSubscription = token.onCancellationRequested(() => {
      if (!formatter.killed) {
        formatter.kill("SIGTERM");
      }
    });

    formatter.stdout.setEncoding("utf8");
    formatter.stdout.on("data", chunk => {
      stdout += chunk;
    });

    formatter.stderr.setEncoding("utf8");
    formatter.stderr.on("data", chunk => {
      stderr += chunk;
    });

    formatter.on("error", err => {
      finish(() => rejectPromise(err));
    });

    formatter.on("close", (code, signal) => {
      finish(() => {
        if (token.isCancellationRequested) {
          rejectPromise(new Error("Formatting cancelled"));
          return;
        }

        if (code === 0) {
          resolvePromise(stdout);
          return;
        }

        const details = stderr.trim() || stdout.trim() || `Formatter exited with code ${code ?? "null"} signal ${signal ?? "null"}`;
        rejectPromise(new Error(details));
      });
    });

    formatter.stdin.on("error", err => {
      if ((err as NodeJS.ErrnoException).code === "EPIPE") {
        return;
      }

      finish(() => rejectPromise(err));
    });

    formatter.stdin.end(input);
  });
};

export const formatDocumentWithProcess = async (document: TextDocument, token: CancellationToken) => {
  const invocation = deriveFormatterInvocation(document);

  if (!invocation) {
    throw new Error("Could not derive a formatter command from the current NattLua executable and arguments. Configure nattlua.formatterExecutable and nattlua.formatterArguments explicitly.");
  }

  const original = document.getText();
  const formatted = await runFormatterProcess(invocation, original, token);

  if (formatted === original) {
    return [];
  }

  return [TextEdit.replace(new Range(document.positionAt(0), document.positionAt(original.length)), formatted)];
};
