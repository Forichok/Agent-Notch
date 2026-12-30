<div align="center">

<a href="https://forichok.github.io/Agent-Notch/#demo"><img src="site/media/preview.png" width="900" alt="Try Agent Notch. Claude Code, Codex and GLM in ZCode share the MacBook notch above a pixel harbor."></a>

**[Try the demo](https://forichok.github.io/Agent-Notch/#demo) · [Download for Mac](https://github.com/Forichok/Agent-Notch/releases/download/v0.9.0/AgentNotch-0.9.0.dmg) · [Explore 23 themes](https://forichok.github.io/Agent-Notch/#themes) · [Русский](README.ru.md)**

[![Release](https://img.shields.io/github/v/release/Forichok/Agent-Notch?style=flat-square&color=orange)](https://github.com/Forichok/Agent-Notch/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Forichok/Agent-Notch/total?style=flat-square&color=blue)](https://github.com/Forichok/Agent-Notch/releases)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?style=flat-square)
[![License: MIT](https://img.shields.io/badge/license-MIT-green?style=flat-square)](LICENSE)

</div>

# Agent Notch

Monitor **Claude Code, Codex and GLM in ZCode** from your MacBook notch or the macOS menu bar. See which session needs you, read the command and approve it without switching windows.

```bash
brew install --cask forichok/tap/agent-notch
```

Requires macOS 14 or later on Apple silicon. [First launch and permissions](#install) · [Watch the 72-second film](https://github.com/user-attachments/assets/e0233797-1f4f-46ff-a82c-b08d428b05c9)

## How it works

Give an agent a task. A mark appears beside the notch. Hover to see the latest activity or click to open the list. A yellow dot means the agent is waiting. Press <kbd>⌃⌥K</kbd> and search for `waiting for me` to jump straight to those sessions.

Agent Notch reads local session logs and the ZCode session database. If you share a snapshot with a paired device, it includes project names and short task titles. It leaves out files, commands and chat history. The app contacts GitHub when you check for updates.

**iPhone and iPad preview.** The [companion app and widgets](Mobile/README.md) are available as a personal Xcode build from this checkout. See the longest wait first, tap a row to open the right agent, and check what changed since your last visit. Sharing stays off until you enable it on the Mac. The widgets can also show a one-time snapshot without a network connection.

If Agent Notch saves you a trip back to the terminal, a star on GitHub helps other developers find it.

### Reading the marks

| Logo | Brightness | Dot |
|---|---|---|
| Claude, Codex or GLM | Full for big models, dimmed for haiku, luna and GLM's flash and air models | 🟢 working · 🟡 waiting for you · 🔴 stuck · ⚪ done |

Subagents are smaller and sit next to their parent. Past six agents in a project, the marks fold into counters.

<img src="assets/demo.gif" width="820" alt="Agents appear beside the notch, one starts waiting, the list drops down and the command is approved">

## Answer from the notch

<table>
<tr>
<td width="50%"><img src="assets/screens/ask.png" alt="Two permission requests with Allow and Deny; rm -rf is red"></td>
<td width="50%"><img src="assets/screens/heavy.png" alt="Projects, sessions and subagent trees"></td>
</tr>
<tr>
<td valign="top"><b>Permissions, questions, plans.</b> Allow with <kbd>⌃⌥Y</kbd>, deny with <kbd>⌃⌥N</kbd>, or pick an answer. Answering questions and accepting or returning plans are Claude Code only. Risky commands like <code>rm -rf</code> and <code>git push --force</code> turn red and need a click.</td>
<td valign="top"><b>Every project and subagent.</b> What each agent is running right now, plan limits, context and cost. A double-click jumps back to its chat or folder; a GLM agent, to its folder in ZCode.</td>
</tr>
</table>

Click a counter to filter the list or use the magnifying glass to search. Try `codex upload` to find a Codex session with “upload” in its project, branch, title or current activity. Press <kbd>↩</kbd> to open the first match. Pending requests stay at the top even when they don’t match.

Shortcuts only answer the oldest request after it has been fully in view for half a second. In Claude Code, choose “Always…” to review the rule before saving it. If nobody answers in 100 seconds, the agent asks in its own window as usual.

ZCode opens its own permission window at the same time as the notch shows the request: answer in either place, the first answer counts. For GLM the notch takes permissions only; questions and plans stay in ZCode's window.

## Quick search and daily replay

Press **⌃⌥K** or click Agent Notch in the list. Switch tabs with ⌘1 through ⌘4. You can change the global shortcut in Settings.

- **Search** accepts queries like `waiting for me`, `errors hexhaven` and `done today`. Use the arrows and Return to open a result. Click its star to pin it. To start a new agent, choose the client and folder, click Open in Terminal and type the task there.
- **Catch up** shows results and status changes. Mark them as read to start a new interval. Requests stay visible until answered.
- **Alerts** flags repeated command failures, overlapping file edits, long pauses and context pressure. A usage forecast appears when the reset time and consumption rate are known.
- **My day** shows how many agents worked at once. Click the chart to see the harbor at that moment. Export a GIF with the city and clock. Project names, commands and messages stay out of the animation.

Daily history stays in memory from launch until midnight or quit. The completion count covers top-level sessions observed going from working to done. Interrupted runs don't count.

[<img src="site/media/day.gif" width="648" alt="A sample day in the harbor, from the first morning task to the last evening lights">](https://forichok.github.io/Agent-Notch/#replay)

[Scrub through the day in your browser](https://forichok.github.io/Agent-Notch/#replay). Hover over a house in the app to see inside. Click it to focus the list on that project. Open a session for an overview of the task, plan, helpers and results as they become available.

### Two agents want to edit the same file

Claude and Codex both want to change `OfflineStore.swift`. Press **⌃⌥K**, type the filename and open either request with Return. Click **Compare** to see both proposals. The line below them tells you who will get your answer.

<img src="assets/screens/desk.png" width="900" alt="Claude and Codex propose different replacements for the same line in Atlas. Claude will receive the answer.">

- Each request has its own row. The oldest request comes first across projects. Click **Waiting for me** to keep your search terms and filter the list. **High risk** opens the oldest matching high-risk request.
- Compare overlapping proposals to enable **Allow** for the selected request. If another agent joins the queue for that file, review the new set. The card also names an agent who wrote to the file in the last ten minutes.
- To split the work, choose **Deny with a note… → Split the work**. Edit the draft, check the recipient and click **Send denial**. Esc discards the draft. The receipt shows who got the answer. If the request closed elsewhere, the card says so.
- Use the arrow keys to review adjacent requests. Esc from a card returns to the same results. The card fills the window on smaller screens.

`Edit` and `MultiEdit` show the text before and after each replacement. `Write` shows the proposed file contents. `apply_patch` highlights additions and deletions. The preview gets its text from the request. Agent Notch checks file and link metadata to match paths. It keeps preview code and your note out of the decision log.

File changes require a click to allow. If the full proposal is unavailable, choose **In agent window** to review it there or deny the request.

### What changed after the test passed?

Codex tested offline routes at 14:02. Claude edited `OfflineStore.swift` at 14:06. A second Codex session finished the same test at 14:07. Seconds later, Claude changed `TileCache.swift`. Which file still needs a check?

<img src="assets/screens/recheck.png" width="900" alt="The same command passed after the edit to OfflineStore.swift. TileCache.swift has no matching rerun yet. The log shows the command and a question about coverage.">

Open **Alerts → Edited after tests** and expand the file count. Click a test to inspect the command or an edit to open the file in the author's card. Copy a recheck prompt from the log and send it to the agent of your choice. Command arguments stay out of the prompt.

**Rerun passed** requires a confirmed start after the edit, the same command and working directory, and a successful result. Agent Notch uses the available records from visible sessions. A pass alone can't prove that the test covered the file, so the alert stays visible.

### Working with many agents

- After 30 minutes away from the Mac, **⌃⌥K** opens **Catch up** if anything changed while you were away. Otherwise you get Search. **My day** groups completed tasks by project. Pinned and recent sessions remain searchable for as long as the day's history is in memory.
- Use the bell on a card to hear only questions and approvals until that session ends. Completions that arrive together share a notification. An unseen request gets one quiet reminder after a minute for a 100-second request, or five minutes for a prompt in the agent's own window.
- Before sharing your screen, click the crossed-out eye in the **⌃⌥K** window. The notch, list and widget show only states and counts. Replies are disabled. Screen privacy stays on across restarts until you click **Show details**. It only affects Agent Notch.

### CPU and memory on your Mac

<img src="assets/readme/process-load.gif" width="820" alt="Calendar sync and Tile cache have matching CPU charts and a 1 next to the link icon in both the list (left) and the desktop widget (right).">

**How much memory are those two agents using?** In the first frame, Calendar sync and Tile cache each show 1.34 GB of RAM. Both rows have a **1** next to the link icon. They share a Codex process, so the total for the pair is 1.34 GB.

- **CPU and RAM** appear on the right of active Claude and Codex rows. Each chart shows the last ten CPU samples. One fully busy core reads 100%. RAM is the process’s resident memory (RSS). “No reading” means Agent Notch couldn’t verify the process.
- Visible rows update every two seconds. The chip button next to Keep awake hides the column and stops list sampling. Click the figures at the bottom of a session card for a separate reading.
- To follow the same readings on your Mac desktop, right-click the widget and choose **CPU and RAM**. Readings appear below agent names. Click a chart to open the card. Monitoring in the widget is off by default.

## Prompts and skills on a hotkey

<table>
<tr>
<td width="50%"><img src="assets/screens/prompts.png" alt="The picker under the notch: five saved prompts, most used first, with use counts and ⌘1–⌘5"></td>
<td width="50%"><img src="assets/screens/prompts-skills.png" alt="The same picker on the Skills tab: Claude Code and Codex skills with their calls and descriptions"></td>
</tr>
<tr>
<td valign="top"><b>Saved prompts.</b> <kbd>⌃⌥P</kbd> opens a search box over any app; <kbd>↩</kbd> pastes the prompt where the cursor is, <kbd>⌘↩</kbd> only copies it, <kbd>⌘1</kbd>–<kbd>⌘9</kbd> picks by row. What you used most lately comes first.</td>
<td valign="top"><b>Installed skills.</b> <kbd>⇥</kbd> switches to every skill Claude Code and Codex can load: yours, built in, from plugins and from your projects. <kbd>↩</kbd> pastes the call: <code>/name</code>, <code>/plugin:name</code> or <code>$name</code>.</td>
</tr>
<tr>
<td width="50%"><img src="assets/screens/prompts-stats.png" alt="Settings, Prompts and skills, Statistics: totals, a bar per day for 14 days and the most used prompts"></td>
<td width="50%"><img src="assets/screens/skills.png" alt="Settings, Prompts and skills, Skills: the list by agent and source, and one skill's description, call, use count, files and SKILL.md"></td>
</tr>
<tr>
<td valign="top"><b>Library and statistics.</b> <b>Settings → Prompts & skills</b> keeps the library (add, edit, duplicate, drag to reorder) and counts insertions: totals, the last 14 days, the most used.</td>
<td valign="top"><b>What each skill is.</b> Description, front matter, files, the SKILL.md itself, and how often Claude Code called it, read from its session logs.</td>
</tr>
</table>

Pasting goes through the clipboard and a ⌘V the app presses, so it needs Accessibility access; without it the prompt is copied. By default, the clipboard is put back after a short delay, unless another app has changed it. Prompts live in `~/Library/Application Support/AgentsNotch/prompts.json`.

## Agents' house on the desktop

[Explore the house in your browser](https://forichok.github.io/Agent-Notch/?demo=house#demo). Click a room to zoom in.

An optional animated pixel wallpaper: every project is a room, every agent walks around in it. Click a room or pinch to fly to it, Esc or a click outside goes back to the overview. Rooms show context batteries, limit tanks and a spend piggy bank.

<img src="assets/readme/agent-house.gif" width="820" alt="The agents' house on the desktop: rooms on islands above a pixel city, the view flies in to one room and back">

It is off by default. Turn it on in **Settings → Desktop house**, where you also pick the layout, frame rate, screens and a room per project. Nothing is drawn while windows cover the desktop. GLM agents are in the notch list only: the house has no GLM resident yet. On Auto it draws 60 fps on power, 30 on battery and 20 in Low Power Mode. While no agent works and nobody walks, the house stands still and draws nothing until something happens.

The same house also comes as a screen saver, **Agent Notch House**. macOS lets no app draw on the lock screen, but with **Lock Screen → Require password after screen saver begins: Immediately** the screen saver is what you see while the Mac is locked. Install it with **Settings → Desktop house → Screen saver → Install**, or double-click `Agent Notch House.saver` from the DMG or the release's `AgentNotchHouse-<version>.saver.zip`. Then pick it in **System Settings → Screen Saver**. The running app hands the house to it through `~/Library/Application Support/AgentsNotch/house.json`; while the app is not running, the house is empty.

## Themes and sounds

Rest the pointer on the notch or the agent icons to see who needs you. Move between them and the preview stays open. Click either to open or close the list, even with hover previews turned off.

[Preview the 23 themes](https://forichok.github.io/Agent-Notch/#themes) and save a postcard of your favorite. In [**Settings → Appearance**](https://forichok.github.io/Agent-Notch/?demo=settings#demo), pick **App**, **Notch** or **Widget** to try any of the 23 themes. The notch and widget follow the app until you choose a separate theme. The notch style applies to both the hover preview and completion notices. Pick **Classic black** for the original look or **Match the app** to link the themes again.

<img src="assets/screens/themes.png" width="720" alt="The app uses Pixel, the notch uses Observatory, and the widget follows the app.">

Sounds are set per event: an agent waits for permission, asks a question, proposes a plan, finishes, fails, or a limit runs low. Out of the box only "waiting for permission" makes a sound. Change it in **Settings → Sounds**.

## Keep the Mac awake with the lid closed

<img src="assets/readme/keep-awake.jpg" width="820" alt="Still from the launch film, marked as a dramatisation: agent logs float above a closed laptop at night">

The **Keep awake** switch sits at the top right of the agent list. It uses macOS's `pmset disablesleep` setting and shows the state read back from the system. The setting applies to the whole Mac and stays on after you quit Agent Notch, until you switch it off. Switch it off before putting the Mac in a bag.

To switch without entering a password each time:

1. Right-click the wing and open **Settings → General → Keep awake**.
2. Click **Set up** next to **Passwordless switching** and confirm the permission.
3. Enter an administrator password in the macOS dialog once.

This installs `/private/etc/sudoers.d/agent-notch-keep-awake-<UID>`, a rule for your user that allows exactly `/usr/bin/pmset disablesleep 0` and `/usr/bin/pmset disablesleep 1` as root without a password. Any process running as your user can use this permission. The app validates the rule with `visudo`; it leaves the main sudoers file unchanged.

The settings section shows whether the rule is installed and the result of the last access check. **Check access** verifies the permission using the current sleep setting. If another sudo policy requires a password, the app reports that the rule is ineffective.

Click **Remove permission** in the same settings section to remove the rule. macOS asks for an administrator password to remove it. Removing the permission does not change the current sleep mode: use the panel's **Keep awake** switch to turn that off. The permission also survives uninstalling the app, so remove it in Settings before uninstalling. If the app is already gone, remove the rule in Terminal:

```bash
sudo rm "/private/etc/sudoers.d/agent-notch-keep-awake-$(id -u)"
```

Without this permission, the panel switch still works through the usual macOS administrator dialog. An external `caffeinate` process is not needed.

## Install

Use Homebrew on an Apple silicon Mac running macOS 14 or later.

```bash
brew install --cask forichok/tap/agent-notch
```

Or [download the DMG for v0.9.0](https://github.com/Forichok/Agent-Notch/releases/download/v0.9.0/AgentNotch-0.9.0.dmg) and drag Agent Notch to Applications. This build isn’t notarized by Apple. If macOS blocks the first launch, verify the [release checksum](https://github.com/Forichok/Agent-Notch/releases/download/v0.9.0/SHA256SUMS.txt) and open **System Settings → Privacy & Security → Open Anyway**.

1. Launch Agent Notch and open a session in Claude Code, Codex or ZCode. Click the notch or menu bar icon to see its status.
2. To answer requests from the notch, open **Settings → Connection** and click **Connect** for each client you use. Monitoring alone needs no hooks.
3. In Codex, run `/hooks` and trust `notch-hook` once. In ZCode, start a new session. Click **Test request** in Agent Notch to check the connection.

## Shortcuts

| | |
|---|---|
| <kbd>⌃⌥A</kbd> | Open or close the list |
| <kbd>⌃⌥K</kbd> | Search, catch up, check alerts or replay your day |
| <kbd>⌃⌥Y</kbd> / <kbd>⌃⌥N</kbd> | Allow / deny the oldest request |
| <kbd>⌃⌥P</kbd> | Paste a saved prompt or a skill call; <kbd>⇥</kbd> switches between them |
| <kbd>⌘P</kbd> in the picker | Expand or collapse the preview |
| <kbd>⌘F</kbd> in Settings | Find a setting |
| Double-click a row | Open that agent's window |
| Right-click the notch or the wing | Hooks, sound, open at login, quit |

<details>
<summary>FAQ</summary>

**Terminal, VS Code, desktop app?** All of them. Agent Notch reads the session logs, so it doesn't matter where the agent runs.

**Do I need the hooks?** Only to answer from the notch. Without them you still see every agent and its state.

**Language?** English, or Russian on a Russian system. Force one with `AGENT_NOTCH_LANG=en` or `ru`.

**What does it read?** Files under `~/.claude` and `~/.codex`, plus the Claude app's plan-usage file, and for GLM ZCode's session store `~/.zcode/cli/db/db.sqlite`, opened read-only for one read at a time. The Skills tab also reads `SKILL.md` files in the projects listed in `~/.claude.json` and `~/.codex/config.toml`. Hook decisions are logged to `~/Library/Application Support/AgentsNotch/decisions.jsonl`.

Agent Notch uses `CLAUDE_CONFIG_DIR`, `CODEX_HOME` and `ZCODE_STORAGE_DIR` from its process environment when set (including `~` and trailing slashes), otherwise defaults to `~/.claude`, `~/.codex` and `~/.zcode`; Finder/launchd may not inherit shell variables, and the app does not source shell files.

**Why Accessibility?** To shrink the wing when a menu reaches it and to press ⌘V when you paste a prompt. Nothing else.

**Where do the ZCode hooks go?** Into `hooks.events` of `~/.zcode/cli/config.json`. ZCode runs hooks from that file only with `hooks.enabled` on, so the first install turns it on. The file as it was stays next to it as `config.json.agents-notch-backup`; removing the hooks turns the switch back off if it was off. The hooks reach the sessions opened after the install; a session that was already open sends none.

**What is missing for GLM?** The agent card (prompts, log, context, cost), ZCode skills in the Skills tab, plan limits, “Always allow”, and a resident in the agents' house.

**Uninstall?** `brew uninstall --zap agent-notch` also removes the hooks.
</details>

<details>
<summary>Build from source</summary>

Needs Xcode.

```bash
git clone https://github.com/Forichok/Agent-Notch.git && cd Agent-Notch
./scripts/test.sh && ./scripts/build.sh
open build/AgentsNotch.app
```

`--fixture <scene>` shows a made-up scene, `--snapshot <dir>` renders every scene to PNG. The promo video is a [Remotion](https://www.remotion.dev) project in [`promo/`](promo/).
</details>

---

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md) · [MIT](LICENSE) © 2026 Nikita Udalov

<sub>An independent project, not affiliated with Anthropic, OpenAI or Z.ai.</sub>
