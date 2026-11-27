# Kotobashu — Logo Guidelines (compact)

## 1. The logo
- **Idea:** A thin-line open book — *kotoba-shu*, the word book — with a soft, rounded four-point spark rising above it. The AI partner stands beside the pages; it is not trapped inside them.
- **Versions:** primary (horizontal) · stacked · symbol-only · wordmark-only · small-size cut.
- **Files:** `kit/*.svg` and `kit/variants/*.svg` for screens; expand strokes and save PDF/AI/EPS in a vector editor before print, cutting or embroidery.

## 2. Clear space
Keep a clear zone of **1 × the cap height of the “K”** (about the height of the spark) on all sides. The zone scales with the logo — never use a fixed pixel distance.

## 3. Minimum size
| Version | Screen | Print |
|---|---|---|
| Horizontal | 180 px wide | 45 mm wide |
| Symbol | 24 px | 8 mm |
| Symbol (small cut) | 16 px | 6 mm |

Below 24 px use `kotobashu-symbol-small.svg` (thicker strokes: 22 instead of 16 units, spine 14 instead of 10) or the favicon file.

## 4. Colour
| Name | HEX | RGB | CMYK | Use |
|---|---|---|---|---|
| Indigo Ink (book / wordmark) | `#26283A` | 38, 40, 58 | C34 M31 Y0 K77 | default light background |
| Indigo (spark / tile) | `#4A4E9E` | 74, 78, 158 | C53 M51 Y0 K38 | accent and app tile |
| Paper (book on dark) | `#ECECF8` | 236, 236, 248 | C5 M5 Y0 K3 | dark backgrounds |
| Light Indigo (spark on dark) | `#A6A8EA` | 166, 168, 234 | C29 M28 Y0 K8 | dark backgrounds |

**Approved pairs:** full colour on white or `#F5F5FA` · white on `#4A4E9E` · dark colours on `#171822` · black on white.

**Inside the app (nine themes):** use the one-colour version and tint both parts to the active theme’s primary text/on-surface colour. The two-colour version is for marketing, the website and app-store assets, where the Indigo Ink palette is the default.

## 5. Typography
- Wordmark: **Inter SemiBold (600)**, outlined into paths — no font is required to render it.
- Body/UI: Inter (already used by the app), fallback system sans.
- Licence: Inter is under the SIL Open Font License 1.1; see `assets/Inter-OFL.txt`. The outlined wordmark may be used freely.

## 6. Don’ts
Don’t stretch or squash · don’t recolour outside the palette · don’t rotate · don’t add shadows, outlines, gradients or glow · don’t rearrange or resize the parts of a lockup · don’t put the spark inside the book · don’t place on busy backgrounds without a calm container · don’t recreate the wordmark by typing it.

## 7. Production notes
The book outlines are strokes (16 units, 10 for the spine); a vector editor should run *Outline Stroke* + *Unite* before cutting, embroidery or spot-colour print. The mark is otherwise flat vector with two colours and no filters, masks or rasters.

## 8. Files
Masters: `kit/kotobashu-symbol-color.svg`, `kit/kotobashu-horizontal-color.svg`, `kit/kotobashu-stacked-color.svg`.
Variants: `kit/variants/` (black, white, mono, square, favicon, app icon, PNGs, `favicon.ico`, `site.webmanifest`, `head-snippet.html`).
Presentation: `kit/presentation-board.html` and `kit/renders/board/slide-*.png`.
Testing: `kit/preview.html`.

Questions about usage: keep this file with the masters.
