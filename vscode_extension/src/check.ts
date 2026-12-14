import { OutputChannel, TextDocument, window } from "vscode";
import { spawn } from "child_process";
import { deriveSubcommandArguments, folderOf, getArguments, getExecutable, getWorkingDirectory } from "./settings";

// the colors that nattlua writes with are not shown by an output channel
const ANSI_ESCAPES = /\x1b\[[0-9;]*m/g;

// runs nattlua check on the file, with the executable and the arguments that the server is started with, and says what it
// says in the output
export const checkDocument = (document: TextDocument, output: OutputChannel): Promise<void> => {
  const scope = { document, folder: folderOf(document) };
  const executable = getExecutable(scope);
  const args = deriveSubcommandArguments(getArguments(scope), executable, "check");

  if (!args) {
    window.showErrorMessage("NattLua: could not derive a check command from the current executable and arguments. The arguments must have lsp, or the executable must be nattlua.");
    return Promise.resolve();
  }

  args.push(JSON.stringify(document.fileName));
  output.clear();
  output.show(true);
  output.appendLine(`> ${executable} ${args.join(" ")}`);

  if (document.isDirty) {
    output.appendLine("(the file has changes that are not saved, which are not checked)");
  }

  return new Promise(resolve => {
    const child = spawn(executable, args, { cwd: getWorkingDirectory(scope), shell: true });
    const write = (chunk: Buffer) => output.append(chunk.toString("utf8").replace(ANSI_ESCAPES, ""));

    child.stdout.on("data", write);
    child.stderr.on("data", write);
    child.on("error", error => {
      output.appendLine(`\nFailed to run: ${error.message}`);
      resolve();
    });
    child.on("close", code => {
      output.appendLine(`\nFinished with exit code ${code ?? "none"}`);
      resolve();
    });
  });
};
