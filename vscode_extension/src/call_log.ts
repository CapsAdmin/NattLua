import { OutputChannel } from "vscode";

type Direction = "client->server" | "server->client";

type ParsedLspMessage = {
  headers: Record<string, string>;
  body: string;
  size: number;
};

type PendingCall = {
  direction: Direction;
  method?: string;
  startedAt: number;
  sequence: number;
  pendingAtSend: number;
  cancelRequested?: boolean;
};

const createMessageParser = (onMessage: (message: ParsedLspMessage) => void) => {
  let buffer = "";

  return (chunk: string) => {
    buffer += chunk;

    while (true) {
      const headerEnd = buffer.indexOf("\r\n\r\n");

      if (headerEnd === -1) {
        return;
      }

      const headers: Record<string, string> = {};

      for (const line of buffer.slice(0, headerEnd).split("\r\n")) {
        const separatorIndex = line.indexOf(":");

        if (separatorIndex === -1) {
          continue;
        }

        headers[line.slice(0, separatorIndex).trim().toLowerCase()] = line.slice(separatorIndex + 1).trim();
      }

      const messageEnd = headerEnd + 4 + Number(headers["content-length"] || 0);

      if (buffer.length < messageEnd) {
        return;
      }

      const body = buffer.slice(headerEnd + 4, messageEnd);
      buffer = buffer.slice(messageEnd);
      onMessage({ headers, body, size: Buffer.byteLength(body, "utf8") });
    }
  };
};

// what is said between a client and its server, as lines of how long each request took
export class CallLog {
  private pendingCalls = new Map<string, PendingCall>();
  private requestSequence = 0;
  public readonly clientToServer = createMessageParser(message => this.log("client->server", message));
  public readonly serverToClient = createMessageParser(message => this.log("server->client", message));

  // told when the server says that it begins and ends what it works on, which is what the status bar shows
  public onProgress: ((kind: "begin" | "end", message?: string) => void) | undefined;

  constructor(private readonly output: OutputChannel, private readonly label: string) {}

  private line(text: string) {
    this.output.appendLine(`${this.label}${text}`);
  }

  private log(direction: Direction, message: ParsedLspMessage) {
    if (message.size === 0 || message.body.trim() === "") {
      return;
    }

    let payload: any;

    try {
      payload = JSON.parse(message.body);
    } catch {
      this.line(`[PARSE] ${direction} invalid-json bytes=${message.size}`);
      return;
    }

    const hasId = payload.id !== undefined && payload.id !== null;
    const hasMethod = typeof payload.method === "string";
    const idKey = hasId ? String(payload.id) : undefined;

    if (hasMethod && hasId) {
      const pendingAtSend = Array.from(this.pendingCalls.values()).filter((entry) => entry.direction === direction).length;
      this.requestSequence += 1;
      this.pendingCalls.set(idKey!, {
        direction,
        method: payload.method,
        startedAt: Date.now(),
        sequence: this.requestSequence,
        pendingAtSend,
      });
      this.line(`[REQ] ${direction} seq=${this.requestSequence} id=${idKey} method=${payload.method} bytes=${message.size} pending=${pendingAtSend}`);
      return;
    }

    if (hasMethod) {
      if (payload.method === "$/cancelRequest") {
        const cancelledId = payload.params?.id !== undefined && payload.params?.id !== null
          ? String(payload.params.id)
          : undefined;
        const pending = cancelledId ? this.pendingCalls.get(cancelledId) : undefined;

        if (pending) {
          pending.cancelRequested = true;
        }

        const method = pending?.method ? ` method=${pending.method}` : "";
        this.line(`[CANCEL] ${direction} id=${cancelledId ?? "?"}${method} bytes=${message.size}`);
        return;
      }

      if (direction === "server->client" && payload.method === "$/progress") {
        const value = payload.params?.value;

        if (value?.kind === "begin" || value?.kind === "end") {
          this.onProgress?.(value.kind, value.message);
        }
      }

      this.line(`[NOTIFY] ${direction} method=${payload.method} bytes=${message.size}`);
      return;
    }

    if (hasId) {
      const pending = this.pendingCalls.get(idKey!);
      const elapsed = pending && pending.direction !== direction ? `${Date.now() - pending.startedAt}ms` : "?ms";
      const method = pending?.method ? ` method=${pending.method}` : "";
      const seq = pending ? ` seq=${pending.sequence}` : "";
      const pendingAtSend = pending ? ` pendingAtSend=${pending.pendingAtSend}` : "";
      const cancelRequested = pending?.cancelRequested ? ` cancelRequested=true` : "";
      this.pendingCalls.delete(idKey!);

      if (payload.error?.code === -32800) {
        this.line(`[CANCELLED] ${direction} id=${idKey}${seq}${method} bytes=${message.size} e2e=${elapsed}${pendingAtSend}${cancelRequested}`);
      } else if (payload.error) {
        const errorCode = payload.error?.code !== undefined ? ` code=${payload.error.code}` : "";
        this.line(`[ERROR] ${direction} id=${idKey}${seq}${method} bytes=${message.size} e2e=${elapsed}${pendingAtSend}${cancelRequested}${errorCode}`);
      } else {
        this.line(`[RESP] ${direction} id=${idKey}${seq}${method} bytes=${message.size} e2e=${elapsed}${pendingAtSend}${cancelRequested}`);
      }
      return;
    }

    this.line(`[MSG] ${direction} bytes=${message.size}`);
  }
}
