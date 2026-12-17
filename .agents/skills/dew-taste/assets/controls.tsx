import { Button } from "@ui-sdk/react/button";
import { Checkbox, CheckboxIndicator } from "@ui-sdk/react/checkbox";
import { Radio, RadioGroup, RadioIndicator } from "@ui-sdk/react/radio";
import { Slider, SliderControl, SliderIndicator, SliderThumb, SliderTrack } from "@ui-sdk/react/slider";
import { Switch, SwitchThumb } from "@ui-sdk/react/switch";
import { useState, type ComponentProps, type ReactNode } from "react";
import { Flow } from "./flow";
import { GlassLayers, type Tone } from "./glass";

// Glass controls on ui-sdk: it owns keyboard, focus, forms and ARIA; these parts only
// dress it. Every prop a ui-sdk part takes passes straight through.

export type Hue = Exclude<Tone, "white">;
type Size = "sm" | "md" | "lg";
type Shape = "rounded" | "pill" | "circle";

export const cx = (...c: unknown[]) => c.filter((x) => typeof x === "string" && x).join(" ");

type GlassButtonProps = ComponentProps<typeof Button> & {
  tone?: Tone;
  size?: Size;
  shape?: Shape;
  /** Square, for an icon alone. Give it an aria-label. */
  icon?: boolean;
};

export function GlassButton({ tone = "blue", size = "md", shape = "rounded", icon, className, children, ...props }: GlassButtonProps) {
  return (
    <Button data-tone={tone} data-size={size} data-shape={shape} data-icon={icon || shape === "circle" ? "" : undefined} className={cx("gl hl", className)} {...props}>
      <GlassLayers />
      <span className="gl-ink">{children as ReactNode}</span>
    </Button>
  );
}

/** A key hint that sits inside a button or a field. */
export function Kbd({ children }: { children: ReactNode }) {
  return <kbd className="hl-kbd">{children}</kbd>;
}

export function Spinner() {
  return (
    <svg className="hl-spinner" width="16" height="16" viewBox="0 0 16 16" fill="none" aria-hidden data-show="pending">
      <circle cx="8" cy="8" r="6" stroke="currentColor" strokeOpacity="0.3" strokeWidth="2" />
      <path d="M14 8a6 6 0 0 0-6-6" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
    </svg>
  );
}

function FieldText({ label, description }: { label: ReactNode; description?: ReactNode }) {
  return (
    <span className="hl-text">
      <span className="hl-label">{label}</span>
      {description && <span className="hl-desc">{description}</span>}
    </span>
  );
}

type GlassSwitchProps = ComponentProps<typeof Switch> & { tone?: Hue; label: ReactNode; description?: ReactNode };

export function GlassSwitch({ tone = "green", label, description, className, ...props }: GlassSwitchProps) {
  return (
    <label className="hl-field">
      <Switch className={cx("hl-switch", className)} {...props}>
        <span className="gl hl-switch-fill" data-tone={tone} data-flush aria-hidden>
          <GlassLayers />
        </span>
        <SwitchThumb className="gl hl-knob" data-tone="white">
          <GlassLayers />
        </SwitchThumb>
      </Switch>
      <FieldText label={label} description={description} />
    </label>
  );
}

type GlassSliderProps = Omit<ComponentProps<typeof Slider>, "value" | "defaultValue"> & {
  tone?: Hue;
  label: string;
  defaultValue?: number;
  /** Shown after the number in the value bubble, like "%". */
  unit?: string;
};

export function GlassSlider({ tone = "blue", label, defaultValue = 50, unit = "", className, onValueChange, ...props }: GlassSliderProps) {
  const [value, setValue] = useState(defaultValue);

  return (
    <Slider
      className={cx("hl-slider", className)}
      value={value}
      onValueChange={(v, d) => {
        setValue(v as number);
        onValueChange?.(v, d);
      }}
      {...props}
    >
      <SliderControl className="hl-control">
        <SliderTrack className="hl-track">
          <SliderIndicator className="gl hl-track-fill" data-tone={tone} data-flush>
            <GlassLayers />
          </SliderIndicator>
          <SliderThumb className="gl hl-thumb" data-tone="white" aria-label={label}>
            <GlassLayers />
            <span className="gl hl-thumb-pip" data-tone={tone} data-flush aria-hidden>
              <GlassLayers />
            </span>
            <span className="gl hl-bubble" data-tone="white" aria-hidden>
              <GlassLayers />
              <Flow className="hl-bubble-ink" value={value} format={(n) => `${n}${unit}`} />
            </span>
          </SliderThumb>
        </SliderTrack>
      </SliderControl>
    </Slider>
  );
}

type GlassCheckboxProps = ComponentProps<typeof Checkbox> & { tone?: Hue; label: ReactNode; description?: ReactNode };

export function GlassCheckbox({ tone = "blue", label, description, className, ...props }: GlassCheckboxProps) {
  return (
    <label className="hl-field">
      <Checkbox className={cx("gl hl-box", className)} data-tone="white" {...props}>
        <GlassLayers />
        <CheckboxIndicator keepMounted className="gl hl-box-fill" data-tone={tone} data-flush>
          <GlassLayers />
          <span className="gl-ink">
            <svg width="13" height="13" viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
              <path className="hl-check" d="M3.2 7.4 5.9 10l4.9-5.8" />
            </svg>
          </span>
        </CheckboxIndicator>
      </Checkbox>
      <FieldText label={label} description={description} />
    </label>
  );
}

type GlassRadioGroupProps = ComponentProps<typeof RadioGroup> & {
  tone?: Hue;
  items: { value: string; label: ReactNode; description?: ReactNode }[];
};

export function GlassRadioGroup({ tone = "blue", items, className, ...props }: GlassRadioGroupProps) {
  return (
    <RadioGroup className={cx("hl-radios", className)} {...props}>
      {items.map((item) => (
        <label key={item.value} className="hl-field">
          <Radio value={item.value} className="gl hl-dot" data-tone="white">
            <GlassLayers />
            <RadioIndicator keepMounted className="gl hl-dot-fill" data-tone={tone} data-flush>
              <GlassLayers />
              <span className="gl hl-pip" data-tone="white">
                <GlassLayers />
              </span>
            </RadioIndicator>
          </Radio>
          <FieldText label={item.label} description={item.description} />
        </label>
      ))}
    </RadioGroup>
  );
}

export const SPRING = "cubic-bezier(0.32, 0.72, 0.2, 1)";
export const FOCUS = "outline: 2px solid var(--hl-ring, light-dark(rgb(0 0 0 / 0.22), rgb(255 255 255 / 0.32))); outline-offset: 3px;";
export const VARS = "--hv 160ms ease-out, --pr 140ms ease-out";
export const WELL = `
  background: light-dark(#e6e6ea, #26272b);
  box-shadow:
    inset 0 1px 2px light-dark(rgb(0 0 0 / 0.11), rgb(0 0 0 / 0.5)),
    inset 0 0 0 0.5px light-dark(rgb(0 0 0 / 0.05), rgb(0 0 0 / 0.35)),
    0 1px 0 light-dark(rgb(255 255 255 / 0.9), rgb(255 255 255 / 0.04));`;

// web.css styles these slots in the components layer. These rules are unlayered, and the
// `:where` reset has no specificity, so it clears web.css without beating the rules below.
export const HALO_CSS = `
:where(.hl, .hl-switch, .hl-knob, .hl-slider, .hl-control, .hl-track, .hl-track-fill, .hl-thumb, .hl-box, .hl-box-fill, .hl-dot, .hl-dot-fill, .hl-radios):where([data-slot]) { all: unset; }

/* Buttons: radius is about a third of the height. Icons alone sit in squares. */
.hl {
  position: relative; isolation: isolate; box-sizing: border-box;
  display: inline-grid; place-items: center;
  font-family: inherit; font-weight: 500; letter-spacing: -0.01em; white-space: nowrap;
  cursor: pointer; user-select: none; -webkit-tap-highlight-color: transparent;
  scale: calc(1 - var(--pr) * 0.03);
  transition: scale 140ms ease-out, opacity 160ms ease-out, ${VARS};
}
.hl[data-size="sm"] { height: 32px; padding-inline: 11px 12px; font-size: 13px; border-radius: 10px; }
.hl[data-size="md"] { height: 40px; padding-inline: 14px 16px; font-size: 14px; border-radius: 12px; }
.hl[data-size="lg"] { height: 48px; padding-inline: 18px 20px; font-size: 15px; border-radius: 14px; }
.hl[data-icon] { padding: 0; aspect-ratio: 1; border-radius: 999px; }
.hl:is([data-shape="pill"], [data-shape="circle"]) { border-radius: 999px; }
.hl[data-size="sm"] .gl-ink { gap: 6px; }
.gl[data-tone]:not([data-tone="white"]) { --hl-ring: var(--gl-ring); }
.hl:hover { --hv: 1; }
.hl:active { --pr: 1; }
.hl:focus-visible { ${FOCUS} }
.hl:disabled { cursor: default; opacity: 0.45; --hv: 0; --pr: 0; }
.hl[data-pending] { cursor: progress; --hv: 0; }
.hl:not([data-pending]) [data-show="pending"], .hl[data-pending] [data-show="idle"] { display: none; }
.hl-spinner { animation: hl-spin 800ms linear infinite; }
@keyframes hl-spin { to { rotate: 360deg; } }

.hl-kbd {
  display: inline-flex; align-items: center; height: 20px; padding-inline: 6px; margin-inline-start: 4px;
  border-radius: 6px; font: inherit; font-size: 12px; font-weight: 500; letter-spacing: 0.02em;
  background: rgb(255 255 255 / 0.18); box-shadow: inset 0 0 0 0.5px rgb(255 255 255 / 0.25);
  filter: none;
}
.gl[data-tone="white"] .hl-kbd, .hl-input .hl-kbd {
  color: light-dark(#6e6e73, #a1a1a6);
  background: light-dark(rgb(0 0 0 / 0.05), rgb(255 255 255 / 0.07));
  box-shadow: inset 0 0 0 0.5px light-dark(rgb(0 0 0 / 0.08), rgb(255 255 255 / 0.08));
}

/* A control beside its label and description; the whole row is the hit area. */
.hl-field { display: inline-flex; align-items: flex-start; gap: 12px; cursor: pointer; -webkit-tap-highlight-color: transparent; }
.hl-field:hover { --hv: 1; }
.hl-field:active { --pr: 1; }
.hl-text { display: grid; gap: 2px; }
.hl-label { white-space: nowrap; font-size: 14px; font-weight: 500; letter-spacing: -0.01em; line-height: 22px; color: light-dark(#1c1c1e, #f2f2f4); }
.hl-desc { font-size: 13px; line-height: 18px; color: light-dark(#8a8a90, #8e8e94); white-space: nowrap; }

/* Switch: a 48 × 28 pill well; the 22px bead keeps 3px around it. Pressing stretches it. */
.hl-switch {
  position: relative; display: block; flex: none; width: 48px; height: 28px; margin-top: -3px; border-radius: 999px; cursor: pointer;
  ${WELL}
}
.hl-switch:focus-visible { ${FOCUS} }
.hl-switch-fill {
  position: absolute; inset: 0; display: block; border-radius: inherit;
  clip-path: inset(0 100% 0 0 round 999px);
  transition: clip-path 420ms ${SPRING}, ${VARS};
}
.hl-switch[data-checked] .hl-switch-fill { clip-path: inset(0 0 0 0 round 999px); }
.hl-knob {
  position: absolute; top: 3px; left: 3px; display: block; border-radius: 999px;
  width: calc(22px + var(--pr) * 5px); height: 22px;
  transition: translate 420ms ${SPRING}, ${VARS};
}
.hl-knob[data-checked] { translate: calc(20px - var(--pr) * 5px) 0; }

/* Slider: an 8px pill well, a 24px bead with a coloured pip. Hovering or dragging lifts
   a small glass bubble with the value out of the thumb. */
.hl-slider { display: block; width: 100%; }
.hl-control { position: relative; display: flex; align-items: center; height: 32px; cursor: pointer; touch-action: none; }
.hl-control:hover { --hv: 1; }
.hl-track { position: relative; display: block; flex: 1; height: 8px; margin-inline: 12px; }
.hl-track::before { content: ""; position: absolute; inset: 0 -12px; border-radius: 999px; ${WELL} }
.hl-track-fill { position: absolute; top: 0; bottom: 0; display: block; border-radius: 999px; margin-inline-start: -12px; padding-inline-start: 12px; }
.hl-thumb {
  position: absolute; display: grid; place-items: center; border-radius: 999px;
  width: 24px; height: 24px; cursor: grab;
  --gl-edge: light-dark(rgb(0 0 0 / 0.16), rgb(0 0 0 / 0.6));
  --gl-drop: light-dark(rgb(0 0 0 / 0.3), rgb(0 0 0 / 0.8));
  --gl-contact: light-dark(rgb(0 0 0 / 0.14), rgb(0 0 0 / 0.5));
  scale: calc(1 + var(--pr) * 0.08);
  transition: scale 160ms ease-out, ${VARS};
}
.hl-thumb[data-dragging] { --pr: 1; cursor: grabbing; }
.hl-thumb:has(:focus-visible) { ${FOCUS} }
.hl-thumb-pip {
  position: relative; display: block; width: 8px; height: 8px; border-radius: 999px; --gl-gloss-inset: 1px 1px 50% 1px;
  scale: calc(1 + var(--hv) * 0.15); transition: scale 200ms ${SPRING}, ${VARS};
}
.hl-bubble {
  position: absolute !important; bottom: calc(100% + 10px); left: 50%; translate: -50% 4px;
  display: grid; place-items: center; min-width: 40px; height: 26px; padding-inline: 9px; box-sizing: border-box;
  border-radius: 999px; pointer-events: none;
  --pr: 0; --gl-drop: light-dark(rgb(0 0 0 / 0.16), rgb(0 0 0 / 0.7)); --gl-gloss-inset: 1px 8px 50% 8px;
  opacity: 0; scale: 0.9; transform-origin: 50% 100%;
  transition: opacity 140ms ease-out, scale 220ms ${SPRING}, translate 220ms ${SPRING};
}
.hl-bubble-ink { position: relative; font-size: 12px; font-weight: 600; font-variant-numeric: tabular-nums; color: light-dark(#2c2c30, #e4e4e7); }
.hl-control:hover .hl-bubble, .hl-thumb:is([data-dragging], :has(:focus-visible)) .hl-bubble { opacity: 1; scale: 1; translate: -50% 0; }

/* Checkbox 20px with radius 6, radio 20px round. The fill is a bead of its own, clipped by a growing circle. */
.hl-box, .hl-dot {
  position: relative; display: block; flex: none; width: 20px; height: 20px; margin-top: 1px; cursor: pointer;
  --gl-drop: light-dark(rgb(0 0 0 / 0.16), rgb(0 0 0 / 0.7));
}
.hl-box { border-radius: 6px; }
.hl-dot { border-radius: 999px; }
.hl-box:focus-visible, .hl-dot:focus-visible { ${FOCUS} }
.hl-field:hover :is(.hl-box, .hl-dot):not([data-checked]) { --gl-edge: light-dark(rgb(0 0 0 / 0.2), rgb(0 0 0 / 0.7)); }
.hl-box-fill, .hl-dot-fill {
  position: absolute; inset: 0; display: grid; place-items: center; border-radius: inherit;
  --gl-gloss-inset: 1px 3px 52% 3px;
  clip-path: circle(0% at 50% 50%);
  transition: clip-path 360ms ${SPRING}, ${VARS};
}
.hl-box-fill[data-checked], .hl-dot-fill[data-checked] { clip-path: circle(75% at 50% 50%); }
.hl-check { stroke-dasharray: 14; stroke-dashoffset: 14; transition: stroke-dashoffset 260ms ease-out 120ms; }
[data-checked] .hl-check { stroke-dashoffset: 0; }

/* In a column mixed with switches, small controls take the switch's width so labels line up. */
.hl-align .hl-field > :is(.hl-box, .hl-dot) { margin-inline-end: 28px; }

.hl-radios { display: grid; gap: 14px; }
.hl-pip {
  display: block; width: 8px; height: 8px;
  --gl-edge: transparent; --gl-gloss-inset: 1px 1px 50% 1px;
  scale: 0.3; opacity: 0;
  transition: scale 360ms ${SPRING} 80ms, opacity 200ms ease-out 80ms;
}
.gl.hl-pip[data-tone] {
  --gl-fill: radial-gradient(100% 100% at 50% 20%, #ffffff, #e9eef6);
  --gl-pool: none;
  --gl-inner: inset 0 -1px 1px #ffffff, inset 0 2px 3px -1px rgb(0 0 0 / 0.18);
  --gl-drop: rgb(0 0 0 / 0.45);
  --gl-contact: rgb(0 0 0 / 0.2);
}
[data-checked] > .hl-pip { scale: 1; opacity: 1; }
`;
