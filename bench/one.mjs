// node bench/one.mjs '<json request>' ... : sends requests to the helper and prints the answers. MAX=chars SHOT=prefix
import { spawn } from "node:child_process";
import { writeFileSync } from "node:fs";
import { createInterface } from "node:readline";
const p = spawn(new URL("../bin/fastcu", import.meta.url).pathname, { stdio: ["pipe", "pipe", "inherit"] });
let n = 0;
createInterface({ input: p.stdout }).on("line", (l) => {
  const a = JSON.parse(l);
  (a.images ?? []).forEach((d, i) => writeFileSync(`${process.env.SHOT ?? "/tmp/shot"}${n}-${i}.jpg`, Buffer.from(d, "base64")));
  n++;
  console.log(`[${a.ms}ms ok=${a.ok} ${a.text.length}ch${a.images ? " +image" : ""}] ${a.text.slice(0, +(process.env.MAX ?? 900))}\n`);
});
for (const q of process.argv.slice(2)) p.stdin.write(JSON.stringify({ id: 1, ...JSON.parse(q) }) + "\n");
p.stdin.end();
