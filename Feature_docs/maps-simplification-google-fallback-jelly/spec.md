# Spec: Live Maps Simplification, Google Maps Fallback & Apple-Jelly Map Dock (071)

## Problem
1. Strict backend eligibility locks (`tracking_armed`, `no_active_stops`), background location demands (`ACCESS_BACKGROUND_LOCATION`), and multi-worker WS coupling keep `rider_live_status` empty so Vendor and Admin cannot reliably see on-duty riders.
2. When OpenStreetMap (OSM) tiles, OpenFreeMap vector styles (Admin Web), or Nominatim search fail to resolve an Indian colony/ward address, users, riders, vendors, and admins need a clean **2nd-measure Google Maps fallback** integrated calmly in **Apple-Jelly style** (`JellyPressMotion` + `LayeredGlassSurface` translucent floating controls) without visual clutter.

## Goals
1. **Always-Visible On-Duty Riders:**
   - Remove artificial locks in `evaluate_rider_eligibility()` (`workers/api`): any `on_duty` rider (with or without `rider_profile` row yet, and even between deliveries before `active_stop_count > 0`) stays eligible during shift hours, and HTTP pings (`POST /v1/rider/tracking/ping`) write directly to D1 if DO/WS is unavailable.
   - Remove `ACCESS_BACKGROUND_LOCATION` and `RECEIVE_BOOT_COMPLETED` escalation prompts from `apps/rider_app` so standard `"While using the app"` permission + active-shift notification works smoothly on all Android phones.
2. **Sleek Apple-Jelly Map Dock & 1-Tap Doorstep Pins:**
   - Wrap floating map pills and navigation controls in `shodasha_ui`'s existing `JellyPressMotion` + `LayeredGlassSurface` (rubber-band pointer response + spring recovery, reduced-motion safe) in `apps/rider_app`, `apps/vendor_app`, and `apps/user_app_donor`.
   - When a customer pin is missing/unclear (`pin_missing` or `pin_source != 'gps'`), Rider and Vendor see one calm Apple-Jelly `"Pin Here"` pill to lock exact doorstep GPS coordinates in 1 tap.
   - Customer `PinPickerSheet` gains a prominent 1-tap **"Use Current GPS"** Apple-Jelly pill plus a quiet **"Check in Google Maps"** fallback when OSM Nominatim finds no colony match.
3. **2nd-Measure Google Maps Fallback Everywhere (Rider, Vendor, Admin):**
   - Add `ExternalMapLink` helper in `packages/shodasha_core` generating Google Maps driving directions (`https://www.google.com/maps/dir/?api=1&destination=lat,lng&travelmode=driving`) or query search (`?api=1&query=<address>`) when coordinates are missing.
   - Surface compact, restrained `"Google Maps"` fallback actions in Rider `RouteMapScreen`, Vendor `VendorFleetMapScreen`, and Admin `FleetMap` / selected rider inspector (plus automatic Carto/OSM raster style fallback in Admin `FleetMap` when OpenFreeMap fails, plus `LineString` live `trail` rendering).
