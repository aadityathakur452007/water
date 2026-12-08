import { Avatar, AvatarFallback, AvatarImage } from "@ui-sdk/react/avatar";
import { Progress, ProgressIndicator, ProgressLabel, ProgressTrack, ProgressValue } from "@ui-sdk/react/progress";
import { Separator } from "@ui-sdk/react/separator";
import { useLayoutEffect, useRef, useState, type ComponentProps, type ReactNode } from "react";
import { GlassLayers, type Tone } from "./glass";
import { cx, FOCUS, SPRING, WELL, type Hue } from "./controls";

// Layout pieces in the glass taste: surfaces hold the beads, they never compete with them.
// A card is a quiet white sheet; colour only ever arrives as a bead (an icon, a badge,
// the active row), so a screen full of cards still reads calm.

/* Card */

export function Card({ className, ...props }: ComponentProps<"section">) {
  return <section className={cx("hc-card", className)} {...props} />;
}

export function CardHeader({ icon, title, description, action }: { icon?: ReactNode; title: ReactNode; description?: ReactNode; action?: ReactNode }) {
  return (
    <header className="hc-head">
      {icon}
      <div className="hc-head-text">
        <h3 className="hc-title">{title}</h3>
        {description && <p className="hc-desc">{description}</p>}
      </div>
      {action && <div className="hc-action">{action}</div>}
    </header>
  );
}

export function CardFooter({ className, ...props }: ComponentProps<"footer">) {
  return <footer className={cx("hc-foot", className)} {...props} />;
}

export function Rule() {
  return <Separator className="hc-rule" />;
}

/* Beads that carry colour: an icon in glass, a badge, an avatar. */

export function IconBead({ tone = "blue", size = 32, children }: { tone?: Tone; size?: number; children: ReactNode }) {
  return (
    <span className="gl hb-icon" data-tone={tone} style={{ width: size, height: size }} aria-hidden>
      <GlassLayers />
      <span className="gl-ink">{children}</span>
    </span>
  );
}

/** A small glass pill. Without a tone it's a white bead for neutral facts (a count, a hash). */
export function Badge({ tone = "white", mono, children }: { tone?: Tone; mono?: boolean; children: ReactNode }) {
  return (
    <span className={cx("gl hb-badge", mono && "hb-mono")} data-tone={tone}>
      <GlassLayers />
      <span className="gl-ink">{children}</span>
    </span>
  );
}

export function GlassAvatar({ name, src, tone = "blue", size = 32 }: { name: string; src?: string; tone?: Hue; size?: number }) {
  const initials = name
    .split(" ")
    .map((w) => w[0])
    .slice(0, 2)
    .join("");
  return (
    <Avatar className="gl hb-avatar" data-tone={tone} style={{ width: size, height: size, fontSize: size * 0.38 }}>
      <GlassLayers />
      {src && <AvatarImage className="hb-avatar-img" src={src} alt={name} />}
      <AvatarFallback className="gl-ink hb-avatar-text">{initials}</AvatarFallback>
    </Avatar>
  );
}

/* Progress: the slider's well and glass fill, without a thumb. */

export function GlassProgress({ label, tone = "blue", ...props }: ComponentProps<typeof Progress> & { label: ReactNode; tone?: Hue }) {
  return (
    <Progress className="hp" {...props}>
      <span className="hp-head">
        <ProgressLabel className="hp-label">{label}</ProgressLabel>
        <ProgressValue className="hp-value" />
      </span>
      <ProgressTrack className="hp-track">
        <ProgressIndicator className="gl hp-fill" data-tone={tone} data-flush>
          <GlassLayers />
        </ProgressIndicator>
      </ProgressTrack>
    </Progress>
  );
}

/* Item: a row with media, text and a trailing slot, for lists inside cards. */

export function Item({ media, title, description, trailing }: { media?: ReactNode; title: ReactNode; description?: ReactNode; trailing?: ReactNode }) {
  return (
    <div className="hi">
      {media}
      <div className="hi-text">
        <span className="hi-title">{title}</span>
        {description && <span className="hi-desc">{description}</span>}
      </div>
      {trailing && <div className="hi-trail">{trailing}</div>}
    </div>
  );
}

/* Sidebar: a recessed panel; the active row is a white bead that slides between rows. */

export type NavItem = { id: string; label: string; icon: ReactNode; count?: number; hue?: Hue };

export function Sidebar({ brand, items, groups, footer, defaultValue }: { brand: ReactNode; items: NavItem[]; groups?: { label: string; items: NavItem[] }[]; footer?: ReactNode; defaultValue: string }) {
  const [active, setActive] = useState(defaultValue);
  const list = useRef<HTMLDivElement>(null);
  const [mark, setMark] = useState<{ y: number; h: number } | null>(null);

  // offsetTop is layout space, so the canvas zoom never skews it.
  useLayoutEffect(() => {
    const el = list.current?.querySelector<HTMLElement>(`[data-id="${active}"]`);
    if (el) setMark({ y: el.offsetTop, h: el.offsetHeight });
  }, [active]);

  const row = (item: NavItem) => (
    <button
      key={item.id}
      type="button"
      data-id={item.id}
      className="hs-item"
      aria-current={item.id === active ? "page" : undefined}
      style={item.hue ? ({ ["--hs-hue" as string]: `var(--hs-${item.hue})` } as React.CSSProperties) : undefined}
      onClick={() => setActive(item.id)}
    >
      <span className="hs-icon">{item.icon}</span>
      <span className="hs-text">{item.label}</span>
      {item.count !== undefined && <span className="hs-count">{item.count}</span>}
    </button>
  );

  return (
    <nav className="hs" aria-label="Main">
      <div className="hs-brand">{brand}</div>
      <div ref={list} className="hs-list">
        {mark && (
          <span className="gl hs-mark" data-tone="white" style={{ translate: `0 ${mark.y}px`, height: mark.h }} aria-hidden>
            <GlassLayers />
          </span>
        )}
        {items.map(row)}
        {groups?.map((g) => (
          <div key={g.label} className="hs-group">
            <span className="hs-group-label">{g.label}</span>
            {g.items.map(row)}
          </div>
        ))}
      </div>
      {footer && <div className="hs-foot">{footer}</div>}
    </nav>
  );
}

export const SURFACE_CSS = `
:where(.hb-avatar, .hb-avatar-img, .hb-avatar-text, .hp, .hp-label, .hp-value, .hp-track, .hp-fill, .hc-rule):where([data-slot]) { all: unset; }

/* Card: radius 20, 18px in, so anything with a radius inside sits at 20 - 18. */
.hc-card {
  position: relative; box-sizing: border-box; display: flex; flex-direction: column; gap: 16px;
  padding: 18px; border-radius: 20px;
  background: light-dark(#ffffff, #1b1c1f);
  box-shadow:
    0 0 0 0.5px light-dark(rgb(0 0 0 / 0.08), rgb(255 255 255 / 0.07)),
    0 1px 2px light-dark(rgb(0 0 0 / 0.04), rgb(0 0 0 / 0.4)),
    0 14px 30px -16px light-dark(rgb(0 0 0 / 0.16), rgb(0 0 0 / 0.8)),
    inset 0 1px 0 light-dark(#ffffff, rgb(255 255 255 / 0.04));
}
.hc-head { display: flex; align-items: center; gap: 12px; }
.hc-head-text { display: grid; gap: 1px; min-width: 0; flex: 1; }
.hc-title { margin: 0; font-size: 14px; font-weight: 600; letter-spacing: -0.01em; color: light-dark(#1c1c1e, #f2f2f4); }
.hc-desc { margin: 0; font-size: 12.5px; color: light-dark(#8a8a90, #8e8e94); }
.hc-action { margin-inline-start: auto; }
.hc-foot { display: flex; align-items: center; gap: 8px; margin-top: auto; }
.hc-rule { display: block; height: 1px; margin-inline: -18px; background: light-dark(rgb(0 0 0 / 0.06), rgb(255 255 255 / 0.06)); }

.hb-icon { display: inline-grid; place-items: center; flex: none; border-radius: 999px; --gl-drop: transparent; --gl-gloss-inset: 1px 3px 50% 3px; }
.hb-icon[data-tone="white"] .gl-ink { color: light-dark(#6e6e73, #a1a1a6); }

.hb-badge {
  position: relative; display: inline-flex; align-items: center; height: 20px; padding-inline: 7px; border-radius: 999px;
  font-size: 11.5px; font-weight: 600; letter-spacing: 0; font-variant-numeric: tabular-nums; white-space: nowrap;
  --gl-drop: transparent; --gl-gloss-inset: 1px 4px 50% 4px;
}
.hb-badge .gl-ink { gap: 3px; }
.hb-badge[data-tone="white"] { --gl-edge: light-dark(rgb(0 0 0 / 0.09), rgb(0 0 0 / 0.5)); }
.hb-badge[data-tone="white"] .gl-ink { color: light-dark(#6e6e73, #a1a1a6); filter: none; }
.hb-mono { font-family: var(--font-mono, ui-monospace, monospace); font-weight: 500; font-size: 11px; letter-spacing: 0.01em; }

.hb-avatar { position: relative; display: inline-grid; place-items: center; flex: none; border-radius: 999px; overflow: hidden; --gl-drop: transparent; }
.hb-avatar-img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
.hb-avatar-text { font-weight: 600; letter-spacing: 0.01em; }

.hp { display: grid; gap: 8px; }
.hp-head { display: flex; align-items: baseline; justify-content: space-between; }
.hp-label { font-size: 13px; font-weight: 500; color: light-dark(#1c1c1e, #f2f2f4); }
.hp-value { font-size: 12.5px; font-variant-numeric: tabular-nums; color: light-dark(#8a8a90, #8e8e94); }
.hp-track { position: relative; display: block; height: 8px; border-radius: 999px; overflow: hidden; ${WELL} }
.hp-fill { position: absolute; inset-block: 0; left: 0; display: block; width: var(--progress-value, 0%); border-radius: 999px; transition: width 600ms ${SPRING}; }

.hi { display: flex; align-items: center; gap: 12px; min-height: 40px; }
.hi-text { display: grid; gap: 1px; min-width: 0; flex: 1; }
.hi-title { font-size: 13.5px; font-weight: 500; letter-spacing: -0.01em; color: light-dark(#1c1c1e, #f2f2f4); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.hi-desc { font-size: 12.5px; color: light-dark(#8a8a90, #8e8e94); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.hi-trail { display: flex; align-items: center; gap: 8px; margin-inline-start: auto; }

/* Sidebar: radius 18 with 8 in, so rows and the bead are radius 10. */
.hs {
  --hs-blue: oklch(0.62 0.19 255); --hs-green: oklch(0.6 0.19 148); --hs-red: oklch(0.6 0.22 27);
  box-sizing: border-box; display: flex; flex-direction: column; gap: 14px;
  width: 232px; height: 100%; padding: 8px; border-radius: 18px;
  background: light-dark(#f4f4f6, #161719);
  box-shadow: inset 0 0 0 0.5px light-dark(rgb(0 0 0 / 0.05), rgb(255 255 255 / 0.05));
}
.hs-brand { display: flex; align-items: center; gap: 10px; padding: 8px 8px 2px; font-size: 14.5px; font-weight: 600; letter-spacing: -0.015em; color: light-dark(#1c1c1e, #f2f2f4); }
.hs-list { position: relative; display: grid; gap: 2px; }
.hs-mark {
  position: absolute; left: 0; right: 0; top: 0; border-radius: 10px; pointer-events: none;
  --gl-drop: light-dark(rgb(0 0 0 / 0.12), rgb(0 0 0 / 0.7));
  transition: translate 380ms ${SPRING}, height 380ms ${SPRING};
}
.hs-item {
  all: unset; position: relative; z-index: 1; box-sizing: border-box; display: flex; align-items: center; gap: 10px;
  height: 36px; padding-inline: 10px; border-radius: 10px; cursor: pointer;
  font-size: 13.5px; font-weight: 500; letter-spacing: -0.01em;
  color: light-dark(#6e6e73, #98989e);
  transition: color 160ms ease-out, background-color 160ms ease-out;
}
.hs-item:hover:not([aria-current]) { color: light-dark(#2c2c30, #d4d4d8); background: light-dark(rgb(0 0 0 / 0.035), rgb(255 255 255 / 0.04)); }
.hs-item[aria-current] { color: light-dark(#1c1c1e, #f2f2f4); }
.hs-item:focus-visible { ${FOCUS} outline-offset: -2px; }
.hs-icon { display: inline-flex; color: light-dark(#9a9aa0, #76767c); transition: color 200ms ease-out; }
.hs-item[aria-current] .hs-icon { color: var(--hs-hue, var(--hs-blue)); }
.hs-text { flex: 1; }
.hs-count { font-size: 12px; font-variant-numeric: tabular-nums; color: light-dark(#9a9aa0, #76767c); }
.hs-group { display: grid; gap: 2px; margin-top: 12px; }
.hs-group-label { padding: 0 10px 4px; font-size: 11.5px; font-weight: 500; color: light-dark(#9a9aa0, #76767c); }
.hs-foot { margin-top: auto; padding: 8px; border-radius: 12px; }
`;
