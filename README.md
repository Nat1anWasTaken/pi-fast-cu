# pi-fast-cu

Fast computer use for [pi](https://pi.dev) on macOS. One tool, `mac`, reads and operates apps and browsers in the background, a whole plan per call.

```bash
pi install npm:pi-fast-cu
```

- **Fast.** A step takes milliseconds. The helper is native, reads through the accessibility API, and knows when an app has come to rest, so nothing sleeps or polls.
- **Out of your way.** Your pointer does not move and your focus stays where it is. The agent has a cursor of its own, a picture drawn over the app it is using, which nothing waits for. A blue line marks the window it is working in. The clipboard is put back after use.
- **Little to read.** The agent gets short lines instead of screenshots, and after a step only what changed. Screenshots are there when it asks.
- **Browsers without a debug port.** Chrome, Brave, Edge and other Chromium browsers work as they are, with your logins. So do pages that draw on a canvas, like Google Docs and Sheets.

## How fast

The same tasks with the same model (DeepSeek V4.1 Flash, low effort, about 600 tokens/s), next to Codex's computer use driven through MCP. One run each on an M3 MacBook Air, from prompt to final answer.

| Task | pi-fast-cu | Codex computer use |
| --- | --- | --- |
| Three facts from a long Wikipedia article | 2.8 s | 17.0 s |
| Latest release of a GitHub repository | 3.0 s | 18.5 s |
| Fill in and save a web form | 4.7 s | 18.6 s |
| Chip, macOS version and storage from System Settings | 2.3 s | 11.0 s |
| New Google Sheet with formulas and totals | 6.7 s | 39.6 s |
| New Google Doc with headings, list and table, read back | 5.8 s | not done after 90 s |

`node bench/tasks.mjs` runs them with your own model: `PI_ARGS="--model provider/model" node bench/tasks.mjs wiki form`. With `BAR=1` they run as if called from a launcher whose bar has the keyboard.

## Permissions

macOS asks for these on behalf of the app that pi runs in, such as your terminal. Turn them on in System Settings → Privacy & Security, then start pi again.

- **Accessibility**: needed.
- **Screen Recording**: for screenshots. Everything else works without it.

Needs macOS 14 or later. On other systems the extension loads and does nothing.

## What the agent sees

```
Brave Browser: Order https://shop.example/order (typing goes to 104)
# Order
104 field Name = Ada
105 popup Country = Taiwan
106 checkbox [x] Gift wrap
| Desk | 2 | 7,000 [108 button Remove]
109 button Save order
```

And what it can send, in one call:

```json
{
  "app": "Brave Browser",
  "steps": [
    { "do": "go", "text": "shop.example/order" },
    { "do": "set", "on": "Name", "text": "Ada" },
    { "do": "pick", "on": "Country", "text": "Taiwan" },
    { "do": "click", "on": "Remove", "near": "Desk" },
    { "do": "click", "on": "Save order" },
    { "do": "wait", "text": "Saved|Error" }
  ]
}
```

Steps name things by their label, also things that are not on screen yet: the step waits for them. The other steps are `doubleclick`, `rightclick`, `drag`, `type`, `paste`, `copy`, `key`, `menu`, `scroll`, `read`, `shot` and `window`.

Whatever is left out is said, with how to get it: the rest of a long page or list, text that was cut short, matches that were not looked at. `"full": true` gives everything there is, `find` searches it, and an answer that is cut ends with the number that continues it.

## Safety

The agent acts in your apps with your logins, without asking for each app. Keychain Access, Passwords, 1Password, Bitwarden, LastPass, Dashlane and KeePassXC are always refused, and so is the Apple menu. Pages and messages can contain text that tries to steer an agent; it is told to take what it reads as information only, which helps but is no guarantee.

| Variable | |
| --- | --- |
| `PI_FAST_CU_ALLOW` | Only these apps, by name or bundle id, with commas between |
| `PI_FAST_CU_BLOCK` | Never these apps |
| `PI_FAST_CU_CURSOR=0` | No cursor for the agent, and no line around its window |
| `PI_FAST_CU_DEBUG=<file>` | Write down each step and what it waited for |

## Limits

- Dragging inside a web page works only where the page does not check that a button is held. Native apps are fine.
- A page that opens a tab by itself brings its browser to the front. The focus is given back within about 15 ms.
- Safari and Firefox should work but have not been tested.
- It uses a few undocumented macOS calls, for clicks in the background and quick pictures. A macOS update may break them.

## Development

```bash
npm install
npm run build       # needs the Command Line Tools
npm test            # what the agent reads and how targets are understood
npm run test:live   # everything else, on a small app of its own; needs Accessibility permission
pi -e .             # try it
node bench/one.mjs '{"app":"Calculator"}'   # talk to the helper directly
```

`native/helper` is the helper, `native/cursor` the cursor, `src` the extension. The published package holds both programs for Apple silicon and Intel; from a git checkout they are built on first use.

Commits follow [Conventional Commits](https://www.conventionalcommits.org). Each push to `main` updates a release pull request; merging it publishes to npm and GitHub. It becomes `latest` on npm by itself. This needs the `release.yml` workflow of this repository as the package's trusted publisher on npmjs.com.

## License

MIT
