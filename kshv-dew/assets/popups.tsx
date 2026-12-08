import { Dialog, DialogBackdrop, DialogClose, DialogContent, DialogDescription, DialogTitle, DialogTrigger } from "@ui-sdk/react/dialog";
import { Field, FieldLabel } from "@ui-sdk/react/field";
import { Menu, MenuContent, MenuItem, MenuItemIcon, MenuSeparator, MenuTrigger } from "@ui-sdk/react/menu";
import { SegmentedControl, SegmentedControlIndicator, SegmentedControlItem } from "@ui-sdk/react/segmented-control";
import { Select, SelectContent, SelectItem, SelectItemIcon, SelectItemIndicator, SelectItemText, SelectTrigger, SelectValue, SelectValueIcon } from "@ui-sdk/react/select";
import { Tooltip, TooltipContent, TooltipShortcut, TooltipTrigger } from "@ui-sdk/react/tooltip";
import type { ComponentProps, ReactElement, ReactNode } from "react";
import { GlassLayers } from "./glass";
import { cx, FOCUS, SPRING, VARS, WELL, type Hue } from "./controls";

// Popups and choosers in the same glass. Popups sit in the top layer, where ui-sdk
// positions them inline, so they're never reset with `all: unset`; only the properties
// web.css sets on them are overridden.

const Chevron = () => (
  <svg className="hl-chevron" width="14" height="14" viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
    <path d="M4 5.5 7 8.5l3-3" />
  </svg>
);

const Check = () => (
  <svg width="14" height="14" viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
    <path d="M3.2 7.4 5.9 10l4.9-5.8" />
  </svg>
);

type Option = { value: string; label: string; icon?: ReactNode; hint?: string };

type GlassSelectProps = {
  /** A visible label above the trigger, or a string to name it without showing one. */
  label: ReactNode;
  hideLabel?: boolean;
  options: Option[];
  tone?: Hue;
  defaultValue?: string;
  value?: string | null;
  onValueChange?: (value: string | null) => void;
  placeholder?: string;
  name?: string;
  disabled?: boolean;
};

export function GlassSelect({ label, hideLabel, options, tone = "blue", ...props }: GlassSelectProps) {
  return (
    <Field className="hl-fieldset">
      <FieldLabel className={hideLabel ? "hl-sr" : "hl-label"}>{label}</FieldLabel>
      <Select {...props}>
        <SelectTrigger className="gl hl-trigger" data-tone="white">
          <GlassLayers />
          <span className="gl-ink hl-trigger-ink">
            <SelectValueIcon className="hl-value-icon" />
            <SelectValue className="hl-value" />
            <Chevron />
          </span>
        </SelectTrigger>
        <SelectContent className="hl-pop hl-list" data-tone={tone}>
          {options.map((o) => (
            <SelectItem key={o.value} value={o.value} label={o.label} className="gl hl-item" data-tone={tone}>
              <GlassLayers />
              <span className="gl-ink hl-item-ink">
                {o.icon && <SelectItemIcon className="hl-item-icon">{o.icon}</SelectItemIcon>}
                <SelectItemText>{o.label}</SelectItemText>
                {o.hint && <span className="hl-item-hint">{o.hint}</span>}
                <SelectItemIndicator className="hl-item-check">
                  <Check />
                </SelectItemIndicator>
              </span>
            </SelectItem>
          ))}
        </SelectContent>
      </Select>
    </Field>
  );
}

type Action = { value: string; label: string; icon?: ReactNode; shortcut?: string; danger?: boolean } | "separator";

type Trigger = ReactElement<Record<string, unknown>>;

type GlassMenuProps = ComponentProps<typeof Menu> & { trigger: Trigger; actions: Action[] };

export function GlassMenu({ trigger, actions, ...props }: GlassMenuProps) {
  return (
    <Menu {...props}>
      <MenuTrigger render={trigger} />
      <MenuContent className="hl-pop hl-list" sideOffset={8} align="end">
        {actions.map((a, i) =>
          a === "separator" ? (
            <MenuSeparator key={`sep-${i}`} className="hl-sep" />
          ) : (
            <MenuItem key={a.value} value={a.value} shortcut={a.shortcut} className="gl hl-item" data-tone={a.danger ? "red" : "blue"} data-danger={a.danger ? "" : undefined}>
              <GlassLayers />
              <span className="gl-ink hl-item-ink">
                {a.icon && <MenuItemIcon className="hl-item-icon">{a.icon}</MenuItemIcon>}
                <span>{a.label}</span>
              </span>
            </MenuItem>
          ),
        )}
      </MenuContent>
    </Menu>
  );
}

type GlassTooltipProps = Omit<ComponentProps<typeof Tooltip>, "children"> & { content: ReactNode; shortcut?: string; children: Trigger };

export function GlassTooltip({ content, shortcut, children, ...props }: GlassTooltipProps) {
  return (
    <Tooltip shortcut={shortcut} delay={350} {...props}>
      <TooltipTrigger render={children} />
      <TooltipContent className="gl hl-tip" data-tone="white" sideOffset={10}>
        <GlassLayers />
        <span className="hl-tip-ink">
          {content}
          {shortcut && <TooltipShortcut className="hl-tip-kbd" />}
        </span>
      </TooltipContent>
    </Tooltip>
  );
}

type GlassSegmentedProps = ComponentProps<typeof SegmentedControl> & { items: Option[]; fill?: boolean };

export function GlassSegmented({ items, fill, className, ...props }: GlassSegmentedProps) {
  return (
    <SegmentedControl className={cx("hl-seg", className)} data-fill={fill ? "" : undefined} {...props}>
      <SegmentedControlIndicator className="gl hl-seg-thumb" data-tone="white">
        <GlassLayers />
      </SegmentedControlIndicator>
      {items.map((o) => (
        <SegmentedControlItem key={o.value} value={o.value} className="hl-seg-item">
          {o.icon}
          {o.label}
        </SegmentedControlItem>
      ))}
    </SegmentedControl>
  );
}

type GlassDialogProps = Omit<ComponentProps<typeof Dialog>, "children"> & {
  trigger: Trigger;
  icon?: ReactNode;
  title: ReactNode;
  description?: ReactNode;
  children: ReactNode;
};

/** A white glass sheet over a softly blurred page, with a round close bead in the corner. */
export function GlassDialog({ trigger, icon, title, description, children, ...props }: GlassDialogProps) {
  return (
    <Dialog {...props}>
      <DialogTrigger render={trigger} />
      <DialogBackdrop className="hd-backdrop" />
      <DialogContent className="hd">
        <DialogClose className="gl hd-close" data-tone="white" aria-label="Close">
          <GlassLayers />
          <span className="gl-ink">
            <svg width="11" height="11" viewBox="0 0 10 10" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" aria-hidden>
              <path d="M2 2l6 6M8 2 2 8" />
            </svg>
          </span>
        </DialogClose>
        <header className="hd-head">
          {icon}
          <DialogTitle className="hd-title">{title}</DialogTitle>
          {description && <DialogDescription className="hd-desc">{description}</DialogDescription>}
        </header>
        {children}
      </DialogContent>
    </Dialog>
  );
}

export const POPUP_CSS = `
:where(.hl-fieldset, .hl-trigger, .hl-item, .hl-sep, .hl-seg, .hl-seg-item, .hl-seg-thumb, .hl-item-check, .hl-item-icon, .hl-value-icon, .hl-value, .hl-label, .hl-sr):where([data-slot]) { all: unset; }

.hl-fieldset { display: grid; gap: 8px; }
.hl-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.hl-fieldset > .hl-label { line-height: 18px; }

/* Select trigger: 40px, radius 12, like a md button. */
.hl-trigger {
  position: relative; isolation: isolate; display: flex; align-items: center; box-sizing: border-box;
  height: 40px; padding-inline: 12px 10px; border-radius: 12px; cursor: pointer;
  font-size: 14px; font-weight: 500; letter-spacing: -0.01em;
  transition: ${VARS};
}
.hl-trigger:hover { --hv: 1; }
.hl-trigger:active, .hl-trigger[data-open] { --pr: 0.6; }
.hl-trigger:focus-visible { ${FOCUS} }
.hl-trigger-ink { display: flex; width: 100%; gap: 8px; justify-content: flex-start; }
.hl-value { flex: 1; text-align: start; }
.hl-value[data-placeholder] { color: light-dark(#8a8a90, #8e8e94); }
.hl-value-icon { display: inline-flex; color: light-dark(#6e6e73, #a1a1a6); }
.hl-chevron { color: light-dark(#8a8a90, #8e8e94); transition: rotate 240ms ${SPRING}; }
[data-open] .hl-chevron { rotate: 180deg; }
.hl-trigger::after { content: none !important; }

/* Popups: a white glass sheet, radius 14, 5px around radius-9 items. */
.hl-pop {
  margin: 0; border: 0; color: light-dark(#1c1c1e, #f2f2f4);
  font-family: inherit; font-size: 14px; letter-spacing: -0.01em;
  transform-origin: var(--transform-origin);
  transition: opacity 150ms ease-out, scale 180ms ${SPRING};
}
.hl-pop[data-starting-style] { opacity: 0; scale: 0.96; }
.hl-pop[data-ending-style] { opacity: 0; transition-duration: 90ms; }
@media (prefers-reduced-motion: reduce) { .hl-pop[data-starting-style] { scale: 1; } }
.hl-list {
  min-width: max(var(--anchor-width, 0px), 200px); max-height: min(var(--available-height, 320px), 320px);
  padding: 5px; border-radius: 14px; overflow: auto; box-sizing: border-box;
  background: light-dark(rgb(255 255 255 / 0.97), rgb(36 37 41 / 0.97));
  -webkit-backdrop-filter: blur(16px) saturate(1.6);
  backdrop-filter: blur(16px) saturate(1.6);
  box-shadow:
    inset 0 1px 0 light-dark(#ffffff, rgb(255 255 255 / 0.06)),
    inset 0 0 0 0.5px light-dark(rgb(255 255 255 / 0.8), rgb(255 255 255 / 0.05)),
    0 0 0 0.5px light-dark(rgb(0 0 0 / 0.1), rgb(0 0 0 / 0.6)),
    0 2px 4px light-dark(rgb(0 0 0 / 0.04), rgb(0 0 0 / 0.3)),
    0 16px 36px -10px light-dark(rgb(0 0 0 / 0.22), rgb(0 0 0 / 0.7));
}

/* Items: the highlight is a hue bead under the pointer or the keyboard. */
.hl-item {
  position: relative; isolation: isolate; display: flex; align-items: center; box-sizing: border-box;
  min-height: 34px; padding-inline: 9px 8px; border-radius: 9px; cursor: default; outline: none;
  color: light-dark(#1c1c1e, #f2f2f4);
  --gl-edge: transparent; --gl-drop: transparent; --gl-contact: transparent;
  --gl-gloss-inset: 1px 6px 55% 6px;
}
.hl-item > .gl-l { opacity: 0; transition: opacity 90ms ease-out; }
.hl-item[data-highlighted] > .gl-l { opacity: 1; }
.hl-item-ink { display: flex; width: 100%; gap: 9px; justify-content: flex-start; color: inherit; filter: none; }
.hl-item[data-highlighted] .hl-item-ink { color: #fff; filter: var(--gl-ink-shadow); }
.hl-item[data-danger]:not([data-highlighted]) .hl-item-ink { color: light-dark(oklch(0.56 0.2 27), oklch(0.72 0.18 27)); }
.hl-item-icon { display: inline-flex; color: light-dark(#6e6e73, #a1a1a6); }
.hl-item[data-danger] .hl-item-icon { color: inherit; }
.hl-item[data-highlighted] .hl-item-icon, .hl-item[data-highlighted] .hl-item-hint { color: rgb(255 255 255 / 0.8); }
.hl-item-hint { margin-inline-start: auto; font-size: 12.5px; color: light-dark(#8a8a90, #8e8e94); }
.hl-item-check { display: inline-flex; margin-inline-start: auto; color: var(--gl-h); }
.hl-item-hint + .hl-item-check { margin-inline-start: 6px; }
.hl-item[data-highlighted] .hl-item-check { color: #fff; }
.hl-item [data-slot="menu-shortcut"] { margin-inline-start: auto; padding-inline-start: 16px; font-size: 12.5px; letter-spacing: 0.04em; color: light-dark(#8a8a90, #8e8e94); }
.hl-item[data-highlighted] [data-slot="menu-shortcut"] { color: rgb(255 255 255 / 0.75); }
.hl-sep { display: block; height: 1px; margin: 5px 9px; background: light-dark(rgb(0 0 0 / 0.07), rgb(255 255 255 / 0.07)); }

/* Segmented control: a 36px well with radius 12; the white bead slides inside at radius 9. */
.hl-seg {
  position: relative; display: inline-flex; padding: 3px; border-radius: 12px; box-sizing: border-box;
  ${WELL}
}
.hl-seg-thumb {
  position: absolute; display: block; border-radius: 9px;
  top: var(--segmented-control-indicator-top); left: var(--segmented-control-indicator-left);
  width: var(--segmented-control-indicator-width); height: var(--segmented-control-indicator-height);
  --gl-drop: light-dark(rgb(0 0 0 / 0.16), rgb(0 0 0 / 0.7));
  transition: left 380ms ${SPRING}, width 380ms ${SPRING};
}
.hl-seg-item {
  position: relative; z-index: 1; display: inline-flex; align-items: center; gap: 6px;
  height: 30px; padding-inline: 12px; border-radius: 9px; cursor: pointer;
  font-size: 13.5px; font-weight: 500; letter-spacing: -0.01em;
  color: light-dark(#7c7c82, #8e8e94);
  transition: color 160ms ease-out;
}
.hl-seg[data-fill] { display: flex; }
.hl-seg[data-fill] > .hl-seg-item { flex: 1; justify-content: center; padding-inline: 8px; }
.hl-seg-item:hover { color: light-dark(#3a3a3f, #c4c4c9); }
.hl-seg-item[data-checked] { color: light-dark(#1c1c1e, #f2f2f4); }
.hl-seg-item:focus-visible { ${FOCUS} outline-offset: 1px; }

/* Tooltip: the same white glass, as a pill. It grows in from the trigger and closes at
   once. ui-sdk waits for an exit transition before unmounting, and the canvas pauses
   transitions when the pointer leaves a design, so an exit fade could freeze mid-way.
   Closing at once also stops two tips overlapping as one hands over to the next. */
.hl-tip {
  margin: 0; padding: 0; border: 0; overflow: visible; background: none; border-radius: 999px;
  font-family: inherit; font-size: 13px; font-weight: 500; letter-spacing: -0.01em;
  --gl-drop: light-dark(rgb(0 0 0 / 0.16), rgb(0 0 0 / 0.7));
  --gl-gloss-inset: 1px 10px 50% 10px;
  transform-origin: var(--transform-origin);
  transition: opacity 120ms ease-out, scale 200ms ${SPRING};
}
.hl-tip[data-starting-style] { opacity: 0; scale: 0.94; }
.hl-tip:is([data-ending-style], [data-instant]) { transition: none; }
.hl-tip[data-ending-style] { opacity: 0; }
@media (prefers-reduced-motion: reduce) { .hl-tip[data-starting-style] { scale: 1; } }
.hl-tip-ink {
  position: relative; display: flex; align-items: center; gap: 8px;
  height: 30px; padding-inline: 12px; white-space: nowrap;
  color: light-dark(#2c2c30, #e4e4e7);
}
.hl-tip-kbd {
  all: unset; display: inline-flex; align-items: center; height: 18px; padding-inline: 6px; margin-inline-end: -6px; border-radius: 999px;
  font-size: 11.5px; letter-spacing: 0.04em; color: light-dark(#8a8a90, #8e8e94);
  background: light-dark(rgb(0 0 0 / 0.05), rgb(255 255 255 / 0.07));
}

/* Dialog: radius 24, 22px in. It rises 12px and settles; it leaves in 140ms. */
:where(.hd-backdrop, .hd-close, .hd-title, .hd-desc):where([data-slot]) { all: unset; }
.hd-backdrop {
  position: fixed; inset: 0;
  background: light-dark(rgb(246 246 248 / 0.6), rgb(0 0 0 / 0.55));
  -webkit-backdrop-filter: blur(6px) saturate(1.2); backdrop-filter: blur(6px) saturate(1.2);
  transition: opacity 220ms ease-out;
}
.hd-backdrop:is([data-starting-style], [data-ending-style]) { opacity: 0; }
.hd-backdrop[data-ending-style] { transition-duration: 140ms; }
.hd {
  box-sizing: border-box; width: min(420px, calc(100vw - 32px)); max-height: calc(100vh - 48px); overflow: auto;
  margin: auto; padding: 22px; border: 0; border-radius: 24px;
  display: grid; gap: 18px;
  font-family: inherit; color: light-dark(#1c1c1e, #f2f2f4);
  background: light-dark(#ffffff, #1b1c1f);
  box-shadow:
    inset 0 1px 0 light-dark(#ffffff, rgb(255 255 255 / 0.06)),
    0 0 0 0.5px light-dark(rgb(0 0 0 / 0.08), rgb(255 255 255 / 0.08)),
    0 2px 6px light-dark(rgb(0 0 0 / 0.05), rgb(0 0 0 / 0.4)),
    0 32px 80px -24px light-dark(rgb(0 0 0 / 0.32), rgb(0 0 0 / 0.85));
  transition: opacity 200ms ease-out, translate 320ms ${SPRING}, scale 320ms ${SPRING};
}
.hd::backdrop { background: transparent; }
.hd:is([data-starting-style], [data-ending-style]) { opacity: 0; translate: 0 12px; scale: 0.97; }
.hd[data-ending-style] { transition-duration: 140ms; }
@media (prefers-reduced-motion: reduce) { .hd:is([data-starting-style], [data-ending-style]) { translate: none; scale: 1; } }
.hd-close {
  position: absolute; top: 16px; right: 16px; display: grid; place-items: center; width: 28px; height: 28px; border-radius: 999px; cursor: pointer;
  --gl-drop: light-dark(rgb(0 0 0 / 0.12), rgb(0 0 0 / 0.6));
}
.hd-close .gl-ink { color: light-dark(#6e6e73, #a1a1a6); filter: none; }
.hd-close:hover { --hv: 1; }
.hd-close:active { --pr: 1; }
.hd-close:focus-visible { ${FOCUS} }
.hd-head { display: grid; justify-items: start; gap: 4px; }
.hd-head > .hb-icon { margin-bottom: 10px; }
.hd-title { display: block; font-size: 19px; font-weight: 600; letter-spacing: -0.02em; }
.hd-desc { display: block; font-size: 13.5px; line-height: 20px; color: light-dark(#8a8a90, #8e8e94); padding-right: 24px; }
`;
