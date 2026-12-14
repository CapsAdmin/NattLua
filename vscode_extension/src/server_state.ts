// what a language server is doing, and how it is told in the status bar. It has no part of the editor in it, so what it
// says can be tested

export type ServerState = "stopped" | "starting" | "ready" | "analyzing" | "failed";

export type ServerStatus = {
  // the folder of the workspace that the server is for, which is not told when it is the only one
  name: string;
  state: ServerState;
  // what the server is working on, for the one that is analyzing
  detail?: string;
};

export type StatusSummary = {
  text: string;
  tooltip: string;
  // whether it is something that needs attention
  severity: "normal" | "error";
};

const ICONS: Record<ServerState, string> = {
  stopped: "$(circle-slash)",
  starting: "$(sync~spin)",
  ready: "$(check)",
  analyzing: "$(sync~spin)",
  failed: "$(error)",
};

const DESCRIPTIONS: Record<ServerState, string> = {
  stopped: "stopped",
  starting: "starting",
  ready: "ready",
  analyzing: "analyzing",
  failed: "failed to start",
};

// what is shown of all of them is what is the most to be told: one that failed, and then what is working
const PRIORITY: ServerState[] = ["failed", "analyzing", "starting", "ready", "stopped"];

export const summarize = (statuses: ServerStatus[]): StatusSummary => {
  if (statuses.length === 0) {
    return { text: `${ICONS.stopped} NattLua`, tooltip: "NattLua: no server is running", severity: "normal" };
  }

  const state = PRIORITY.find(candidate => statuses.some(status => status.state === candidate)) as ServerState;
  const worst = statuses.find(status => status.state === state) as ServerStatus;
  // what it is analyzing is said when it is all there is to say
  const detail = state === "analyzing" && statuses.length === 1 && worst.detail ? `: ${worst.detail}` : "";
  const lines = statuses.map(status => {
    const description = status.state === "analyzing" && status.detail ? status.detail : DESCRIPTIONS[status.state];
    return status.name ? `${status.name}: ${description}` : `NattLua: ${description}`;
  });

  return {
    text: `${ICONS[state]} NattLua${detail}`,
    tooltip: lines.join("\n"),
    severity: state === "failed" ? "error" : "normal",
  };
};
