# Diskie design

The visual source of truth for Diskie. Tokens live in `Sources/Diskie/Views/Theme.swift`.

## Concept

**A plat map of your disk.** Diskie draws storage the way a surveyor draws land: flat, exact parcels on a quiet sheet. The window chrome is plain graphite (or warm paper in light mode) built from native macOS materials. Colour belongs to the map alone, so the eye goes straight to what takes the space.

Diskie is a tile map. It never uses rings, wedges or radial charts.

## Palette

Chrome follows the system appearance; every token has a light and a dark value.

| Token | Dark | Light | Use |
|---|---|---|---|
| `canvas` | `#151618` | `#F2F1ED` | Window content, behind the map |
| `surface` | `#1D1E21` | `#FFFFFF` | Panels, the list, the info bar, the tray |
| `line` | system separator | system separator | Hairlines, 0.5 pt |
| `wash` / `washStrong` | primary 6% / 10% | same | Hover, neutral selection, folder groups |
| `accent` (brand lime) | `#C3F04D` | `#3F7A00` | The mark, the one primary action per screen, healthy capacity |
| `good` | `#7FD58B` | `#2C7A3F` | Shrunk, safe to remove |
| `warn` | `#F2B84B` | `#9A5B00` | Check first, disk filling up (85%+) |
| `danger` | `#FF6F61` | `#C2331F` | Grew, be careful, disk nearly full (95%+) |
| `purgeable` | `#4FB3BA` | `#2F8F96` | Space macOS can reclaim |

Native controls (checkboxes, pickers, focus rings) keep the user's system accent colour. Lime is never used as a global tint.

### File-type colours

Defined in OKLCH so they share one lightness family and differ by hue only.

| Type | L | C | Hue |
|---|---|---|---|
| Apps | 0.74 | 0.14 | 30 |
| Archives & installers | 0.77 | 0.12 | 62 |
| Images | 0.84 | 0.13 | 95 |
| Code & dev | 0.78 | 0.13 | 150 |
| Documents | 0.74 | 0.11 | 240 |
| Video | 0.70 | 0.13 | 295 |
| Audio | 0.74 | 0.13 | 350 |
| System & data | 0.53 dark / 0.73 light | 0.04 | 245 |
| Other | 0.40 dark / 0.84 light | 0.008 | 260 |

The two neutrals sit close to the chrome on purpose. "Other" is everything Diskie can't name, so it recedes instead of shouting.

## Type

- **UI text:** SF Pro. Page title 26 bold (−0.4 tracking), welcome title 30 bold, section label 11 semibold secondary, body 12.5–13, captions 11.
- **Figures (sizes, counts, percentages):** SF Pro Rounded with monospaced digits (`Font.figure`). Sizes are the content, so they get the weight: hero 30–52 bold, row 12 semibold.
- **Paths:** SF Mono 10.5–11 (`Font.path`).
- **Wordmark:** "Diskie" in SF Pro Rounded bold. Rounded is not used for other words.
- Status words (Safe to remove, Keep, New) are 9.5 pt bold uppercase with 0.6 tracking and a signal colour. No capsules.

## Spacing and shape

- 4 pt base. Page padding 32 horizontal, 28 top. Panel padding 14–18. Row heights 26 (dense), 32 (list), 38–42 (headers).
- Corner radii: panels 10, buttons 6–8, list rows 6, map tiles 8 / 5 / 3.5 by depth.
- One surface per group, rows split by hairlines. No card grids, no shadows inside the window.
- Selection is neutral (`washStrong`), like Finder's sidebar. Only the glyph of the selected section takes the accent.

## Map rendering rules

1. **Open folders are neutral groups.** A folder drawn with its contents is a `primary 5.5%` plate with a name strip (name left, size right). It has no colour and no border.
2. **Leaves carry the colour.** A file, or a folder drawn closed, is filled with its type colour as a soft vertical gradient (+0.03 L at the top, −0.035 L at the bottom). No strokes.
3. **Composition strip.** A closed folder with mixed contents shows its type mix as a 4–6 pt inlaid strip along its base. This is how a grey folder tells you it is 30% code.
4. **Depth.** Two levels always; a third inside tiles larger than 104 × 84 pt unless one child is over 85% of the folder. Gaps 4 / 2 / 1.5 pt.
5. **Labels.** Name in SF Pro semibold, size beneath in rounded figures. A label is drawn only if it fits whole; the size is dropped before it is ever clipped. Ink is black 84% on light tiles and white 95% on dark ones.
6. **Hover** lightens the tile and adds a 1 pt ring. **Selection** is a 2 pt ring in the primary text colour, drawn in the gap around the tile so it reads on every hue.
7. **Type highlight** fades every tile that is less than half that type to 20% opacity.
8. **Hidden and purgeable space** are hatched diagonally: space that is not made of files you can open.
9. **"+N smaller"** is an empty plot with a dot grid.

## Motion

- Zooming in or out: 220 ms ease-out, opacity plus a 0.975 scale.
- Scanning: the four tiles of the mark breathe one after another.
- Live numbers use the numeric-text content transition.
- With Reduce Motion on, zoom is a short fade and the scanning mark stands still.
- Nothing animates for decoration.

## Icon and mark

A capital **D cut into four map tiles**: a tall lime stem, a paper-white quarter, a coral tile and a sky-blue tile that carries the curve of the bowl. It sits on a graphite macOS squircle.

- Geometry: `DiskieMarkGeometry` in `Theme.swift`. The same shape draws the in-app mark, the menu bar template glyph and the app icon.
- The icon is generated: `swift scripts/make-icon.swift` writes `Resources/AppIcon.png` (1024 × 1024). Change the geometry in both places together.

## Accessibility

- Text contrast targets 4.5:1 on every surface in both appearances; tile ink is picked from the tile's lightness.
- Status never relies on colour alone: every signal colour comes with a word, a sign or a figure.
- Custom controls carry VoiceOver labels; the map exposes its top-level items as accessibility children.
- All map actions are on the keyboard: Space (Quick Look), ⌫ (tray), Return (zoom in), Esc or ⌘↑ (back).
