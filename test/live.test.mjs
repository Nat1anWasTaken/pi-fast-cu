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
let fixture, web, helper, app, atFirst, trusted = false;

const waiting = new Map();
let count = 0;
const ask = (question) => new Promise((resolve) => { waiting.set(++count, resolve); helper.stdin.write(`${JSON.stringify({ id: count, app, ...question })}\n`); });
const steps = async (...s) => { const a = await ask({ steps: s }); assert.ok(a.ok, a.text); return a; };
const front = () => execFileSync("/usr/bin/lsappinfo", ["info", "-only", "pid", execFileSync("/usr/bin/lsappinfo", ["front"]).toString().trim()]).toString();

before(async () => {
  execFileSync("swiftc", [join(root, "test/fixture.swift"), "-o", join(dir, "fixture")]);
  fixture = spawn(join(dir, "fixture"), ["--regular"], { stdio: ["pipe", "pipe", "inherit"] });
  await new Promise((resolve) => fixture.stdout.once("data", resolve));
  web = spawn(join(dir, "fixture"), ["--web"], { stdio: ["pipe", "pipe", "inherit"] });
  await new Promise((resolve) => web.stdout.once("data", resolve));
  app = `pid:${fixture.pid}`;
  helper = spawn(join(root, "bin/fastcu"), [], { stdio: ["pipe", "pipe", "inherit"] });
  createInterface({ input: helper.stdout }).on("line", (l) => { const a = JSON.parse(l); waiting.get(a.id)?.(a); waiting.delete(a.id); });
  const first = await ask({});
  atFirst = first.text;
  trusted = !first.text.includes("Accessibility permission");
}, { timeout: 60_000 });
after(() => { helper?.stdin.end(); fixture?.stdin.end(); web?.stdin.end(); rmSync(dir, { recursive: true, force: true }); });

describe("a long web page", { timeout: 25_000 }, () => {
  const test = (name, fn) => it(name, async (t) => (trusted ? fn(t) : t.skip("no Accessibility permission")));
  const page = (q) => ask({ app: `pid:${web.pid}`, ...q });

  test("is told as long at first sight, and not as empty", async () => {
    const a = await page({});
    assert.match(a.text, /a long page, this is the part on screen; find searches all of it, full reads all of it/);
    assert.match(a.text, /# Long page/);
    assert.match(a.text, /…/);
  });

  test("is searched to its end, over bold words, in frames and in long texts", async () => {
    assert.match((await page({ find: "which is rather large" })).text, /377,975/);
    assert.match((await page({ find: "km 2" })).text, /377,975/);
    assert.match((await page({ find: "Text in a frame" })).text, /Text in a frame/);
    assert.match((await page({ find: "end of a long paragraph" })).text, /the end of a long paragraph/);
    const split = await page({ find: "Item 512" });
    assert.match(split.text, /\| Item 512 \|/);
    assert.match(split.text, /places where bold or a link splits these words were not looked at: from: \d+ does/);
    assert.ok(split.ms < 700, `${split.ms} ms`);
    assert.match((await page({ find: "no such thing here" })).text, /nothing matches no such thing here on the whole page/);
  });

  test("gives every match, a part at a time", async () => {
    let a = await page({ find: "common" }), all = a.text, parts = 1;
    assert.match(a.text, /more matches: call again with from: \d+\)$/);
    for (let from; (from = /call again with from: (\d+)\)$/.exec(a.text)?.[1]); parts++) { a = await page({ from: +from }); all += `\n${a.text}`; }
    for (let i = 1; i <= 900; i++) assert.ok(all.includes(`| Item ${i} |`), `Item ${i} of ${parts} parts`);
  });

  test("is read whole when asked for", async () => {
    let a = await page({ full: true }), all = a.text;
    for (let from; (from = /call again with from: (\d+)\)$/.exec(a.text)?.[1]); all += `\n${a.text}`) a = await page({ from: +from });
    assert.match((await page({ steps: [{ do: "read", full: true }] })).text, /the end of a long paragraph/);
    for (const part of ["the end of a long paragraph", "Text in a frame", "| Item 1 |", "| Item 900 |", "Press far below"]) assert.ok(all.includes(part), part);
    assert.ok(!all.includes("…"), "nothing cut short");
  });

  test("a button far below is pressed by its name, and what comes of it is seen", async () => {
    const a = await page({ steps: [{ do: "click", on: "Press far below" }, { do: "wait", text: "Pressed far below", ms: 4000 }], find: "Pressed far" });
    assert.ok(a.ok, a.text);
    assert.match(a.text, /Pressed far below/);
  });
});

describe("an app in the background", { timeout: 45_000 }, () => {
  const test = (name, fn) => it(name, async (t) => (trusted ? fn(t) : t.skip("no Accessibility permission")));

  test("is read, long lists only as far as they are in sight", async () => {
    const text = atFirst;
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

  test("the clipboard is the user's again afterwards", async (t) => {
    const yours = execFileSync("/usr/bin/pbpaste");  // of whoever runs the tests
    t.after(() => execFileSync("/usr/bin/pbcopy", { input: yours }));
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

  test("a row that is in sight can be chosen", async () => {
    assert.match((await steps({ do: "click", on: "Entry 3" })).text, /Chose 3/);
  });

  test("rows out of sight are found, chosen, waited for and listed", async () => {
    assert.match((await ask({ find: "Entry 400" })).text, /Entry 400/);
    assert.match((await steps({ do: "click", on: "Entry 400" })).text, /Chose 400/);
    await steps({ do: "wait", text: "Entry 480", ms: 4000 });
    let a = await ask({ full: true }), all = a.text;
    for (let from; (from = /call again with from: (\d+)\)$/.exec(a.text)?.[1]); all += `\n${a.text}`) a = await ask({ from: +from });
    for (let i = 1; i <= 500; i++) assert.ok(new RegExp(`Entry ${i}\\b`).test(all), `Entry ${i}`);
  });

  test("what is left out is said", async () => {
    const a = await ask({ find: "Entry" });
    assert.match(a.text, /\(49\d rows off screen were not searched; full searches them too\)/);
    assert.match((await ask({ find: "Entry 7000" })).text, /nothing matches Entry 7000, off screen rows included/);
    assert.match((await ask({ steps: [{ do: "click", on: "Entry 7000" }] })).text, /nothing is named "Entry 7000", off screen rows included/);
    assert.match((await steps({ do: "key", text: "cmd+k" })).text, /\(only what is on screen\)/);
  });

  test("from goes on with a cut answer, and nothing else", async () => {
    const wrong = async (q, why) => { const a = await ask(q); assert.equal(a.ok, false); assert.match(a.text, why); };
    await wrong({ from: 987654321 }, /no answer to go on with/);
    await wrong({ from: 5, steps: [{ do: "key", text: "cmd+k" }] }, /goes alone; the steps were not done/);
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
    assert.match(a.text, /skipped step 1 \(click\): nothing is named "Not there"/);
    assert.match(a.text, /step 3 of 4 \(click\) failed/);
    assert.ok(a.ms < 2500, `${a.ms} ms`);
    assert.match(a.text, /Command \d/);
  });

  test("nothing above took the focus, and an app that takes it does not keep it", async () => {
    const user = front();
    assert.doesNotMatch(user, new RegExp(`=${fixture.pid}\\b`));
    await steps({ do: "click", on: "Come forward" }, { do: "wait", text: "Came forward" });
    await new Promise((r) => setTimeout(r, 300));
    assert.equal(front(), user);
  });
});
