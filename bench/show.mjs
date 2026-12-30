// Prints a run of `pi --mode json` as a story with times: ... | node bench/show.mjs
import { createInterface } from "node:readline";
let t0, last, tool = 0, calls = 0, turns = 0, out = 0, inp = 0, began;
const max = +(process.env.MAX ?? 260), now = () => performance.now();
for await (const l of createInterface({ input: process.stdin })) {
  let j; try { j = JSON.parse(l); } catch { console.log(l.slice(0, 300)); continue; }
  if (j.type === "agent_start") t0 = last = now();
  if (j.type === "tool_execution_start") { calls++; began = now(); console.log(`+${((now() - t0) / 1000).toFixed(2)}s CALL ${JSON.stringify(j.args).slice(0, +(process.env.ARGS ?? 1500))}`); }
  if (j.type === "tool_execution_end") { tool += now() - began; const c = j.result.content; console.log(`   ${j.result.details?.ms ?? "?"}ms${j.isError ? " ERROR" : ""} ${(c[0]?.text ?? "").length}ch${c.length > 1 ? " +image" : ""}: ${(c[0]?.text ?? "").slice(0, max).replaceAll("\n", " ⏎ ")}`); }
  if (j.type === "message_end" && j.message.role === "assistant") { last = now(); turns++; out += j.message.usage?.output ?? 0; inp = j.message.usage?.input + (j.message.usage?.cacheRead ?? 0); for (const c of j.message.content) if (c.type === "text" && c.text.trim()) console.log("SAYS " + c.text.trim()); }
}
console.log(`== ${((last - t0) / 1000).toFixed(2)}s, tool ${(tool / 1000).toFixed(2)}s, ${turns} turns, ${calls} calls, ${out} tokens out, context ${inp}`);
