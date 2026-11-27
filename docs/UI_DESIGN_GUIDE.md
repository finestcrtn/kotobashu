# UI design guide: non-conversation pages

This guide is the contract for every page **except the chat conversation**
(the conversation has its own density and is deliberately not covered here).

## Goal

Every screen should read like a professional app: a single alignment rail,
a predictable spacing rhythm, compact controls, clear hierarchy, and actions
that look like actions instead of full-window banners. Choices should fit the
viewport; no page should need scrolling just to see its options.

## What a good page looks like

1. **One rail.** All content shares the same horizontal inset — 16 px on
   phone and desktop. A `ListView(padding: 16)` plus a child
   `Padding(horizontal: 20)` is a defect: it produces a 36 px edge that never
   lines up with the page above it.
2. **8 px spacing grid.**
   - 8 px between related items (label and its description, icon and text)
   - 12–16 px between groups of controls
   - 20–24 px between major sections
   - 28 px and above is a defect outside the conversation.
3. **Actions are bounded.** A button keeps its natural width up to 360 px,
   is 40–44 px tall, and is centred under the content it acts on. A button
   that spans the window is a banner, not a control.
4. **Rows are dense.** One-line tiles 48–56 px, two-line tiles 64–72 px.
   Three-line tiles only when the text genuinely needs three lines.
5. **Icons are quiet.** 18–24 px inline, 32–40 px as a page motif. A 56 px
   success icon is decoration that pushes real content off screen.
6. **One heading style per level.** Page title, section label, body and
   caption each use one text style across all pages. No one-off font sizes.
7. **No orphaned space.** Gaps are either meaningful separators or zero. A
   leftover 30 px spacer before a footer is not a design decision.

## How to detect a bad page

Mechanical signals, all grep-able:

| Signal | Why it is wrong |
|---|---|
| `SizedBox(width: double.infinity)` around a `FilledButton`/`OutlinedButton`/`TextButton` | Makes the action a full-width banner |
| A Material button directly inside a `ListView` child | `ListView` gives children **tight** cross-axis width, so the button becomes full width; wrap in `WideAction` |
| A button directly inside a `Column(crossAxisAlignment: .stretch)` | Same tight-constraint problem |
| `EdgeInsets.all(24)`, `EdgeInsets.fromLTRB(..., 28, ...)` | Off the 16 px rail and outside the spacing grid |
| `SizedBox(height: 20)` or larger between related controls | Breaks the 8 px rhythm |
| `Icon(size: 44)` or larger outside the conversation | Oversized motif |
| `Size.fromHeight(52)` on a button | Fat button |
| Nested `Padding` + `Card` + `ListTile` that each add horizontal inset | Double/triple padding and misaligned edges |
| Mixed padding values within one page (8, 12, 20, 28) | Uneven, hand-tuned look |

## The fix primitives

- `WideAction(child: Button(...), height: 44)` — centres and caps an action.
  Use it whenever the parent gives a button tight width (`ListView`,
  stretched `Column`, `SizeBox(width: double.infinity)`).
- `SettingsPageFrame(maxWidth: …)` — centers a form rail on wide windows.
- `ListTileThemeData(visualDensity: .compact, minTileHeight: 48)` — global
  row density; do not add per-tile `isDense` hacks.
- Theme button styles — global height/ceiling; text styles stay untouched.

## Review checklist before calling a page done

- [ ] Every button is wrapped in `WideAction` if its parent is tight-width.
- [ ] All horizontal padding is 16 px; no stacked insets.
- [ ] All spacers are on the 8 px grid and no larger than 24.
- [ ] Heading/section/body styles match the rest of the app.
- [ ] Icons are <= 40 px.
- [ ] The page fits a 800 px-high viewport without scrolling for choices.
- [ ] Screenshots at 360 px and 1280 px width show the same left edge.
