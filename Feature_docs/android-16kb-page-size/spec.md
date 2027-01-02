# Android 16 KB Page Size Compliance — Spec (`070-android-16kb-page-size`)

Date: 2027-01-02 · Status: approved by owner ("create a new branch… do this change… optimise as much as you can", following the 2027-01-02 analysis) · ADR-376

## Problem (evidence from the analysis)

Google Play requires 16 KB page-size support for apps targeting Android 15+ (API 35+); updates without it are blocked from 1 Feb 2027. All 3 apps target SDK 36 (Flutter 3.50.2 default) and ship native code, so the rule applies. ELF inspection of the locally built release APKs (2026-12-26) showed:

| App | arm64 + x86_64 `.so` LOAD/RELRO/ZIP checks |
|---|---|
| `user_app_donor` | ✅ all pass (`libflutter.so`, `libapp.so`, `libdartjni.so`, `libdatastore_shared_counter.so`) |
| `rider_app` | ✅ all pass (same 4 libraries) |
| `vendor_app` | ❌ `libdatastore_shared_counter.so` fails the GNU_RELRO rule (RELRO end %0x4000 = 0x2000, does not fill its LOAD tail) |

Root cause: `apps/vendor_app/pubspec.lock` resolves `shared_preferences_android 2.4.28` → `androidx.datastore 1.1.7` (prebuilt `.so` with legacy segment layout). Donor (2.5.5) and rider (2.5.4) resolve DataStore 1.2.1, whose rebuilt `.so` passes. Toolchain is already compliant: Flutter 3.50.2 engine, NDK r28.2 via `flutter.ndkVersion`, AGP 9.3.1 (16 KB ZIP alignment,-libs stored). There is no first-party Android native code.

## Design (sized minimal — design-patterns + ssdlc + security-audit guidance)

1. **Fix at the last trusted decision point** (security-audit): bump the `shared_preferences` floor to `^2.5.6` in all 3 pubspecs (rider already there) and upgrade locks so every app resolves `shared_preferences_android ≥ 2.5.1` / DataStore 1.2.1. Prefer versions already proven in the donor app over unproven latest (ssdlc Phase 4: lockfile-pinned deps, known-good).
2. **One pure checker, reused everywhere** (design-patterns minimum-code): `scripts/check_android_16kb.py` (stdlib only) validates every 64-bit `.so` (`arm64-v8a`, `x86_64`) in an APK/AAB — LOAD `p_align ≥ 0x4000`, Google RELRO rule (no RELRO, or RELRO end 16 KB-aligned, or RELRO fills its LOAD tail), and stored-lib ZIP data offset %16384. 32-bit ABIs exempt. Exit 1 on any failure.
3. **Blocking CI gate** (ssdlc Phase 5): `release.yml` runs the checker on both split APKs right after the existing size gate — fail-closed, no warn-only mode.
4. **AAB verification**: build `appbundle` locally for vendor (the fixed app), check `.so`s with the same checker, and `bundletool dump config` for `PAGE_ALIGNMENT_16K` when bundletool is available. No release-workflow artifact changes (GitHub sideload APK model unchanged).

## Rejected alternatives

- Linker flags (`-Wl,-z,max-page-size=16384`): no first-party native code; cannot affect prebuilt AAR `.so`s.
- `useLegacyPackaging = true`: stopgap for pre-8.5.1 AGP; on AGP 9.3.1 it compresses libs and regresses ZIP alignment.
- Broad `pub upgrade` of all vendor deps: larger blast radius than the defect; vendor `jni`/`geolocator_android` lag is noted as follow-up (their `.so`s pass today, and the new CI gate will catch regressions).
- Publishing AABs from `release.yml`: Play upload-key/signing is an owner decision, out of scope here.

## Security notes (STRIDE-lite)

- Supply chain: changes are lockfile resolutions to versions already shipping in donor/rider; no new packages, no floating "latest" at build time (CI uses `flutter pub get` against committed locks).
- The checker parses untrusted binary input defensively (bounds-checked struct reads, size caps via file read of already-built artifacts); it runs only on artifacts the same job just built.
- No secrets, endpoints, or app code touched. No `extractNativeLibs`/manifest changes.

## Verification

- Checker against pre-fix vendor APK → exit 1 (RELRO); against donor/rider APKs → exit 0.
- Rebuilt vendor release APK + AAB → checker exit 0; `flutter analyze` clean on touched apps.
- 16 KB emulator smoke remains an owner/device follow-up (documented, needs-validation — no emulator run claimed).
