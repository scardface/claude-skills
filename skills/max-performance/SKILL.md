---
name: max-performance
description: Maximize CPU, GPU, and RAM on this Mac for heavy coding, builds, or AI inference. Call with "restore" to undo.
---

# Max Performance

Pins all system resources to maximum for intensive work sessions.

## When to invoke
- User says "max performance", "full power", "max out resources", "crank it up", or similar
- Before a long build, model inference run, or overnight task
- `/max-performance` — enable
- `/max-performance restore` — undo and return to defaults

## Hardware context
- Apple Silicon, 18 cores, ~48 GB RAM
- Integrated GPU shares the same unified memory pool
- High Power Mode (`powermode 2`) is the single biggest lever — it pins CPU/GPU/Neural Engine to max clocks

---

## Steps: Enable

Run each of the following Bash commands in order. If any require sudo, run them — they are safe, reversible system settings.

Run all power settings and RAM flush in a single osascript call — this shows the macOS password dialog once, then applies everything:

### 1–4. Power + RAM + Spotlight (one command)
```bash
osascript -e 'do shell script "pmset -a powermode 2 && pmset -a disablesleep 1 displaysleep 0 sleep 0 disksleep 0 && mdutil -a -i off && purge" with administrator privileges'
```
- `powermode 2` — pins CPU/GPU/Neural Engine to max clocks (biggest single lever)
- `disablesleep 1 displaysleep 0 sleep 0 disksleep 0` — prevents all sleep during long tasks
- `mdutil -a -i off` — pauses Spotlight so it stops stealing CPU and disk IO
- `purge` — flushes inactive RAM so processes get clean physical memory

Note: `tmutil disable` (Time Machine) requires Full Disk Access for Terminal — skip it. Pause Time Machine manually via System Settings → General → Time Machine if needed.

### 5. Report current state
```bash
pmset -g | grep -E "powermode|sleep|disablesleep|displaysleep|disksleep"
sysctl hw.physicalcpu hw.memsize
vm_stat | grep -E "Pages free|Pages active"
```
Show the user a plain-English summary of what changed and current free RAM.

---

## Steps: Restore

```bash
osascript -e 'do shell script "pmset -a powermode 0 && pmset -a disablesleep 0 displaysleep 60 sleep 1 disksleep 10 && mdutil -a -i on" with administrator privileges'
```

Then confirm to the user that defaults are restored.

---

## Overnight / Unattended Mode

When the user wants to go to sleep and wake up with everything done, activate this mode alongside the performance settings. It keeps the task running, handles approval dialogs automatically, and texts the user only when a human decision is truly required.

**User's phone number for iMessage fallback: 7135160668**

### How to handle approvals

Work through these three tiers in order. Stop at the first one that succeeds.

---

#### Tier 1 — Click it (computer-use)

First call `mcp__computer-use__request_access` to request access to the screen and input. Then loop:

1. Take a screenshot with `mcp__computer-use__screenshot`
2. Look for any dialog, alert, or permission prompt blocking progress
3. If found — identify the affirmative button ("Allow", "OK", "Continue", "Grant Access", "Approve", "Yes", "Install", "Retry")
4. Click it with `mcp__computer-use__left_click`
5. Take another screenshot to confirm it was dismissed
6. Resume the blocked task

Common dialogs to watch for:
- macOS permission prompts (Screen Recording, Accessibility, Contacts, Microphone)
- "Do you want to allow…" system alerts
- App update / install prompts
- Build tool permission requests (codesign, keychain access)
- Terminal "sudo requires a password" — if the osascript password dialog appears, click the password field, type nothing (password was pre-approved), and click OK. If that fails, go to Tier 2.

---

#### Tier 2 — iMessage the user

Use this when Tier 1 fails — the dialog requires a password, biometric, or a decision only the user can make.

```
mcp__Read_and_Send_iMessages__send_imessage
  to: "7135160668"
  message: "GReader build paused — need your approval. [Describe exactly what the dialog says and what options are available]. Reply YES to approve or NO to skip."
```

Then poll for a reply every 60 seconds:
```
mcp__Read_and_Send_iMessages__read_imessages
  contact: "7135160660"
```

When the user replies:
- "YES" / "yes" / "y" / "approve" → take the affirmative action and continue
- "NO" / "no" / "skip" → dismiss or cancel the dialog and continue without that step
- Anything else → send a clarifying follow-up

---

#### Tier 3 — Save state and wait

If neither computer-use nor iMessage resolves it (e.g., no iMessage reply after 10 minutes):

1. Write a summary of where the task stopped and why to `/tmp/overnight_status.txt`
2. Send one final iMessage: "Build is paused and waiting. Check /tmp/overnight_status.txt when you wake up."
3. Stop attempting further actions — do not loop indefinitely

---

## After running either mode

Tell the user in plain English:
- What changed
- Whether it worked (check the pmset output)
- One sentence on what to do next (e.g. "You're ready — start your build.")
- For restore: "Back to normal — the Mac will sleep and index again as usual."
