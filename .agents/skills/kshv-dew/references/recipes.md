# Dew recipes

Exact values, copied from `assets/glass.tsx`. When the library changes, update this file from it; never tune values per screen.

## Hue shades

All shades derive from the palette colour `(L, C, H)` and the tone's depth `d` (blue 0.05, green 0.10, red 0.03). `at(dl, kc, dh, a)` = `oklch(L+dl  C·kc  H+dh / a)`, computed in JS.

| Variable | Value |
|---|---|
| `--gl-fill` | `radial-gradient(120% 105% at 50% 0%, at(0.03−d, 0.95, 0) 0%, at(−d, 1, 0) 55%, at(−d−0.07, 1.05, 0) 100%)` |
| `--gl-pool` | `radial-gradient(75% 48% at 55% 96%, at(0.17, 0.7, −14, 0.6), transparent 75%), radial-gradient(50% 30% at 30% 85%, at(0.2, 0.5, −14, 0.25), transparent 70%)` |
| `--gl-inner` | `inset 0 1px 0.5px #fff/0.5, inset 0 0 0 1px at(−0.25,1,0,0.3), inset 0 0 0 1.75px at(0.2,0.6,−14,0.45), inset 0 0 7px 1px at(0.16,0.6,−14,0.5), inset 0 −3px 5px at(0.22,0.5,−14,0.55), inset 0 4px 8px −3px at(−0.35,1,0,0.35)` |
| `--gl-gloss` | `#fff / 0.34` |
| `--gl-sink` | `inset 0 3px 8px at(−0.4, 1, 0, 0.45)` |
| `--gl-drop` | light `at(−0.25, 1, 0, 0.4)`, dark `#000 / 0.7` |
| `--gl-edge` | light `at(−0.22, 1, 0, 0.35)`, dark `#000 / 0.5` |
| `--gl-ring` (focus) | `at(0, 1, 0, 0.5)` |
| ink shadow | `drop-shadow(0 1px 1px at(−0.38, 1, 0, 0.45))` |

## White bead

| Variable | Light | Dark |
|---|---|---|
| fill | `#fdfdfd → #f4f4f6 (60%) → #e9e9ed`, radial at 50% 20% | `#383a40 → #2b2c31 → #222327` |
| pool | `#fff/0.95` radial at 50% 90% | `#fff/0.06` |
| inner | `inset 0 5px 8px −3px #000/0.07, inset 0 −2px 2px #fff, inset 0 0 0 1px #fff/0.9` | `#000/0.4`, `#fff/0.07`, `#fff/0.06` |
| gloss | `#fff/0.9` | `#fff/0.07` |
| edge | `#000/0.1` | `#000/0.55` |
| drop | `#000/0.2` | `#000/0.7` |
| ink | `#2c2c30` | `#e4e4e7` |

## Layers

```css
.gl-face  { box-shadow: 0 0 0 0.75px var(--gl-edge),
                        0 calc(10px + hv*2px − pr*6px) calc(18px + hv*4px − pr*9px) −8px var(--gl-drop),
                        0 calc(2px − pr*1px) 3px var(--gl-contact); }
.gl-gloss { inset: 1.5px 1.5px 46% 1.5px; background: radial-gradient(62% 100% at 50% 0%, var(--gl-gloss), transparent);
            opacity: calc(0.75 + hv*0.25 − pr*0.5); }
.gl-sink  { opacity: var(--pr); }
```

`--hv` and `--pr` are registered with `@property` (number, inherits) and transition at 160ms and 140ms.

Flush glass inside a well (a switch fill, slider fill, progress) sets edge, drop and contact to transparent and the gloss inset to `1px 1px 50% 1px`.

## Well

```css
background: light-dark(#e2e2e6, #2a2b2f);
box-shadow: inset 0 1px 2px light-dark(#000/0.12, #000/0.5),
            inset 0 0 0 0.5px light-dark(#000/0.04, #000/0.3),
            0 1px 0 light-dark(#fff/0.9, #fff/0.04);
```

## Surfaces

| Surface | Recipe |
|---|---|
| Card | `#fff` / `#1b1c1f`, radius 20, padding 18, `0 0 0 0.5px #000/0.08, 0 1px 2px #000/0.04, 0 14px 30px −16px #000/0.16, inset 0 1px 0 #fff` |
| Sidebar | `#f4f4f6` / `#161719`, radius 18, padding 8, `inset 0 0 0 0.5px #000/0.05`; the active row is a white bead with drop `#000/0.12` |
| Popup sheet | `#fff/0.97` / `rgb(36 37 41/0.97)`, blur 16 saturate 1.6, radius 14, padding 5, `inset 0 1px 0 #fff, 0 0 0 0.5px #000/0.1, 0 16px 36px −10px #000/0.22` |
| Tooltip | white bead pill, 30px tall, 12px side padding, 13px/500 text, 10px from the trigger |

## Sizes

| Control | Size |
|---|---|
| Button | 32 / 40 / 48 tall, padding 11–12 / 14–16 / 18–20, text 13 / 14 / 15 |
| Switch | 48×28 well, 22px knob, 3px gap; knob stretches 5px while pressed |
| Slider | 8px track, 24px thumb with an 8px hue pip, value bubble 26px tall, 10px above |
| Checkbox / radio | 20px, radio pip 8px |
| Pipeline bead | 52px, 10px tube, spinner ring 5px outside |

## Motion

| Thing | Duration | Curve |
|---|---|---|
| Fill, slide, knob, indicator | 360–420ms | `cubic-bezier(0.32, 0.72, 0.2, 1)` |
| Pipeline pour | 620ms | `cubic-bezier(0.45, 0, 0.25, 1)` |
| Hover / press | 160 / 140ms | ease-out |
| Popup in / out | 150–180ms / 90ms | spring in, ease out |
| Tooltip in / out | 120–200ms / 0ms | spring in, instant out |
