# Shodasha Water Delivery — Sleek UI Elevation & Redesign Spec

- **Branch Target:** `feat/ui-crystal-glass-elevation` (branched off `main` @ `97621a5`)
- **Skills Applied:** `redesign`, `premium-design`, `design-basics`, `design-patterns`, `flutter-ui-essentials`, `ui-checklist`, OpenUI component-system patterns
- **Gate Status:** **Approved, Implemented & Verified** (`shodasha_ui` 9/9, `user_app_donor` 170/170, `rider_app` 28/28, `vendor_app` 111/111; `flutter analyze` 0 issues across all 4 packages)

---

## 1. Current UI Audit — Why Our Apps Still Feel Flat

Inspecting [shodasha_theme.dart](file:///c:/Users/Hp/Water/packages/shodasha_ui/lib/src/theme/shodasha_theme.dart), [liquid_glass.dart](file:///c:/Users/Hp/Water/packages/shodasha_ui/lib/src/widgets/liquid_glass.dart), [customer_home_screen.dart](file:///c:/Users/Hp/Water/apps/user_app_donor/lib/features/home/customer_home_screen.dart), [delivery_screen.dart](file:///c:/Users/Hp/Water/apps/rider_app/lib/features/delivery/delivery_screen.dart), and [route_screen.dart](file:///c:/Users/Hp/Water/apps/vendor_app/lib/features/route/route_screen.dart):

| Principle | Current State Across Our Water Apps | Why It Feels Flat / Heavy |
|---|---|---|
| **1. "The one number you need first"** | Buried inside equal-weight rows (`22sp` bill, `15sp` rider name, `17sp` section titles, multiple equal pills). | Eyes scan 5–6 boxed rows before finding the single primary number (**Minutes to Drop / Jars Held / Stops Remaining / Today Collection**). |
| **2. "Eight-point grid gives room to breathe"** | Mixes `4, 6, 10, 12, 14, 18, 20, 24` padding (`fromLTRB(24, 20, 24, 20)`, `radius: 11/12/16/20`). | Subtle rhythm breaks make cards look cramped and uneven rather than calm and intentional. |
| **3. "Type scale cuts twelve font sizes down to four"** | `10.5, 11, 11.5, 12, 12.5, 13, 13.5, 14.5, 15, 15.5, 16, 17, 22, 26sp` (**14 sizes!**) inlined across widgets. | Everything shouts slightly at mid-weight; zero crisp contrast between hero number, heading, body, and micro-label. |
| **4. "Full-bleed hero + layered glass + ambient light"** | `SkyWaterBackdrop` stops abruptly as a flat linear top band above `1px #E2E8F0` bordered opaque `#FFFFFF` cards (`0.04` ink shadow). | Looks like white cards stuck under a gradient header rather than looking *through* sunlit crystal water with layered frosted glass floating over depth. |

---

## 2. Shared Design Grammar (OpenUI Token Foundation in `packages/shodasha_ui`)

Adapting the **"window seat"** aerospace aesthetic cleanly to **Pure Morning Water Delivery**:

1. **Strict 4-Size Type Scale (`ShodashaType` — replaces 14+ ad-hoc sizes):**
   - **Hero (`44sp` / `1.05` line-height / `-1.5` tracking / `w700` + `tabularFigures`):** The ONE primary number (`14 min`, `₹30`, `6 stops`, `₹2,480`).
   - **Title (`20sp` / `1.25` / `-0.4` tracking / `w700`):** Screen/Card headline (`20L RO + UV`, `Next Doorstep`, `Morning Route`).
   - **Body (`15sp` / `1.45` / `0.0` tracking / `w500`–`w600`):** Human copy, addresses, primary buttons.
   - **Micro (`12sp` / `1.35` / `+0.2` tracking / `w600`):** Status pills, metadata, timestamps.

2. **Strict 8-Point Grid (`AppGrid`):**
   - Base unit: **`8dp`** (`8`, `16`, `24`, `32`, `48`).
   - Only `4dp` permitted strictly between an inline icon and its label.
   - Radii locked to **`16dp`** (inner glass pill/input), **`24dp`** (floating glass card), **`32dp`** (modal sheet).

3. **Ambient Light + Full-Bleed Water Depth (`AmbientWaterCanvas` + `LayeredGlassCard`):**
   - Edge-to-edge full-bleed upper canvas bleeding cleanly behind the Android status bar: radial sunlit aqua highlights (`#38BDF8` / `#7DD3FC` / `#0284C7` refractive caustics + optional full-bleed chilled 20L water imagery) rather than a flat top stripe.
   - **3 Elevation Layers (zero heavy `#E2E8F0` borders):**
     - *Layer 0:* Full-bleed sunlit ambient water canvas + subtle light bloom.
     - *Layer 1:* Hero numeric focal readout directly in light space.
     - *Layer 2:* Translucent frosted glass (`BackdropFilter(sigmaX/Y: 20)`, `white @ 0.72` fill, `1px` top-lit specular border `white @ 0.85 → 0.25`, diffused cerulean shadow `blue @ 0.14`).

---

## 3. Anti-Fixation Redesign Alternatives (Customer · Rider · Vendor)

**Assumptions Broken From Current UI:**
1. Solid white top-bordered card stack → **Full-bleed backlit water horizon with floating borderless layered glass**.
2. Brand logo + label + bell stealing the top 160dp → **Hero metric (`44sp`) claims first-glance focus**.
3. `14` font sizes + `12/20dp` hybrid paddings → **4 sizes + pure 8pt grid across all screens**.

### Alternative A — "Crystal Horizon" (Ambient Water Window + Overlapping Floating Glass)

```
┌─────────────────────────────────────────┐  ← Edge-to-edge status bar bleed
│ ◌  Home · Arera Colony          🔔      │     (Translucent pill + droplet)
│                                         │
│     [ Ambient Sunlit Water / 20L ]      │  ← Full-bleed depth hero (caustic light)
│     ARRIVING SOON  (12sp micro)         │
│     14 min         (44sp HERO NUMBER)   │  ← The ONE number you need first
│     Vikram · 20L Refill × 2 (15sp body) │
│  ┌───────────────────────────────────┐  │  ← Overlapping Layered Glass Card
│  │  ●──●──●──○  On the way · Track › │  │    (sigma 20, specular top rim)
│  └───────────────────────────────────┘  │
├─────────────────────────────────────────┤  ← 32dp breathing space (8pt grid)
│  Order Again  (20sp Title)              │
│  ┌─────────────────┐ ┌───────────────┐  │
│  │ 20L Refill  ₹30 │ │ Empty Jars  2 │  │  ← Pure 8pt bento (16dp gap)
│  │ [ Tap to Order ]│ │ [Return/Hold] │  │
│  └─────────────────┘ └───────────────┘  │
└─────────────────────────────────────────┘
```

- **How it adapts across all 3 Water apps cleanly:**
  - **Customer (`user_app_donor`):** Idle state puts **`₹30`** (or next morning slot **`07:00`**) + crystal 20L bottle full-bleed behind frosted glass CTA; Active delivery puts **`14 min`** (or **`2 stops`**) over a glowing live-route glass card!
  - **Rider (`rider_app`):** Ambient deep-sky hero shows **`6 left`** (`44sp`) + `₹1,240 cash` micro-chip, floating layered glass active-stop card right at thumb reach (Customer name, Call, Navigate, Deliver OTP).
  - **Vendor (`vendor_app`):** Ambient hero shows **`18`** pending stops (`44sp`) + live fleet dot (`2 riders live`), floating glass quick-action dock (`Fleet Map`, `Assign Unassigned`, `Add Sale`) cleanly spaced on 8pt increments.

---

### Alternative B — "Live Lens Split-Plane" (Interactive 52% Ambient Map/Visual + Draggable Glass Sheet)

```
┌─────────────────────────────────────────┐
│ ◌ Home · Arera                 🔔  👤   │
│                                         │
│      LIVE ROUTE / CHILLED WATER LENS    │  ← 52% upper full-bleed canvas
│       (OSM smooth map when active,      │     (no cramped 150px map box!)
│        or backlit water orb when idle)  │
│                                         │
│   ╭─────────────────────────────────╮   │  ← Floating glass pill over hero
│   │ 14 min · Next stop is yours     │   │    (44sp / 20sp focal readout)
│   ╰─────────────────────────────────╯   │
╭─────────────────────────────────────────╮  ← Layered Frosted Bottom Sheet (48%→88%)
│ ───                                     │
│ ₹30 · 20L Pure Water                    │  ← 20sp Title + 1-tap primary CTA
│ [      Instant Order · Same Day      ]  │    (Single focal choice, zero clutter)
│                                         │
│ Monthly Plan · Held Jars: 2 · History › │  ← Calm secondary glass rows
╰─────────────────────────────────────────╯
```

- **Strength:** Turns the Customer Active Tracking map and Rider Next Stop into a **spatial full-bleed live lens** (similar to Uber / Apple Flighty) instead of burying a 150px map inside a scrolled card.
- **Trade-off:** Higher structural rewrite on Rider & Vendor shells (`DraggableScrollableSheet` gesture coordination with nested lists/maps).

---

## 4. OpenUI & Package Hygiene Considerations

- All core primitives (`ShodashaType` 4-size scale, `AppGrid` 8pt constants, `AmbientWaterCanvas`, `FloatingGlassCard`, `HeroMetricBlock`) live once inside `packages/shodasha_ui` so **zero styles are duplicated across `user_app_donor`, `vendor_app`, and `rider_app`**.
- **APK Size Gate Guard:** Zero new asset bloat or heavy packages (uses Flutter's hardware-accelerated shaders/gradients/`BackdropFilter` + existing `g1455` / `assets/delivery_hero.png`, preserving the `< 25 / 25 / 22 MB` APK gates).
- **Widget Test Continuity:** Preserves all existing semantic labels, controllers, tap targets (`>= 48dp`), and tabular numerals (`FontFeature.tabularFigures()`).

---

## 5. Clarifying & Approval Questions (`Agent.md` Gate)

Before editing any UI files, please confirm:
1. **Redesign Direction:** **Alternative A ("Crystal Horizon")** vs **Alternative B ("Live Lens Split-Plane")** vs a blend (e.g., Alternative A across Home/Route shells + Alternative B spacious full-bleed live lens on Tracking)?
2. **App Scope:** Upgrade **`packages/shodasha_ui` + `user_app_donor` + `rider_app` + `vendor_app`** together cleanly (shared OpenUI primitive system), or start with **Customer + `shodasha_ui` first**?
3. **Hard Constraints:** Keep our Sky-Water Blue brand palette (`#0284C7` / `#0EA5E9`), 4-size type scale (`44 / 20 / 15 / 12`), and 8pt grid (`8 / 16 / 24 / 32 / 48`) strictly enforced?
