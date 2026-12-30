// Real tasks through pi, checked. node bench/tasks.mjs [name...]   See run.sh for PI_ARGS.   Runs them one after another: they share a browser.
// The Google ones make new files in the account the browser is signed in to.
// BAR=1 puts the browser in front and a launcher's bar over it that has the keyboard, as when pi is called from one. That takes your focus.
import { execFileSync, spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { createInterface } from "node:readline";
const B = process.env.BROWSER ?? "Brave Browser", dir = process.env.OUT ?? "/tmp/fastcu-tasks";
mkdirSync(dir, { recursive: true });
const has = (...res) => (t) => res.every((r) => r.test(t));
const TASKS = {
  calc: [`Use the Calculator app to work out these three separately: 48*17, then 1234/8, then 999-457. Report the three results the app shows.`, has(/816/, /154\.25/, /542/)],
  settings: [`Use the System Settings app: open General > About and read the chip and the macOS version, then General > Storage and read how much is used. Change nothing. Report the three values.`, has(/Apple M\d|Intel/, /\d+\.\d+/, /GB/)],
  wiki: [`In ${B}, open https://en.wikipedia.org/wiki/Japan and tell me its total area in km², its HDI with the year, and the name of the emperor.`, has(/377,?975/, /0\.9\d\d/, /Naruhito/)],
  github: [`In ${B}, find the latest release of the GitHub repository astral-sh/uv: its version and date.`, has(/0\.\d+\.\d+/, /Dec/)],
  form: [`In ${B}, open ${new URL("form.html", import.meta.url).href} and fill in the order: name "Ada Lovelace", note "Ring twice, please.", gift wrap on, country Taiwan. Save it and tell me exactly what the page says after saving.`, has(/Ada Lovelace/, /Ring twice, please\./, /true/, /Taiwan/)],
  sheet: [`In ${B}, make a new Google Sheet with a budget: columns Item, Qty, Unit price, Total. Rows: Desk 2 3500, Chair 4 1200, Lamp 3 450. Totals must be formulas, and a last row must sum the totals. Name it "fast-cu test sheet". Tell me the grand total the sheet shows.`, has(/13,?150/)],
  doc: [`In ${B}, make a new Google Doc named "fast-cu test doc" with: a title "Team offsite", one short intro paragraph, a heading "Agenda" with a bulleted list of 3 items, a heading "Costs" with a 2-column table of 3 rows, and the word "Draft" in bold at the very end. Then read the document back and give me its full text.`, has(/Team offsite/, /Agenda/, /Costs/, /Draft/)],
  // Harder: things that are there already, and two documents at once.
  editdoc: [`In ${B}, make a new Google Doc and put in it exactly these three paragraphs: "Alpha is first.", "Beta is second.", "Gamma is third.". Then change the word "second" to "SECOND" in it, make the word "Alpha" bold, and put a new paragraph "Delta is new." between Beta and Gamma. Read the document back and give me its exact text.`, has(/Alpha is first\.\s+Beta is SECOND\.\s+Delta is new\.\s+Gamma is third\./)],
  editsheet: [`In ${B}, make a new Google Sheet with columns Name and Score and these rows: Ann 71, Bob 88, Cid 64, Dee 93. Then change Bob's score to 90, add a column "Pass" with a formula that says yes for 70 or more and no otherwise, sort the rows by score from high to low, and freeze the header row. Tell me the rows in their final order with all three columns.`, (t) => /Dee[\s\S]*93[\s\S]*yes[\s\S]*Bob[\s\S]*90[\s\S]*yes[\s\S]*Ann[\s\S]*71[\s\S]*yes[\s\S]*Cid[\s\S]*64[\s\S]*no/i.test(t)],
  both: [`In ${B}, look up on Wikipedia the area in km² of Japan, Taiwan and South Korea, put them in a new Google Sheet as a table with a header, sorted from largest to smallest, and tell me the final table.`, (t) => /Japan[\s\S]*37\d,?\d{3}[\s\S]*Korea[\s\S]*100,?\d{3}[\s\S]*Taiwan[\s\S]*3\d,?\d{3}/i.test(t)],
};
let bar, note = () => {};
const run = (name, [task, ok]) => new Promise((done) => {
  const p = spawn(new URL("run.sh", import.meta.url).pathname, [task], { env: { ...process.env, LIMIT: "90" }, stdio: ["ignore", "pipe", "ignore"] });
  let t0, t1, tool = 0, began, calls = 0, err = 0, turns = 0, out = 0, context = 0, said = "", log = "";
  note = (s) => { log += `+${((performance.now() - t0) / 1000).toFixed(2)}s ${s}\n`; };
  createInterface({ input: p.stdout }).on("line", (l) => {
    let j; try { j = JSON.parse(l); } catch { return; }
    const t = performance.now(), at = () => `+${((t - t0) / 1000).toFixed(2)}s`;
    if (j.type === "agent_start") t0 ??= t;
    if (j.type === "tool_execution_start") { calls++; began = t; log += `${at()} CALL ${JSON.stringify(j.args)}\n`; }
    if (j.type === "tool_execution_end") { tool += t - began; if (j.isError) err++; log += `   ${j.result.details?.ms}ms${j.isError ? " ERROR" : ""} ${(j.result.content[0]?.text ?? "").slice(0, +(process.env.MAX ?? 700))}\n\n`; }
    if (j.type === "message_end" && j.message.role === "assistant") { t1 = t; turns++; out += j.message.usage?.output ?? 0; context = (j.message.usage?.input ?? 0) + (j.message.usage?.cacheRead ?? 0); const s = j.message.content.filter((c) => c.type === "text").map((c) => c.text).join(" "); if (s.trim()) { said = s; log += `SAYS ${s}\n`; } }
  });
  p.on("close", () => { writeFileSync(`${dir}/${name}.log`, log); const good = ok(said); console.log(`${good ? "ok   " : "WRONG"} ${name.padEnd(9)} ${((t1 - t0) / 1000).toFixed(1).padStart(5)}s  tool ${(tool / 1000).toFixed(1).padStart(4)}s  ${turns} turns ${calls} calls ${err} failed  ${out} tokens out, context ${context}${good ? "" : `\n      ${said.slice(0, 300)}`}`); done(); });
});
const which = process.argv.slice(2).length ? process.argv.slice(2) : ["calc", "settings", "wiki", "github", "form", "sheet", "doc"];
if (process.env.BAR) {
  execFileSync("swiftc", [new URL("bar.swift", import.meta.url).pathname, "-o", `${dir}/bar`]);
  execFileSync("open", ["-a", B]);
  bar = spawn(`${dir}/bar`, { stdio: ["pipe", "pipe", "inherit"] });
  await new Promise((r) => bar.stdout.once("data", r));
  bar.stdout.on("data", (d) => { if (/lost/.test(d)) { console.log("WRONG the bar lost the keyboard"); note("LOST the bar lost the keyboard"); } });
}
for (const n of which) await run(n, TASKS[n]);
bar?.stdin.end();
