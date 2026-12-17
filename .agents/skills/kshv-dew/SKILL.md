---
name: kshv-dew
description: Build interfaces in Dew: vivid liquid-glass beads (green, blue, red) on calm white surfaces, built on ui-sdk. Use when creating or restyling buttons, toggles, sliders, menus, selects, tooltips, cards, sidebars, steppers or whole screens in this style, or when someone asks for "glass", "liquid", "bead", "Dew" or "shiny but clean" UI. Triggers on: glass button, liquid glass, glossy, bead, Dew, shiny UI, iOS-like controls, glass card, glass sidebar, pipeline stepper.
---

# Dew

One idea carries the whole style: **colour only ever arrives as a glass bead.** Surfaces are quiet white sheets; the beads (a button, a switch fill, an icon, a badge, the active row) are where light, gloss and hue live. A screen full of cards stays calm because nothing but the beads shines.

The source of truth is the component library in `assets/`: `glass.tsx` (the material), `controls.tsx` (button, switch, slider, checkbox, radio), `popups.tsx` (menu, select, segmented, tooltip), `surfaces.tsx` (card, sidebar, badge, avatar, progress, item), `pipeline.tsx` (liquid stepper). Exact layer values are in [references/recipes.md](references/recipes.md). Reuse the components; never re-derive the material per screen.

## 1. Is it a bead or a surface?

```
Does the element carry meaning the eye should find first
(an action, a state, a status, an identity)?
├── Yes → bead: `gl` + data-tone + <GlassLayers/>
│   ├── Primary or affirmative action, "on", success, live → green or blue
│   ├── Destructive, recording, failed, urgent           → red
│   └── Secondary action, empty control, thumb, knob      → white bead
└── No → surface
    ├── Holds content          → Card: white, radius 20, 18px padding, hairline + soft deep shadow
    ├── Holds navigation       → Sidebar: recessed #f4f4f6 panel, white bead marks the active row
    ├── Something is pressed in (track, groove, field) → well (WELL recipe)
    └── Text, dividers, lists  → plain; hairline rgb(0 0 0/0.06) at most
```

Why: when surfaces also glow, nothing reads as important and the screen looks like a candy shop. Glass is the emphasis; spend it only where the eye should land.

## 2. Pick the hue

- Use only the palette hues: blue `oklch(0.7 0.19 255)`, green `oklch(0.79 0.21 148)`, red `oklch(0.67 0.23 27)`. Never invent a fourth hue for a bead.
- Fills sit darker than the palette so white type reads: blue −0.05 L, green −0.10 L, red −0.03 L.
- A row of three hue beads reads as a set; two beads of the same hue side by side read as a mistake. Vary hue across siblings, or make all but one white.
- Status maps fixed: green = live/done/success, blue = in progress/selected/info, red = danger/failed/urgent. A neutral fact (a count, a hash, "Replaced") is a *white* glass badge, never a hue and never a flat grey chip. Flat chips next to glass ones read as unfinished.

## 3. Pick the shape

| Element | Shape | Size → radius |
|---|---|---|
| Icon-only button, avatar, icon bead, slider thumb, switch knob, radio | full circle | — |
| Button with a label | semi-rounded | 32 → 10, 40 → 12, 48 → 14 |
| Switch, slider track, progress, badge, tooltip | pill | — |
| Checkbox | rounded square | 20 → 6 |
| Select trigger, segmented control | semi-rounded | 40 → 12, items inside → 9 |
| Popup sheet | 14, items inside 9 (5px gap) | |
| Card | 20 | |
| Sidebar | 18, rows 10 (8px gap) | |

Anything nested takes the parent's radius minus the gap between them. Why: icon beads read as liquid only when round, labelled buttons look tidier with soft corners; rounded-square icon buttons and semi-rounded switches were both rejected as less clean.

## 4. The material, layer by layer

Every bead is the same five layers, in this order, from `<GlassLayers/>`:

1. **face** — fill gradient lighter at the top, a 0.75px hairline in a deeper shade of the hue, a soft drop shadow tinted with the hue (neutral black in dark mode).
2. **glass** — light pooled at the bottom in a lighter, slightly cyan-shifted shade; a bright inner rim; shade under the top edge.
3. **gloss** — one soft *radial* highlight across the top half. Never a hard-edged band: rectangle gloss shows its ends on pills.
4. **sink** — inset shadow, visible only while pressed.
5. **ink** — white text and icons with a 1px drop shadow in a dark shade of the hue.

Never add: white bevel rings around buttons, outer coloured glows, glows that follow the cursor, 3D tilt, parallax ink. Every one of these was built and rejected — the bead must look like an object, not an effect.

## 5. States

| State | What changes | What never changes |
|---|---|---|
| Hover | gloss brightens (opacity 0.75 → 1), drop shadow 2px deeper | position, size, hue |
| Press | sink layer fades in, shadow tucks in 6px, scale 0.97 (0.03), gloss dims | hue |
| Focus (keyboard) | 2px outline in the bead's hue at 50%, 3px offset | — |
| Checked / on | a hue bead *fills into* the white one: clip-path circle from the centre (checkbox, radio) or the left (switch, pipeline) | — |
| Disabled | opacity 0.45, no hover or press | — |
| Pending | swap icon for spinner via `data-show`, `aria-busy` from ui-sdk Button | label |

Drive hover and press with the registered `--hv`/`--pr` properties so every layer moves together. Why: a state that only recolours reads flat; a state that moves the bead reads cheap. Light and depth are the only levers.

## 6. Motion

- Springs: `cubic-bezier(0.32, 0.72, 0.2, 1)`, no overshoot, ever. Controls must feel weighted, not bouncy.
- Fills and slides 360–420ms; hover and press 140–160ms; popups enter 150–180ms.
- Popups (menu, select) exit in 90ms. **Tooltips exit instantly.** ui-sdk waits for exit transitions before unmounting, and a paused or interrupted transition leaves a tooltip frozen half-visible and overlapping the next one.
- Every changing number uses the rolling digit (`Flow`). A plain text swap on a number is a bug.
- Liquid always comes from somewhere: it pours from the bead before, along a tube, and fills from the side it enters. Nothing in this style appears from nowhere.
- Pair every looping or travelling animation with `prefers-reduced-motion`: drop scale and travel, keep fades.

## 7. Build on ui-sdk, never around it

- Every interactive piece is a ui-sdk part (`Button`, `Switch`, `Slider`, `Checkbox`, `RadioGroup`, `Select`, `Menu`, `Tooltip`, `SegmentedControl`, `Progress`, `Avatar`). Never hand-roll a `role=`.
- Style from state attributes: `data-checked`, `data-highlighted`, `data-open`, `data-dragging`, `data-starting-style`, `data-ending-style`. Never inline styles for state.
- When `web.css` is loaded, reset in-flow parts with `:where(.your-class):where([data-slot]) { all: unset; }`. Zero specificity so your own classes win; unlayered so it beats the components layer.
- Never `all: unset` a popup. Menus, selects and tooltips live in the top layer and ui-sdk positions them inline; override only margin, padding, border, background, radius, shadow.
- Slider thumbs and segmented indicators are positioned inline by ui-sdk. Size them; never set their top, left or translate.

- Keep the material's base rules (`.gl`, each tone, `data-flush`) inside `:where()` so they have zero specificity, and keep only `.gl { isolation: isolate }` at normal specificity. Several screens on one page each inject the sheet; a plain `.gl { position: relative }` that loads later knocks every absolutely positioned bead (tube fills, switch fills, sliding marks) back into the flow.

## 8. Compatibility and cost

- Precompute every hue shade in JS as plain `oklch()`. Never use relative colour syntax (`oklch(from …)`): it cuts off Safari before 18 and Firefox before 128.
- No `filter` on faces at rest: each one is a compositing layer. Hover brightens through gloss opacity instead.
- `backdrop-filter` only on popup sheets, always with `-webkit-backdrop-filter`, and the sheet stays ≥ 0.97 opaque so text behind never bleeds through.
- `light-dark()` for every colour; every bead has a dark value. White beads turn graphite in dark mode; hue beads keep their hue and swap the tinted shadow for black.

## 9. Compose a screen

1. Find the one moment the screen exists for (ship a release, pick a plan, record a note). Build it as the hero card, and make the glass do the work there: a pipeline that pours, a fill that grows, a bead that turns green.
2. Everything else is supporting cards in the same white. Each card gets at most one hue bead in its header.
3. Columns share a top edge and a bottom edge. A card never keeps an empty band to match its neighbour — fill it with content that earns its place, or let it shrink.
4. Open on a state worth looking at, not an empty one; flows start only on user input.
5. Count the hue beads on screen. More than ~8 in view means some should be white.

## Never

- Coloured surfaces, gradient page backgrounds, glass cards.
- Fourth hues, purple, rainbow.
- Cursor-tracking light, tilt, or anything that moves on hover.
- White rings around buttons, outer glows as decoration.
- Dots inside slider tracks; step marks, if any, sit under the track.
- Showing a component that isn't finished. Five polished components beat fifteen uneven ones.

## Install the library

Copy `assets/` into the project (for example `src/components/dew/`). It needs `@ui-sdk/react`, `@ui-sdk/core` and `motion`. Render `<GlassStyles />` once, and each module's CSS export (`HALO_CSS`, `POPUP_CSS`, `SURFACE_CSS`, `PIPELINE_CSS`) once, near the root, inside a `<style>` tag. Then build screens from the exported components; reach for the raw `gl` class only for a bead the library doesn't have yet, and add it to the library when you do.
