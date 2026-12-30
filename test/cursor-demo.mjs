// Plays made-up agent work on the cursor alone, to judge it by eye. No helper, no app, no permission.
//   ./build.sh && node test/cursor-demo.mjs [click|form|burst|wide|steady] [path to another cursor program]
import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { setTimeout as sleep } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const at = (gap, ...points) => points.map(([x, y], i) => ({ x, y, act: "click", wait: i ? gap : 0 }));
const form = [[400, 250], [400, 310], [700, 370], [400, 430], [400, 490], [900, 560], [420, 620], [1000, 700], [300, 300], [800, 250]];
const scenes = {
  click: at(700, [500, 400], [900, 300], [930, 340]),
  form: at(40, ...form.slice(0, 6)),
  burst: at(15, ...form),
  wide: at(90, [200, 250], [1150, 300], [250, 650], [1100, 700]),
  steady: at(250, ...form.slice(0, 7)),
};
const args = process.argv.slice(2), only = args.find((a) => scenes[a]);
const path = args.find((a) => !scenes[a]) ?? fileURLToPath(new URL("../bin/cursor", import.meta.url));
if (!existsSync(path)) { console.error(`${path} is not there; run ./build.sh, or name a scene: ${Object.keys(scenes).join(", ")}`); process.exit(1); }
const child = spawn(path, [], { stdio: ["pipe", "ignore", "inherit"] });
await sleep(500);
for (const [name, steps] of Object.entries(scenes)) {
  if (only && name !== only) continue;
  console.log(name);
  for (const { wait, ...event } of steps) {
    if (wait) await sleep(wait);
    child.stdin.write(`${JSON.stringify({ ...event, window: 0 })}\n`);
  }
  await sleep(1300);
}
child.stdin.write('{"act":"hide"}\n');
await sleep(500);
child.stdin.end();
