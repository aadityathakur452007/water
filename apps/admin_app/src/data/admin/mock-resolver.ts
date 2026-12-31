/** Mock-mode resolver: maps admin API paths to fixtures (same shapes as live). */
import {
  accessCodesFixture,
  auditFixture,
  complaintsFixture,
  configFixture,
  custodyFixture,
  dunningFixture,
  ledgerFixture,
  metricsFixture,
  ordersFixture,
  paymentsFixture,
  qualityFixture,
  reconciliationResponseFixture,
  refundsFixture,
  strikesFixture,
  usersRows,
  vendorComplaintsFixture,
  vendorCustomersFixture,
  vendorDetailFixture,
  vendorEarningsFixture,
  vendorPayoutsFixture,
  vendorPlacedFixture,
  vendorPreviewFixture,
  vendorProfileFixture,
  vendorQualityFixture,
  vendorSlotsFixture,
  vendorStopFixture,
  vendorsFixture,
  vendorTodayFixture,
} from "./fixtures";

export function resolveFixture(path: string, method: "GET" | "POST" | "PATCH", _body?: unknown): unknown {
  if (method === "POST" || method === "PATCH") {
    // Writes succeed in mock mode (optionally echoing affected ids).
    // Phase 5 S5.5: placed accept echoes the live accept shape.
    if (path.includes("/placed/") && path.endsWith("/accept")) {
      const orderId = path.split("/").at(-2) ?? "";
      return {
        order_id: orderId,
        vendor_id: "mock-vendor",
        route_id: "mock-route",
        stop_id: "mock-stop-1",
        version: 1,
      };
    }
    if (path.includes("/suspend") || path.includes("/unsuspend")) return { ok: true, revoked_sessions: 2 };
    if (path.includes("/generate")) return { ok: true, routes: 2 };
    // Admin-issued vendor code — plaintext surfaces exactly once, like live.
    if (path.includes("/access-codes") && !path.includes("/revoke")) {
      return { id: "vac_9", code: "MOCK-CODE-ONCE", masked_hint: "••••-ONCE", expires_at: null };
    }
    return { ok: true };
  }

  // Vendor subtree (same shapes as live; login is a mutation fn — no fixture).
  if (path.startsWith("/v1/vendor/routes/today")) return vendorTodayFixture;
  if (path.startsWith("/v1/vendor/placed")) return { data: vendorPlacedFixture };
  if (path.startsWith("/v1/vendor/stops/")) return vendorStopFixture;
  if (path.startsWith("/v1/vendor/earnings")) return vendorEarningsFixture;
  if (path.startsWith("/v1/vendor/customers")) return { customers: vendorCustomersFixture };
  if (path.startsWith("/v1/vendor/complaints")) return { data: vendorComplaintsFixture };
  if (path.startsWith("/v1/vendor/quality")) return { data: vendorQualityFixture };
  if (path.startsWith("/v1/vendor/payouts")) return vendorPayoutsFixture;
  if (path.startsWith("/v1/vendor/profile")) return vendorProfileFixture;
  if (path.startsWith("/v1/vendor/slots")) return vendorSlotsFixture;

  if (path.startsWith("/v1/admin/metrics/overview")) return metricsFixture;
  if (path.startsWith("/v1/admin/metrics")) return { quality_open: metricsFixture.quality_open };
  if (path.startsWith("/v1/admin/zones")) return { data: [] };
  if (path.startsWith("/v1/admin/payouts")) return { data: [] };
  if (path.startsWith("/v1/admin/orders")) return ordersFixture;
  if (path.startsWith("/v1/admin/users/")) {
    const id = path.split("/")[4] ?? "";
    const user = usersRows.find((u) => u.id === id) ?? usersRows[2];
    return { ...vendorDetailFixture, vendor: user };
  }
  if (path.startsWith("/v1/admin/vendors/")) {
    // Specific children before the generic detail fallthrough.
    if (path.includes("/preview")) return vendorPreviewFixture;
    if (path.includes("/access-codes")) return { data: accessCodesFixture };
    return vendorDetailFixture;
  }
  if (path.startsWith("/v1/admin/vendors")) return vendorsFixture;
  // Phase 6 S6.3: mirror the live role counts (GROUP BY role shape).
  if (path.startsWith("/v1/admin/users")) {
    const counts: Record<string, number> = { total: usersRows.length };
    for (const u of usersRows) counts[u.role] = (counts[u.role] ?? 0) + 1;
    return { data: usersRows, counts };
  }
  if (path.startsWith("/v1/admin/payments")) {
    // Mirror the live server-driven search (ref/order/phone), not page filters.
    const query = new URLSearchParams(path.split("?")[1] ?? "").get("query")?.toLowerCase() ?? "";
    if (!query) return paymentsFixture;
    const data = paymentsFixture.data.filter(
      (r) =>
        r.id.toLowerCase().includes(query) ||
        r.order_id.toLowerCase().includes(query) ||
        (r.user_name ?? "").toLowerCase().includes(query) ||
        (r.user_phone ?? "").includes(query),
    );
    return { data };
  }
  if (path.startsWith("/v1/admin/refunds")) return refundsFixture;
  if (path.startsWith("/v1/admin/ledger")) return ledgerFixture;
  if (path.startsWith("/v1/admin/audit")) return auditFixture;
  if (path.startsWith("/v1/admin/quality")) return qualityFixture;
  if (path.startsWith("/v1/admin/strikes")) return strikesFixture;
  if (path.startsWith("/v1/admin/complaints")) return complaintsFixture;
  if (path.startsWith("/v1/admin/custody")) return { data: custodyFixture };
  if (path.startsWith("/v1/admin/dunning")) return { data: dunningFixture };
  if (path.startsWith("/v1/admin/reconciliation")) return reconciliationResponseFixture;
  if (path.startsWith("/v1/admin/tracking/live")) {
    return {
      riders: [
        {
          rider_id: "r_mock_1",
          rider_name: "Arjun Verma",
          rider_phone: "+919876500101",
          vendor_id: "v_1",
          vendor_name: "PureDrop Dairy & Water",
          zone_id: "z_indiranagar",
          duty_status: "on_duty",
          pending_stops: 4,
          completed_stops: 9,
          active_order_id: "ord_101",
          active_stop_id: "stop_201",
          lat: 12.9784,
          lng: 77.6408,
          accuracy_m: 8.5,
          heading_deg: 64,
          speed_mps: 6.2,
          tracking_state: "transmitting",
          connectivity: "online",
          is_mock: false,
          battery_pct: 84,
          last_seq: 12,
          device_ts: new Date().toISOString(),
          server_ts: new Date().toISOString(),
          freshness: "live",
          age_seconds: 6,
          has_location: true,
        },
        {
          rider_id: "r_mock_2",
          rider_name: "Kiran Rao",
          rider_phone: "+919876500102",
          vendor_id: "v_1",
          vendor_name: "PureDrop Dairy & Water",
          zone_id: "z_koramangala",
          duty_status: "on_duty",
          pending_stops: 2,
          completed_stops: 11,
          active_order_id: "ord_102",
          active_stop_id: "stop_202",
          lat: 12.9352,
          lng: 77.6245,
          accuracy_m: 14,
          heading_deg: 180,
          speed_mps: 0,
          tracking_state: "transmitting",
          connectivity: "online",
          is_mock: false,
          battery_pct: 61,
          last_seq: 8,
          device_ts: new Date(Date.now() - 75_000).toISOString(),
          server_ts: new Date(Date.now() - 72_000).toISOString(),
          freshness: "stale",
          age_seconds: 72,
          has_location: true,
        },
      ],
      counts: { live: 1, stale: 1, offline: 0, stopped: 0, idle: 0 },
      shard_count: 8,
      map_config: {
        tile_style_url: "https://tiles.openfreemap.org/styles/liberty",
        raster_tile_url: "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
        stale_after_s: 45,
        offline_after_s: 180,
      },
      generated_at: new Date().toISOString(),
    };
  }
  if (path.startsWith("/v1/admin/tracking/ws-ticket")) {
    return { ticket: "mock-ws-ticket", expires_in_s: 60 };
  }
  if (path.startsWith("/v1/admin/config/tracking")) {
    return {
      config: {
        tracking_enabled: "1",
        tracking_window_start_ist: "07:45",
        tracking_window_end_ist: "12:30",
        tracking_post_window_grace_min: "60",
        tracking_moving_interval_s: "10",
        tracking_stationary_interval_s: "45",
        tracking_distance_filter_m: "25",
        tracking_min_ping_interval_s: "5",
        tracking_stale_after_s: "45",
        tracking_offline_after_s: "180",
        tracking_shard_count: "8",
        tracking_d1_flush_s: "30",
        map_tile_style_url: "https://tiles.openfreemap.org/styles/liberty",
        map_raster_tile_url: "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
      },
    };
  }
  if (path.startsWith("/v1/admin/team")) {
    return {
      data: [
        {
          id: "admin-root",
          name: "Primary Admin",
          phone: "+917828442476",
          suspended: false,
          created_at: "2026-10-01T10:00:00Z",
          admin_role: "super_admin",
          grant: [],
          revoke: [],
          permissions: [
            "users.view", "users.manage", "vendors.manage", "ops.dispatch",
            "finance.view", "refunds.act", "reports.export", "notifications.send",
            "content.edit", "config.edit", "audit.view", "team.manage",
          ],
        },
      ],
      presets: {
        super_admin: { label: "Super Admin", permissions: ["users.view", "users.manage", "vendors.manage", "ops.dispatch", "finance.view", "refunds.act", "reports.export", "notifications.send", "content.edit", "config.edit", "audit.view", "team.manage"] },
        ops: { label: "Operations Lead", permissions: ["users.view", "users.manage", "vendors.manage", "ops.dispatch", "notifications.send"] },
        finance: { label: "Finance & Accounts", permissions: ["users.view", "finance.view", "refunds.act", "reports.export"] },
        viewer: { label: "Read-Only Analyst", permissions: ["users.view", "finance.view", "reports.export", "audit.view"] },
      },
      all_permissions: [
        "users.view", "users.manage", "vendors.manage", "ops.dispatch",
        "finance.view", "refunds.act", "reports.export", "notifications.send",
        "content.edit", "config.edit", "audit.view", "team.manage",
      ],
    };
  }
  if (path.startsWith("/v1/admin/notifications/broadcasts")) {
    return {
      data: [
        {
          id: "ann_mock_1",
          title: "Morning Delivery Window",
          body: "7 AM - 9 PM doorstep refills are running on schedule.",
          kind: "announcement",
          audience: "user",
          recipient_count: 42,
          created_by: "admin-root",
          created_at: "2026-10-05T07:00:00Z",
        },
      ],
    };
  }
  if (path.startsWith("/v1/admin/content")) {
    return {
      home_banner_enabled: false,
      home_banner_title: "",
      home_banner_subtitle: "",
      home_banner_tone: "info",
      home_offer_badge: "",
      catalog_container_title: "20L Water Container",
      catalog_container_subtitle: "Pure RO + UV water · Food-grade 20L container",
      support_hours_user: "7 AM – 9 PM",
    };
  }
  if (path.startsWith("/v1/admin/config")) return { data: configFixture };
  return {};
}
