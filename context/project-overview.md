# Project Overview — Shodasha Mineral Waters

## Overview

Shodasha Mineral Waters is a 20L jar water delivery platform. Core SKU: single **20L Water Container** (default customer price Rs 30, vendor buy price Rs 23, derived Admin margin Rs 7 per jar — configurable per vendor in Admin and overridable only for vendor-entered customers). Home screen features a repeat-order flow and a single primary 20L Water Container card, plus recurring Daily and Alternate-days monthly plans. Empty-jar exchange tracking and delivery OTP/POD verification prevent jar leakage, backed by WhatsApp support and COD payments. Surfaces: Flutter Android customer, vendor, and rider apps + React/TanStack Start Admin & Vendor web portal + Cloudflare Workers + D1 backend.

## Goals

1. Make repeat ordering one-tap — default last quantity, address, and delivery window pre-selected.
2. Stop jar-asset leakage — empty-jar exchange stepper + Rs 150 deposit note at booking time.
3. Sell reliability over price — firm confirmation (order ID, time, amount) + arrival window, no hidden charges.
4. Keep support on WhatsApp — in-app WhatsApp help, confirmations/bills shareable to WhatsApp.
5. Run operations on 3 surfaces — user orders, vendor/delivery fulfils, super-admin oversees.

## Core User Flow

1. User opens home — sees active delivery/repeat-order card and a single 20L Water Container order card at the vendor's Admin-configured price.
2. User adjusts jar quantity, empties returned count, delivery address/morning window, and COD confirmation (or starts a Daily / Alternate-days recurring plan).
3. User confirms address + GPS location, delivery window, and UPI/COD payment chip.
4. User tracks order via 4-step status card with arrival window (e.g. 9–9:30 AM) + rider name/call, pause link available.
5. User receives delivery, hands over empties, pays, gets confirmation; feedback/complaint via sheet or WhatsApp.

## Target Audience

Households needing Daily or Alternate-days 20L water container deliveries who reorder when water runs low; later societies/RWAs and offices (bulk, standing orders). Low price sensitivity, high reliability need: clear pricing upfront, certain arrival window, easy pause during travel, WhatsApp support.

## Success Metrics

- Repeat-order rate (share of orders via one-tap repeat) and reorder time <30s.
- Empty-jar return rate per delivery; deposit disputes near zero.
- On-time arrival-window adherence + confirmation completeness (ID/time/amount shown).
- Pause/resume self-service adoption (fewer support calls for holds).
- UPI vs COD split tracked; WhatsApp help usage and complaint-resolution return rate.
