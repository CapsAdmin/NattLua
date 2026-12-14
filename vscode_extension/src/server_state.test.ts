import { strict as assert } from "assert";
import { test } from "node:test";
import { summarize } from "./server_state";

test("no server is told as stopped", () => {
  const summary = summarize([]);
  assert.equal(summary.text, "$(circle-slash) NattLua");
  assert.equal(summary.severity, "normal");
});

test("one server is told by what it is doing", () => {
  assert.equal(summarize([{ name: "", state: "ready" }]).text, "$(check) NattLua");
  assert.equal(summarize([{ name: "", state: "starting" }]).text, "$(sync~spin) NattLua");
  assert.equal(summarize([{ name: "", state: "analyzing", detail: "Analyzing main.lua" }]).text, "$(sync~spin) NattLua: Analyzing main.lua");
  assert.equal(summarize([{ name: "", state: "analyzing" }]).text, "$(sync~spin) NattLua");
  const failed = summarize([{ name: "", state: "failed" }]);
  assert.equal(failed.text, "$(error) NattLua");
  assert.equal(failed.severity, "error");
});

test("of more servers it is what is the most to be told, and each is in the tooltip", () => {
  const summary = summarize([
    { name: "a", state: "ready" },
    { name: "b", state: "analyzing", detail: "Analyzing util.lua" },
  ]);
  // which of them is not said in the text, as there is more than one
  assert.equal(summary.text, "$(sync~spin) NattLua");
  assert.equal(summary.tooltip, "a: ready\nb: Analyzing util.lua");
  assert.equal(summarize([{ name: "a", state: "analyzing" }, { name: "b", state: "failed" }]).severity, "error");
  assert.equal(summarize([{ name: "a", state: "ready" }, { name: "b", state: "starting" }]).text, "$(sync~spin) NattLua");
  assert.equal(summarize([{ name: "a", state: "stopped" }, { name: "b", state: "ready" }]).text, "$(check) NattLua");
});
