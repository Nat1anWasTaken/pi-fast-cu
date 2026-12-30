import { type ChildProcess, execFile, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

export interface Answer {
  ok: boolean;
  text: string;
  images?: string[];
  ms?: number;
}

const ROOT = fileURLToPath(new URL("..", import.meta.url));

/** The published package brings the programs. A git checkout has only their source: it is built once and kept. */
async function program(): Promise<string> {
  const ready = join(ROOT, "bin", "fastcu");
  if (existsSync(ready)) return ready;
  const hash = createHash("sha256");
  for (const dir of ["helper", "cursor"]) {
    for (const file of readdirSync(join(ROOT, "native", dir)).sort()) hash.update(readFileSync(join(ROOT, "native", dir, file)));
  }
  const out = join(homedir(), "Library", "Caches", "pi-fast-cu", hash.digest("hex").slice(0, 16));
  if (!existsSync(join(out, "fastcu"))) await promisify(execFile)("/bin/sh", [join(ROOT, "build.sh"), out], { timeout: 180_000 });
  return join(out, "fastcu");
}

/** The native helper: one process for the session, one line of JSON each way for a call. */
export class Helper {
  private child?: ChildProcess;
  private starting?: Promise<ChildProcess>;
  private count = 0;
  private readonly waiting = new Map<number, (answer: Answer) => void>();

  start(): Promise<ChildProcess> {
    if (this.child) return Promise.resolve(this.child);
    this.starting ??= program()
      .then((path) => {
        const child = spawn(path, [], { stdio: ["pipe", "pipe", "ignore"] });
        const over = () => {
          if (this.child === child) this.child = undefined;
          for (const resolve of this.waiting.values()) resolve({ ok: false, text: "The computer-use helper stopped. Read the app again before going on." });
          this.waiting.clear();
        };
        child.on("error", over).on("exit", over);
        child.stdin!.on("error", () => {});
        createInterface({ input: child.stdout! }).on("line", (line) => {
          const answer = JSON.parse(line) as Answer & { id: number };
          this.waiting.get(answer.id)?.(answer);
          this.waiting.delete(answer.id);
        });
        return (this.child = child);
      })
      .finally(() => (this.starting = undefined));
    return this.starting;
  }

  async ask(question: object, signal?: AbortSignal): Promise<Answer> {
    const child = await this.start();
    const id = ++this.count;
    return new Promise((resolve) => {
      // Steps already sent cannot be called back, so a stop ends the helper. The next call starts another.
      const stop = () => child.kill();
      if (signal?.aborted) return resolve({ ok: false, text: "Stopped before it began." });
      signal?.addEventListener("abort", stop, { once: true });
      this.waiting.set(id, (answer) => {
        signal?.removeEventListener("abort", stop);
        resolve(answer);
      });
      child.stdin!.write(`${JSON.stringify({ id, ...question })}\n`);
    });
  }

  /** Says something that has no answer, if the helper is there to hear it. */
  tell(message: object): void {
    this.child?.stdin?.write(`${JSON.stringify(message)}\n`);
  }

  stop(): void {
    this.child?.stdin?.end();
  }
}
