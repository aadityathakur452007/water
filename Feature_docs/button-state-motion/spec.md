# Button State Motion — Spec v2

Status: approved recommendations (2026-12-24), revised mobile-first. No code until go-ahead.
Branch: `NNN-button-state-motion` off `main`. Never commit to `main`.

## 0. Read first — no exceptions

Load via the `skill` tool and follow each `SKILL.md` verbatim (do not rely on summaries anywhere):
`animate` · `apple-design` · `emil-design-eng` · `flutter-ui-essentials` · `hallmark` (component-scope only)
Read: `Agent.md` · `SKILLS.md` · `context/progress-tracker.md` · `context/flow.md` · `context/decision.md` · `context/ui-context.md` · this spec · every file you will edit.
Conflict between a skill and this spec: skill wins, stop, report. Never improvise past a conflict.

This is a Flutter Android app. Translate every web rule to touch before applying it: no hover, no cursor, no keyboard shortcuts, no `@media (hover:hover)`. Touch-down **is** the hover.

## 1. Mobile principles (3)

1. Feedback on touch-down, commit on touch-up. Nothing waits for release to react.
2. 60fps on a low-end Android is the budget: `AnimatedScale`/`AnimatedSwitcher`/`AnimatedOpacity` only. No blur, no clip-path, no layout animation.
3. First-time user perceives success within 1s. Repeat user pays 0ms. Frequency decides dwell.

## 2. Scope

In: `packages/shodasha_ui` (`AppButton`, `AppGradientButton`) + 3 Flutter apps. Out: admin web, backend, new deps, new motion tokens, confetti, reward rings.

## 3. API — add exactly this to both buttons, break nothing

```dart
final bool success;        // default false; caller sets on success, holds through dwell, then exits
final String? busyLabel;   // "Ordering…" — fallback: spinner only (today's behaviour)
final String? successLabel;// "Order placed" — fallback: label
final bool successHaptic;  // default true; false only where ConfirmSound already plays (order/plan flows)
```

Rules: interactive only when idle-or-pressed (busy/success lock taps). Semantics value: busy → `Busy`, success → `Success`. Heights/sizes never change in any state (sheet footers and keyboards must not jump).

## 4. Behaviour

```
touch-down → sink (scale .97) + light haptic
tap        → busy: spinner + busyLabel crossfade 150ms easeOut
success    → white check draws in + successLabel (check replaces trailing pill icon / leading icon), label shifts up 4dp, medium haptic on completion frame unless successHaptic=false
error      → crossfade back to idle 180ms; no shake, no buzz, no stuck state (caller resets busy in finally)
```

All durations/curves from existing `AppMotion` (`shodasha_theme.dart:104`) only: press 140ms `spring`, busy `fast`, success `normal` 220ms, error return 180ms `easeOut`. Never `ease-in`, never `scale(0)`, never keyframes.
Reduced motion (`disableAnimationsOf`): opacity crossfade only — no scale/shift/overshoot. Haptics unchanged.
Colour: success keeps the button's own hue, white check. Never flip fill. (open-ui: Swiggy purchase keeps brand red + white check, ref 1875271590; Uber keeps blue; CRED green is a separate reward ring, ref 1979564102.)

## 5. One message per event

Button morph **xor** toast **xor** landing screen. Same-event duplicates get deleted at the call site. New information on the landing screen (order id, amount) is not duplication.

## 6. Families — classify before editing

| Family | Flows | Dwell after success |
|---|---|---|
| F1 Open/navigate | Add address, Next/Back, View bill, Call/WhatsApp | — press only, never busy/success |
| F2 Commit, sheet closes | Save address/profile, Record cash, Guest sale, Send complaint | 480ms → pop |
| F3 Commit, navigates away | Place order, Build plan, Login, PoD | 0ms — morph overlaps navigation; landing screen confirms |
| F4 Toggle | Duty on/off, Pause/Resume plan | 0ms — label flip is the outcome |
| F5 Destructive | Logout, Delete, Cancel plan | Confirm sheet first (existing), then busy → success, 300ms → destination, no toast there |
| F6 Micro | Steppers, tabs, chips, chart | — press only |
| F7 Retry | Retry sync, Try again, Load older | spinner; arriving content is success |

## 7. Errors

One guidance message, placed where the action lives: sheet open → inline in sheet; screen-level → toast. Copy from existing `friendlyErrorText` (`api_exception.dart:30`): offline→reconnect+retry, 429→wait N s, 401→sign in again, 409→already done/refresh, 5xx→retry in a minute. Validation fails at the field — it never enters busy.

## 8. Pilot, then rollout

Pilot: Save address (F2) · Place order + Build plan (F3) · Rider PoD (F3 repeat) · Rider Log Out (F5). Tests + device feel-check pass before any other call site. Rollout: classify each remaining async site by §6; F1/F6 untouched.

## 9. Verify

1. `flutter analyze` 0 · `flutter test` green incl. widget tests: idle→busy→success→exit, busy→error, tap-lock during busy/success, reduced-motion variant.
2. Real Android device, slow-motion (2–5×) then full speed: label seam clean, no sheet/footer jump with keyboard open. Seam broken at slow-mo → stop, report, add nothing.
3. TalkBack: busy/success announced once each.

## 10. Sync

Update `context/progress-tracker.md`, `context/flow.md`, `context/decision.md` before declaring done.
