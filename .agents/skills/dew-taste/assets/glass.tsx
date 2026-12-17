// The palette hues. A bead only ever takes one of these.
const HUES = { blue: "oklch(0.7 0.19 255)", green: "oklch(0.79 0.21 148)", red: "oklch(0.67 0.23 27)" } as const;

// The glass bead material, shared by every control in this style.
//
// A host gets `gl` and a `data-tone`: one of the palette hues (blue, green, red) or
// white, plus <GlassLayers /> as its first children. Back to front:
//   face    the fill, a hairline edge in a deeper shade and a soft drop shadow
//   glass   light pooled at the bottom, a bright inner rim, shade under the top edge
//   gloss   a soft highlight across the top, like the curve of a glass dome
//   sink    the face pressed in
// Hover brightens the face a touch and press sinks it; nothing moves or tilts.
// Hue tones are derived from the palette colour with relative oklch, so adding one is
// a single line.

export type Tone = "blue" | "green" | "red" | "white";

export function GlassLayers() {
  return (
    <>
      <span className="gl-l gl-face" aria-hidden />
      <span className="gl-l gl-glass" aria-hidden />
      <span className="gl-l gl-gloss" aria-hidden />
      <span className="gl-l gl-sink" aria-hidden />
    </>
  );
}

/** Puts the material's CSS on the page. */
export function GlassStyles() {
  return <style>{GLASS_CSS}</style>;
}

type Hue = Exclude<Tone, "white">;

// How much darker than the palette colour each fill sits, so white type reads on it.
const DEPTH: Record<Hue, number> = { blue: 0.05, green: 0.1, red: 0.03 };

// Every shade is worked out here as plain oklch(), rather than with relative colour
// syntax in CSS, so the material renders the same back to Safari 15.4 and Firefox 113.
const parse = (c: string) => c.match(/[\d.]+/g)!.map(Number) as [number, number, number];
const clamp = (v: number, a: number, b: number) => Math.min(b, Math.max(a, v));

function tone(name: Hue) {
  const [L, C, H] = parse(HUES[name]);
  const d = DEPTH[name];
  const at = (dl: number, kc: number, dh: number, a?: number) =>
    `oklch(${clamp(L + dl, 0, 1).toFixed(3)} ${(C * kc).toFixed(3)} ${(H + dh).toFixed(1)}${a === undefined ? "" : ` / ${a}`})`;
  return `

:where(.gl[data-tone="${name}"]) {
  --gl-h: ${HUES[name]};
  --gl-ring: ${at(0, 1, 0, 0.5)};
  --gl-fill: radial-gradient(120% 105% at 50% 0%, ${at(0.03 - d, 0.95, 0)} 0%, ${at(-d, 1, 0)} 55%, ${at(-d - 0.07, 1.05, 0)} 100%);
  --gl-pool:
    radial-gradient(75% 48% at 55% 96%, ${at(0.17, 0.7, -14, 0.6)}, transparent 75%),
    radial-gradient(50% 30% at 30% 85%, ${at(0.2, 0.5, -14, 0.25)}, transparent 70%);
  --gl-inner:
    inset 0 1px 0.5px rgb(255 255 255 / 0.5),
    inset 0 0 0 1px ${at(-0.25, 1, 0, 0.3)},
    inset 0 0 0 1.75px ${at(0.2, 0.6, -14, 0.45)},
    inset 0 0 7px 1px ${at(0.16, 0.6, -14, 0.5)},
    inset 0 -3px 5px ${at(0.22, 0.5, -14, 0.55)},
    inset 0 4px 8px -3px ${at(-0.35, 1, 0, 0.35)};
  --gl-gloss: rgb(255 255 255 / 0.34);
  --gl-sink: inset 0 3px 8px ${at(-0.4, 1, 0, 0.45)};
  --gl-drop: light-dark(${at(-0.25, 1, 0, 0.4)}, rgb(0 0 0 / 0.7));
  --gl-edge: light-dark(${at(-0.22, 1, 0, 0.35)}, rgb(0 0 0 / 0.5));
  --gl-ink: #ffffff;
  --gl-ink-shadow: drop-shadow(0 1px 1px ${at(-0.38, 1, 0, 0.45)});
}`;
}

export const GLASS_CSS = `
@property --hv { syntax: "<number>"; inherits: true; initial-value: 0; }
@property --pr { syntax: "<number>"; inherits: true; initial-value: 0; }

/* Base and tone rules have zero specificity, so any component class can override them
   wherever its stylesheet lands. Several designs on one canvas each inject this sheet,
   and a plain .gl rule that loaded later used to beat a component's position: absolute. */
:where(.gl) {
  position: relative; isolation: isolate;
  border-radius: 999px;
  color: var(--gl-ink);
  transition: --hv 160ms ease-out, --pr 140ms ease-out;
  --gl-bevel: light-dark(rgb(255 255 255 / 0.95), rgb(255 255 255 / 0.06));
  --gl-contact: light-dark(rgb(0 0 0 / 0.06), rgb(0 0 0 / 0.45));
}
/* Every bead needs its own stacking context so the face (z-index -1) stays inside it,
   even after a ui-sdk part is reset with all: unset; nothing overrides this. */
.gl { isolation: isolate; }
:where(.gl) > .gl-l { position: absolute; inset: 0; border-radius: inherit; pointer-events: none; }

.gl-face {
  z-index: -1;
  background: var(--gl-fill);
  box-shadow:
    0 0 0 var(--gl-bevel-w, 0px) var(--gl-bevel),
    0 0 0 calc(var(--gl-bevel-w, 0px) + 0.75px) var(--gl-edge, transparent),
    0 calc(10px + var(--hv) * 2px - var(--pr) * 6px) calc(18px + var(--hv) * 4px - var(--pr) * 9px) -8px var(--gl-drop, transparent),
    0 calc(2px - var(--pr) * 1px) 3px var(--gl-contact);
}
.gl-glass { background: var(--gl-pool); box-shadow: var(--gl-inner); }
.gl-gloss {
  inset: var(--gl-gloss-inset, 1.5px 1.5px 46% 1.5px) !important;
  background: radial-gradient(62% 100% at 50% 0%, var(--gl-gloss, transparent), transparent);
  opacity: calc(0.75 + var(--hv) * 0.25 - var(--pr) * 0.5);
}
.gl-sink { box-shadow: var(--gl-sink); opacity: var(--pr); }
.gl-ink {
  position: relative;
  display: inline-flex; align-items: center; justify-content: center; gap: 8px;
  color: var(--gl-ink);
  filter: var(--gl-ink-shadow, none);
}

/* Palette hues. */
${tone("blue")}
${tone("green")}
${tone("red")}

:where(.gl[data-tone="white"]) {
  --gl-fill: radial-gradient(100% 100% at 50% 20%, light-dark(#fdfdfd, #383a40) 0%, light-dark(#f4f4f6, #2b2c31) 60%, light-dark(#e9e9ed, #222327) 100%);
  --gl-pool: radial-gradient(70% 55% at 50% 90%, light-dark(rgb(255 255 255 / 0.95), rgb(255 255 255 / 0.06)), transparent 70%);
  --gl-inner:
    inset 0 5px 8px -3px light-dark(rgb(0 0 0 / 0.07), rgb(0 0 0 / 0.4)),
    inset 0 -2px 2px light-dark(#ffffff, rgb(255 255 255 / 0.07)),
    inset 0 0 0 1px light-dark(rgb(255 255 255 / 0.9), rgb(255 255 255 / 0.06));
  --gl-gloss: light-dark(rgb(255 255 255 / 0.9), rgb(255 255 255 / 0.07));
  --gl-sink: inset 0 3px 7px light-dark(rgb(0 0 0 / 0.1), rgb(0 0 0 / 0.5));
  --gl-drop: light-dark(rgb(0 0 0 / 0.2), rgb(0 0 0 / 0.7));
  --gl-edge: light-dark(rgb(0 0 0 / 0.1), rgb(0 0 0 / 0.55));
  --gl-ink: light-dark(#2c2c30, #e4e4e7);
}

/* Flat glass inside a well (a slider fill, a switch track): no bevel, edge or drop. */
:where(.gl[data-flush]) { --gl-bevel-w: 0px; --gl-drop: transparent; --gl-contact: transparent; --gl-edge: transparent; --gl-gloss-inset: 1px 1px 50% 1px; }

/* A groove pressed into the surface, for tubes, tracks and switches. */
.gl-well {
  border-radius: 999px;
  background: light-dark(#e2e2e6, #2a2b2f);
  box-shadow:
    inset 0 1px 2px light-dark(rgb(0 0 0 / 0.12), rgb(0 0 0 / 0.5)),
    inset 0 0 0 0.5px light-dark(rgb(0 0 0 / 0.04), rgb(0 0 0 / 0.3)),
    0 1px 0 light-dark(rgb(255 255 255 / 0.9), rgb(255 255 255 / 0.04));
}
`;
