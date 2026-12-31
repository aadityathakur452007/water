# 06 — Design direction: senior-designer vocabulary for this screen

Skills loaded this round: `unslop` (audit passes + direction lines),
`impeccable` (Operate mode — rider/vendor screens are task tools: scanability
and native expectations outrank expression), `flutter-ui-essentials`
(48dp targets, tabular figures, scroll/bottom-padding rules). Existing repo
law also applies: 16dp page rails, `ShodashaTheme.*Of` dark/light tokens,
4-size type scale, AppMotion easing (progress-tracker ADR-352…357).

## The five direction lines (unslop format, filled for this feature)

- **Product:** Morning water-route map shared by rider, vendor and admin —
  every remaining stop, in order, on real roads.
- **Character:** Calm, exact, roadside-practical. (Not "sleek/premium" —
  those words fit every template and are banned by the skill for a reason.)
- **World:** Morning roads in Indian towns, water, and paper ledgers —
  tinted neutrals come from that world; colour lives in the route, not chrome.
- **Moments (the one bright element):** The route line itself — a single
  sky-blue road line with numbered stop beads. Everything else stays quiet
  so a rider reads it at a glance in sunlight.
- **Signature:** Numbered water-drop stop beads on the line, in dispatch
  order, stamped with the stop number. One detail, used everywhere (rider,
  vendor, admin, customer) — the same beads mean the same thing on all four.

## Anti-slop rules for this screen (what AI output usually does wrong here)

| Slop tell | Replacement rule |
|---|---|
| Purple/blue hue gradients, gradient text, glows | One accent (existing Shodasha blue) on tinted neutrals; gradient only inside the existing water backdrop token, never on cards/buttons |
| Emoji as icons, "New ✨" badges | Lucide/AppIcons only, one stroke/size; status shown by bead number/check, not decoration |
| Uppercase tracked micro-labels (`NEXT STOP`) | Sentence case (`Next stop`), hierarchy by size+colour |
| Exclamation copy ("You arrived!") | Plain statements, no `!`, no trailing periods on short labels |
| Every card animated on entry | One entrance: map fades, next-stop card rises 8dp; stop list does not stagger-fly |
| Bouncy/springy everything | One easeOut curve (`Cubic(0.23,1,0.32,1)` in repo tokens); press = scale 0.97/140 ms |
| Pulsing live dots, breathing glows | Motion only where it explains: puck glides to new fix, check pops once on completion |
| Rainbow pins per stop type | Numbered beads, one accent; completed = muted + check |
| Teleporting map camera | Camera glides 300 ms easeOut between stops; puck tweens between fixes |
| Tiny tap targets on a moving vehicle | 48dp minimum for every action; distance numerals ≥20sp tabular |

## The owner's words, translated to designer vocabulary

- *"Jelly effect"* → **spring press feedback**: only on the primary action
  (Navigate/Mark delivered) and the stop-complete check — a 0.97 scale-down
  on press, release with a slight overshoot settle, transform+opacity only.
  Everywhere else: flat easeOut. Reduced-motion ON = fade only, no overshoot
  (repo `disableAnimations` gates already exist).
- *"Staggering"* → **cascaded entrance**: elements arrive in reading order
  (map → next-stop card → actions) 40–60 ms apart, max one cascade per
  screen entry. Not every list item flying in from a different side.
- *"Proper animation"* → **motion that explains state**: route line draws
  once when computed; on reroute the old line fades as the new draws (never
  a blank map); completing a stop slides its bead to "done" and the card
  advances upward. Number changes (distance/ETA) tween, tabular so digits
  do not jitter.
- *"Looks good, not AI"* → quiet chrome + one rich moment (the route),
  real numbers (road distance from OSRM, stop counts), real names/addresses
  from the route — no placeholder copy, no invented claims. Sketch test:
  swap "Shodasha" for any other brand — if the screen still fits, push the
  beads/route signature harder.

## Dark / light map treatment (verified against ADR-357 contrast sweep)

- Light: Carto Voyager tiles; route line Shodasha blue with white casing
  (2px casing / 5px line); beads white numbers on blue, next bead larger.
- Dark: Carto dark_matter tiles (new `map_raster_tile_url_dark` config beside
  the existing key); line switches to the lighter `blueAccentDark` with dark
  casing; bead numbers stay white-on-blue (contrast ≥4.5:1, same sweep as
  ADR-357). Attribution text uses `*Of` muted ink in both modes.
- Sunlight rule for rider: in light mode the next-stop card is solid surface
  (not translucent glass) — glass over a bright map kills outdoor legibility.
  Vendor/admin may keep glass chrome; rider card stays solid. This is a
  deliberate divergence, stated here so nobody "unifies" it away.

## Map-specific AI slop vs senior craft (apply on all 4 surfaces)

| AI-slop tell on maps | Senior replacement |
|---|---|
| Glowing/neon route line, gradient polyline | Solid accent line with neutral casing; colour means "your route", nothing else |
| Pulsing/radar-sweep pins, sonar rings looping | Calm puck + accuracy halo; freshness by colour+age text; motion only glides between fixes (`animate` frequency gate) |
| Rainbow pins per stop/category | Numbered beads, one accent; done = muted check |
| Frosted glass cards floating over bright map (illegible outdoors) | Solid surface card for rider; glass only where ops sit indoors (vendor/admin chrome) |
| Bouncy camera zooms, 3D tilt theatre on every fix | Camera eases only on state change (open/next/follow), ≤300 ms, repo ease-out |
| Fake "navigating…" hype banners, emoji markers | Plain state text: distance, ETA, stop count — real numbers or honest stale age |
| Every refresh re-animates the list | Refreshes swap data silently; entrance cascade once per screen open |

## Type & copy for the map (exact strings are a build-time detail; rules now)

- Sentence case labels; distances formatted (`1.2 km`, `350 m`, tabular);
  ETA as `≈ 6 min` with the approx tilde; remaining count as `Stop 3 of 9`.
- Errors name the fallback ("Route could not be loaded · Showing stops in
  order — distances are straight-line") and keep the screen usable.
- No raw coordinates, stop IDs, or status codes in rider-facing text.
