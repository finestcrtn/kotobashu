# Project Agent Rules

## Communication style

- Be extremely concise in all responses to the user. Cut filler, preamble,
  post-analysis, and redundant explanations. One to three sentences max unless
  listing concrete items (files, steps, options).
- Do NOT summarize what you already did unless asked. Do NOT narrate your own
  process ("Let me check...", "Now I'll examine..."). Just do it and give the
  answer.
- No "Based on...", "Here is...", "The answer is...", "I'll start by...".
- Think hard, but keep internal reasoning out of the reply. Only surface what
  the user needs to know.

## Anti-repetition / no thinking circles

- Detect when reasoning starts repeating the same lines, conclusions, or
  re-deriving the same points. If you notice a circular loop, STOP immediately.
- Instead of spinning, escalate depth: analyze the actual code/files, discover
  new facts, search for information you lack, and produce novel insights.
- Never waste tokens re-reading what you already know. If you're stuck in a
  loop, change approach: form a new hypothesis, look at a different angle, test
  a concrete assumption with a tool call, or read a file you haven't opened yet.
- Progress = new information or concrete action. If a turn produces neither,
  pivot rather than repeat.

## Running administrative commands

- Never use `sudo` for administrative or root tasks.
- Use `pkexec` instead. For example: `pkexec pacman -S <package>`.
- `pkexec` will pop up a graphical password prompt (KDE/Polkit); wait for it to be confirmed before continuing.
- If a command or script calls `sudo` internally, do not silently work around it. Stop and flag it to the user.

## Project state & documentation

- `current_state.md` is the source of truth for the project: section 1 = project description + file map, section 2 = change log, section 3 = current plan with done/pending markers.
- **After every `/compact`, you MUST  read `current_state.md` first** to refresh knowledge of the project before doing anything else. it's CRITICAL!
- you MUST Update `current_state.md` after every change is done: add a change-log entry and update the plan markers (done/pending). Update all three sections when needed.
- Don't re-read the file on every turn; read it when a task needs the context.

## Project design rules

- The project is strictly component-based. Each component lives in its own directory with a stable, documented interface. Changes inside one component must never break another.
- Components communicate only through explicit interfaces (function signatures / message formats), never through shared global state.
- AI providers must be swappable: all provider-specific logic is isolated behind one interface. Nothing outside the provider layer may depend on a specific provider (e.g. the local Qwen model).
- No secrets or API keys are stored in the repo. The default provider is a local Qwen model (fully offline) and needs none.

## Verification

- After implementing, run the component's test/verification command before marking a plan step done.
