# Kotobashu UI Design System

Version 3.0 · Flutter desktop-first, responsive across mobile and desktop

## Intent

Kotobashu should feel like a calm, professional learning workspace: the clarity
of a support tool, the steadiness of a wellbeing app, and the warmth of a
coworking space. Version 3 replaces the single bright-blue direction with a
**theme system** of eight curated palettes and explicit, stable tool colors.

Preserve screen structure, navigation order, labels, callbacks, persistence,
model behavior, and feature availability. The appearance preferences are the
only intentional behavior addition.

## Design principles

1. **Muted, low-glare palettes** — no saturated electric blue; accents are deep
   and comfortable for long sessions.
2. **Eight complete themes** — each preset ships a light and a dark palette,
   never a generic inversion.
3. **Stable tool color coding** — Hint = amber, Translate = violet, Suggest =
   teal, Replay = blue in every theme. Position and icons reinforce the color.
4. **Clear hierarchy** — primary action uses the theme primary; secondary and
   tertiary accents are complementary but quiet.
5. **Readable in both modes** — text ≥ 4.5:1, control boundaries ≥ 3:1.
6. **Soft depth** — fine borders and restrained shadows; no glass effects.
7. **Motion confirms cause and effect** — short, shared tokens; reduced motion
   removes transform/opacity animation.

## Theme presets

| Id | Name | Character |
|---|---|---|
| `indigo` | Indigo Ink | Deep indigo, softened, cool greys — default |
| `sage` | Sage & Slate | Calm muted green with slate neutrals |
| `clay` | Clay & Cream | Warm terracotta and cream, editorial |
| `ocean` | Ocean Mist | Deep teal with slate neutrals |
| `plum` | Plum Dusk | Muted plum with warm greys |
| `forest` | Forest | Deep forest green and warm paper |
| `graphite` | Graphite | Neutral charcoal with amber accent |
| `lavender` | Lavender Fog | Soft lavender with cool neutrals |

Each preset defines: `canvas`, `surface`, `surfaceSoft`, `surfaceRaised`,
`ink`, `inkSecondary`, `inkMuted`, `line`, `primary`, `secondary`, `tertiary`,
`error`, `hint`, `translate`, `suggest`, `replay`, `mistake`, `fix`, `onAccent`,
`shadow`. Container colors are derived at build time by tinting the surface
with the accent color, which keeps each theme internally consistent.

## Default (Indigo Ink) light tokens

| Token | Hex | Use |
|---|---:|---|
| `canvas` | `#F5F5FA` | Page background |
| `surface` | `#FFFFFF` | Cards, dialogs, menus, fields |
| `surfaceSoft` | `#ECECF5` | Quiet controls and input fill |
| `surfaceRaised` | `#DEDEF0` | Hover/pressed surface |
| `ink` | `#26283A` | Primary text |
| `inkSecondary` | `#585B72` | Supporting text |
| `inkMuted` | `#64677E` | Metadata |
| `line` | `#DADAF0` | Borders |
| `primary` | `#4A4E9E` | Main action, selection |
| `secondary` | `#7A5B8C` | Complementary accent |
| `tertiary` | `#B85B6A` | Warm emphasis |
| `error` | `#B33A4A` | Destructive/error |

## Default dark tokens

| Token | Hex |
|---|---:|
| `canvas` | `#171822` |
| `surface` | `#202132` |
| `surfaceSoft` | `#2A2C42` |
| `surfaceRaised` | `#363954` |
| `ink` | `#ECECF8` |
| `inkSecondary` | `#BABBD2` |
| `line` | `#373A55` |
| `primary` | `#A6A8EA` |
| `secondary` | `#C9A6DC` |
| `tertiary` | `#E79AA6` |
| `error` | `#F08E97` |

## Tool accent colors

Exposed through the `AppSemanticColors` theme extension so every widget reads
the active palette. The hue family stays constant across themes:

| Tool | Hue family | Light (default) | Dark (default) |
|---|---|---:|---:|
| Hint | Amber | `#9A6B1F` | `#E7C274` |
| Translate | Violet | `#6D5AA0` | `#B6A6E8` |
| Suggest | Teal | `#2E7D6B` | `#8FD3BC` |
| Replay | Blue | `#4A6E8A` | `#9CC4E0` |
| Mistake | Coral | `#F2C4BC` | `#E8A79B` |
| Fix | Mint | `#C4E8D3` | `#A8DCBE` |

Widgets that must use these roles: hint chip, translate chip (main reply and
message list), suggested replies, replay buttons (main reply and message list),
playing status, and word-correction highlights.

## Typography

- Inter via the existing Google Fonts dependency; Japanese uses platform fallback.
- Display 24–32 / headings 18–24 / body 15–16 / supporting 13–14.
- Sentence case; no arbitrary tiny labels.

## Spacing, shape, elevation

- 4 / 8 / 12 / 16 / 20 / 24 / 32 px rhythm.
- Tap targets ≥ 44 px; primary controls ≥ 48 px.
- Radii 10 / 14 / 18 / 22 / pill.
- Settings forms are capped to a centered rail (720–920 px) and wrap at narrow
  widths instead of clipping.

## Motion

| Token | Duration | Curve |
|---|---:|---|
| `tap` | 100 ms | easeOut |
| `quick` | 160 ms | easeOutCubic |
| `standard` | 220 ms | easeInOutCubic |
| `transition` | 300 ms | easeOutCubic |
| `stagger` | 40 ms/item | easeOutCubic |

Adapted from UI Motion Prompts public patterns (Soft Press, Scale Pop, Toast,
Staggered Dropdown, Check Draw). Flutter-native animations only; no new package.

## Appearance settings

- A dedicated **Appearance** page is reachable from the existing ⋯ menu.
- It lists all themes with swatches and descriptions, a tool-color preview, and
  a Light/Dark segmented control.
- Selection updates `AppThemeController` immediately and persists
  `themePreset` and `themeMode` in `config.json`.
- Absent config falls back to `indigo` + light.
- Theme changes never reset navigation or feature state.

## Non-goals

- No new dependency, network font, or continuous background animation.
- No feature, copy, or information-architecture changes beyond Appearance.

## Source of truth

- This document: `design-system/kotobashu/MASTER.md`
- Tokens and registry: `app/lib/src/core/theme/app_theme.dart`
- Appearance UI: `app/lib/src/features/chat/appearance_settings_page.dart`
