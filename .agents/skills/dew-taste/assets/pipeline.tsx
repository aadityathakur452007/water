import type { ReactNode } from "react";
import { GlassLayers, type Tone } from "./glass";
import { SPRING, WELL } from "./controls";

// A row of white glass beads joined by a tube. Liquid glass pours along the tube from
// bead to bead: each bead fills from the side the tube enters, works while its ring
// turns, then settles with a check. Driven entirely by `at` (how many beads are full)
// and `working`, so any process (a deploy, an upload, an onboarding) can run it.

export type Stage = { id: string; label: string; icon: ReactNode; detail?: ReactNode };

export function Pipeline({ stages, at, working, tone = "blue", complete }: { stages: Stage[]; at: number; working: boolean; tone?: Tone; complete?: boolean }) {
  const span = stages.length - 1;
  // The liquid reaches a bead's centre once that bead has started filling.
  const reach = Math.max(0, Math.min(span, at - 1));
  return (
    <ol className="pl" data-complete={complete ? "" : undefined} style={{ ["--pl-n" as string]: stages.length }}>
      <span className="pl-tube" aria-hidden>
        <span className="gl pl-fill" data-tone={tone} data-flush style={{ width: `${(reach / span) * 100}%` }}>
          <GlassLayers />
        </span>
        <span className="pl-glint" />
      </span>
      {stages.map((s, i) => {
        const state = i < at - 1 ? "done" : i === at - 1 ? (working ? "work" : "done") : "wait";
        return (
          <li key={s.id} className="pl-stage" data-state={state}>
            <span className="gl pl-bead" data-tone="white">
              <GlassLayers />
              <span className="gl pl-bead-fill" data-tone={tone} data-flush>
                <GlassLayers />
              </span>
              <svg className="pl-ring" viewBox="0 0 52 52" aria-hidden>
                <circle cx="26" cy="26" r="24" />
              </svg>
              <span className="pl-glyph" data-show={state === "done" ? "check" : "icon"}>
                <span className="pl-icon">{s.icon}</span>
                <svg className="pl-check" width="18" height="18" viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
                  <path d="M3.2 7.4 5.9 10l4.9-5.8" />
                </svg>
              </span>
            </span>
            <span className="pl-label">{s.label}</span>
            <span className="pl-detail">{s.detail}</span>
            <span className="sr-only">{state === "done" ? "complete" : state === "work" ? "in progress" : "waiting"}</span>
          </li>
        );
      })}
    </ol>
  );
}

const POUR = 620;

export const PIPELINE_CSS = `
.pl { position: relative; display: grid; grid-template-columns: repeat(var(--pl-n), 1fr); margin: 0; padding: 0; list-style: none; }
/* The tube runs from the first bead's centre to the last's. */
.pl-tube {
  position: absolute; top: 21px; height: 10px; border-radius: 999px;
  left: calc(50% / var(--pl-n)); right: calc(50% / var(--pl-n));
  ${WELL}
}
.pl-fill {
  position: absolute; inset-block: 0; left: 0; display: block; border-radius: 999px;
  --gl-gloss-inset: 1px 4px 50% 4px;
  transition: width ${POUR}ms cubic-bezier(0.45, 0, 0.25, 1);
}
.pl-stage { position: relative; display: grid; justify-items: center; gap: 2px; text-align: center; }
.pl-bead {
  position: relative; display: grid; place-items: center; width: 52px; height: 52px; margin-bottom: 8px;
  --gl-drop: light-dark(rgb(0 0 0 / 0.16), rgb(0 0 0 / 0.7));
  --gl-gloss-inset: 1.5px 8px 50% 8px;
}
/* Liquid enters from the left, where the tube meets the bead. */
.pl-bead-fill {
  position: absolute !important; inset: 0; border-radius: inherit;
  --gl-edge: transparent; --gl-drop: transparent; --gl-contact: transparent; --gl-gloss-inset: 1.5px 8px 50% 8px;
  clip-path: circle(0% at 0% 50%);
  transition: clip-path 520ms ${SPRING};
}
.pl-stage:is([data-state="work"], [data-state="done"]) .pl-bead-fill { clip-path: circle(120% at 0% 50%); transition-delay: ${POUR - 160}ms; }
.pl-stage[data-state="done"] .pl-bead-fill { transition-delay: 0ms; }
.pl-ring {
  position: absolute; inset: -5px; width: calc(100% + 10px); height: calc(100% + 10px); pointer-events: none;
  fill: none; stroke: light-dark(oklch(0.7 0.19 255 / 0.55), oklch(0.72 0.17 255 / 0.6)); stroke-width: 2; stroke-linecap: round;
  stroke-dasharray: 38 113; opacity: 0; transition: opacity 200ms ease-out;
}
.pl-stage[data-state="work"] .pl-ring { opacity: 1; animation: pl-spin 900ms linear infinite; transition-delay: ${POUR}ms; }
@keyframes pl-spin { to { rotate: 360deg; } }
.pl-glyph { position: relative; display: grid; place-items: center; }
.pl-glyph > * { grid-area: 1 / 1; transition: opacity 200ms ease-out, scale 320ms ${SPRING}; }
.pl-icon { display: inline-flex; color: light-dark(#8a8a90, #8e8e94); transition: color 200ms ease-out ${POUR - 100}ms, opacity 200ms ease-out, scale 320ms ${SPRING}; }
.pl-stage[data-state="work"] .pl-icon { color: #fff; filter: drop-shadow(0 1px 1px rgb(0 40 120 / 0.4)); }
.pl-check { color: #fff; opacity: 0; scale: 0.5; filter: drop-shadow(0 1px 1px rgb(0 40 120 / 0.4)); }
.pl-glyph[data-show="check"] .pl-icon { opacity: 0; scale: 0.6; }
.pl-glyph[data-show="check"] .pl-check { opacity: 1; scale: 1; }
.pl-label { font-size: 13.5px; font-weight: 600; letter-spacing: -0.01em; color: light-dark(#8a8a90, #8e8e94); transition: color 200ms ease-out; }
.pl-stage:not([data-state="wait"]) .pl-label { color: light-dark(#1c1c1e, #f2f2f4); }
.pl-detail { min-height: 18px; font-size: 12.5px; font-variant-numeric: tabular-nums; color: light-dark(#9a9aa0, #76767c); }
/* Once everything is through, one glint of light runs the length of the tube. */
.pl-glint { position: absolute; inset: 0; border-radius: inherit; overflow: hidden; pointer-events: none; }
.pl-glint::after {
  content: ""; position: absolute; inset-block: 0; left: 0; width: 30%;
  background: linear-gradient(90deg, transparent, rgb(255 255 255 / 0.85), transparent);
  translate: -110% 0; opacity: 0;
}
.pl[data-complete] .pl-glint::after { animation: pl-glint 1100ms cubic-bezier(0.4, 0, 0.2, 1) 250ms 1 both; }
@keyframes pl-glint { 0% { translate: -110% 0; opacity: 1; } 100% { translate: 380% 0; opacity: 1; } }
@media (prefers-reduced-motion: reduce) { .pl[data-complete] .pl-glint::after { animation: none; } }
@media (prefers-reduced-motion: reduce) { .pl-stage[data-state="work"] .pl-ring { animation-duration: 2400ms; } }
`;
