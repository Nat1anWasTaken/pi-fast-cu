// The helper against an app of our own. Needs Accessibility permission for the terminal; skipped without it.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { after, before, describe, it } from "node:test";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const dir = mkdtempSync(join(tmpdir(), "fastcu-"));
let fixture, helper, app, trusted = false;

const waiting = new Map();
let count = 0;
const ask = (question) => new Promise((resolve) => { waiting.set(++count, resolve); helper.stdin.write(`${JSON.stringify({ id: count, app, ...question })}\n`); });
const steps = async (...s) => { const a = await ask({ steps: s }); assert.ok(a.ok, a.text); return a; };
const front = () => execFileSync("/usr/bin/lsappinfo", ["info", "-only", "pid", execFileSync("/usr/bin/lsappinfo", ["front"]).toString().trim()]).toString();

before(async () => {
  execFileSync("swiftc", [join(root, "test/fixture.swift"), "-o", join(dir, "fixture")]);
  fixture = spawn(join(dir, "fixture"), ["--regular"], { stdio: ["pipe", "pipe", "inherit"] });
  await new Promise((resolve) => fixture.stdout.once("data", resolve));
  app = `pid:${fixture.pid}`;
  helper = spawn(join(root, "bin/fastcu"), [], { stdio: ["pipe", "pipe", "inherit"] });
  createInterface({ input: helper.stdout }).on("line", (l) => { const a = JSON.parse(l); waiting.get(a.id)?.(a); waiting.delete(a.id); });
  const first = await ask({});
  trusted = !first.text.includes("Accessibility permission");
}, { timeout: 60_000 });
after(() => { helper?.stdin.end(); fixture?.stdin.end(); rmSync(dir, { recursive: true, force: true }); });

describe("an app in the background", () => {
  const test = (name, fn) => it(name, async (t) => (trusted ? fn(t) : t.skip("no Accessibility permission")));

  test("is read, long lists only as far as they are in sight", async () => {
    const { text } = await ask({ full: true });
    for (const part of [/field Name/, /textarea Notes/, /popup Color = Red/, /checkbox \[ \] Gift wrap/, /button Save$/m, /button Closed \(disabled\)/, /500 rows, \d+ on screen/, /Entry 1/]) assert.match(text, part);
    assert.doesNotMatch(text, /Entry 400/);
  });

  test("a form is filled and saved in one call, which waits for the result", async () => {
    const a = await steps({ do: "set", on: "Name", text: "Ada" }, { do: "type", on: "textarea:Notes", text: "Ring twice 請按兩次" }, { do: "pick", on: "Color", text: "Blue" }, { do: "click", on: "Gift wrap" }, { do: "click", on: "Save" }, { do: "wait", text: "Saved" });
    assert.match(a.text, /Saved Ada \/ Ring twice 請按兩次 \/ Blue \/ gift/);
    assert.ok(a.ms < 4000, `${a.ms} ms`);
  });

  test("wait sees the label of a field, but not what was typed in it", async () => {
    await steps({ do: "wait", text: "Notes", ms: 1000 });
    const a = await ask({ steps: [{ do: "set", on: "Name", text: "zebra" }, { do: "wait", text: "zebra", ms: 400 }] });
    assert.equal(a.ok, false);
    assert.match(a.text, /did not appear/);
  });

  test("set replaces, type adds", async () => {
    await steps({ do: "set", on: "Name", text: "First" }, { do: "set", on: "Name", text: "Second" });
    assert.match((await steps({ do: "type", on: "Name", text: "!" }, { do: "read", text: "field Name" })).text, /field Name = (Second!|!Second|!)/);
  });

  test("keys arrive before the press that follows them", async () => {
    for (let i = 0; i < 5; i++) {
      const a = await steps({ do: "set", on: "Name", text: "" }, { do: "type", on: "Name", text: `n${i}` }, { do: "click", on: "Save" }, { do: "wait", text: `Saved n${i}` });
      assert.match(a.text, new RegExp(`Saved n${i} `));
    }
  });

  test("command keys, copy and paste work without the focus", async () => {
    assert.match((await steps({ do: "key", text: "cmd+k" })).text, /Command 1/);
    const a = await steps({ do: "set", on: "Notes", text: "" }, { do: "click", on: "textarea:Notes" }, { do: "paste", text: "one\ttwo\nthree" }, { do: "key", text: "cmd+a" }, { do: "copy" });
    assert.equal(a.text, "copied:\none\ttwo\nthree");
  });

  test("the clipboard is the user's again afterwards", async () => {
    const mine = "what the user had copied";
    execFileSync("/usr/bin/pbcopy", { input: mine });
    await steps({ do: "click", on: "textarea:Notes" }, { do: "paste", text: "x" }, { do: "key", text: "cmd+a" }, { do: "copy" });
    assert.equal(execFileSync("/usr/bin/pbpaste").toString(), mine);
  });

  test("clicks, drags and scrolls at points of a screenshot", async (t) => {
    const a = await ask({ shot: true });
    if (!a.images) return t.skip(a.text.split("\n")[0]);
    const board = [100, 588 - 100]; // the window is 560 high and its title bar about 28
    assert.match((await steps({ do: "click", at: board })).text, /down 80,\d+ x1/);
    assert.match((await steps({ do: "doubleclick", at: board })).text, /down 80,\d+ x2/);
    assert.match((await steps({ do: "rightclick", at: board })).text, /right 80,\d+/);
    assert.match((await steps({ do: "drag", at: board, to: [300, board[1]] })).text, /dragged to 280,/);
    assert.match((await steps({ do: "scroll", at: board, text: "down 1" })).text, /scrolled down/);
  });

  test("a row that is out of sight can be found and chosen", async () => {
    assert.match((await steps({ do: "click", on: "Entry 3" })).text, /Chose 3/);
  });

  test("what cannot be done is said, never passed over", async () => {
    const wrong = async (step, why) => { const a = await ask({ steps: [step] }); assert.equal(a.ok, false, a.text); assert.match(a.text, why); };
    await wrong({ do: "click", on: "Closed" }, /disabled/);
    await wrong({ do: "key" }, /needs text/);
    await wrong({ do: "key", text: "hyper+x" }, /no key/);
    await wrong({ do: "menu", text: "Do > Nothing" }, /there are: Command/);
    await wrong({ do: "menu", text: "Apple > No such thing" }, /not allowed/);
    await wrong({ do: "pick", on: "Color", text: "Purple" }, /Red, Green, Blue/);
    await wrong({ do: "jump" }, /no step/);
    await wrong({ do: "click", on: "No such button" }, /nothing is named/);
  });

  test("a failed step stops the plan, an optional one does not", async () => {
    const a = await ask({ steps: [{ do: "click", on: "Not there", optional: true }, { do: "key", text: "cmd+k" }, { do: "click", on: "Closed" }, { do: "key", text: "cmd+k" }] });
    assert.equal(a.ok, false);
    assert.match(a.text, /step 3 of 4 \(click\) failed/);
    assert.match(a.text, /Command 2/);
  });

  test("nothing above took the focus, and an app that takes it does not keep it", async () => {
    const user = front();
    assert.doesNotMatch(user, new RegExp(`=${fixture.pid}\\b`));
    await steps({ do: "click", on: "Come forward" }, { do: "wait", text: "Came forward" });
    await new Promise((r) => setTimeout(r, 300));
    assert.equal(front(), user);
  });
});
