import { TextDocument, workspace, WorkspaceFolder } from "vscode";
import { resolveVariablesForDocument } from "./vscode-variables";

// what a setting is read for: the document it is for, or the folder of a client that has no document yet
export type Scope = { folder?: WorkspaceFolder; document?: TextDocument };

export const folderOf = (document: TextDocument) => workspace.getWorkspaceFolder(document.uri);

export const getConfig = (scope: Scope) => {
  return workspace.getConfiguration("nattlua", scope.document?.uri ?? scope.folder?.uri);
};

export const resolve = (value: string, scope: Scope) => {
  return resolveVariablesForDocument(value, scope.document, false, scope.folder ?? (scope.document && folderOf(scope.document)));
};

export const getExecutable = (scope: Scope) => resolve(getConfig(scope).get<string>("executable") || "nattlua", scope);

export const getWorkingDirectory = (scope: Scope) => {
  return resolve(getConfig(scope).get<string>("workingDirectory") || "${workspaceFolder}", scope);
};

export const getArguments = (scope: Scope) => {
  return (getConfig(scope).get<string[]>("arguments") || []).map(arg => resolve(arg, scope));
};

// the settings that are read when a server is started, so the servers are started again when they change
export const SERVER_SETTINGS = ["executable", "workingDirectory", "arguments", "analyzeLuaFiles"];
