import {
  Banknote,
  Bell,
  ChartBarBig,
  ClipboardList,
  FileDown,
  Layers,
  LayoutTemplate,
  type LucideIcon,
  MapPin,
  Radio,
  Route,
  ScrollText,
  Settings2,
  ShieldCheck,
  ShieldHalf,
  TrendingUp,
  Truck,
  Users,
  Wallet,
} from "lucide-react";

import type { FileRoutesByTo } from "@/routeTree.gen";

export type NavBadge = "new" | "soon";
export type AppPath = keyof FileRoutesByTo;

export interface NavSubItem {
  id: string;
  title: string;
  url: AppPath;
  icon?: LucideIcon;
  badge?: NavBadge;
  disabled?: boolean;
  newTab?: boolean;
  requiredPermission?: string;
}

interface NavItemBase {
  id: string;
  title: string;
  icon?: LucideIcon;
  badge?: NavBadge;
  disabled?: boolean;
  newTab?: boolean;
  requiredPermission?: string;
}

export interface NavMainLinkItem extends NavItemBase {
  url: AppPath;
  subItems?: never;
}

export interface NavMainParentItem extends NavItemBase {
  subItems: NavSubItem[];
}

export type NavMainItem = NavMainLinkItem | NavMainParentItem;

export interface NavGroup {
  id: number;
  label?: string;
  items: NavMainItem[];
}

/**
 * Shodasha admin nav — grouped by the admin's mental model (roadmap round 2):
 * Monitor = what's happening · Money = what's owed · People = who serves ·
 * Operate = how it runs. Trust badge count is wired live in nav-main via
 * GET /v1/admin/metrics (quality_open) — the sidebar badge only. Full charts
 * and KPIs come from GET /v1/admin/metrics/overview (14-day series + money).
 */
export const sidebarItems: NavGroup[] = [
  {
    id: 1,
    label: "Monitor",
    items: [
      {
        id: "overview",
        title: "Overview",
        url: "/dashboard",
        icon: ChartBarBig,
      },
      {
        id: "live-fleet",
        title: "Live fleet",
        url: "/dashboard/live",
        icon: Radio,
      },
      {
        id: "analytics",
        title: "Analytics",
        url: "/dashboard/analytics",
        icon: TrendingUp,
      },
      {
        id: "orders",
        title: "Orders",
        url: "/dashboard/orders",
        icon: ClipboardList,
        requiredPermission: "users.view",
      },
    ],
  },
  {
    id: 2,
    label: "Money",
    items: [
      {
        id: "finance",
        title: "Finance",
        url: "/dashboard/finance",
        icon: Banknote,
        requiredPermission: "finance.view",
      },
      {
        id: "payments",
        title: "Payments",
        url: "/dashboard/payments",
        icon: Wallet,
        requiredPermission: "finance.view",
      },
      {
        id: "ledger",
        title: "Jar ledger",
        url: "/dashboard/ledger",
        icon: Layers,
        requiredPermission: "finance.view",
      },
      {
        id: "reports",
        title: "Reports",
        url: "/dashboard/reports" as AppPath,
        icon: FileDown,
        badge: "new",
        requiredPermission: "reports.export",
      },
    ],
  },
  {
    id: 3,
    label: "People",
    items: [
      {
        id: "users",
        title: "Users",
        url: "/dashboard/users",
        icon: Users,
        requiredPermission: "users.view",
      },
      {
        id: "vendors",
        title: "Vendors",
        url: "/dashboard/vendors",
        icon: Truck,
        requiredPermission: "users.view",
      },
      {
        id: "trust",
        title: "Trust",
        url: "/dashboard/trust",
        icon: ShieldHalf,
        requiredPermission: "ops.dispatch",
      },
    ],
  },
  {
    id: 4,
    label: "Operate",
    items: [
      {
        id: "dispatch",
        title: "Dispatch",
        url: "/dashboard/dispatch",
        icon: Route,
        badge: "new",
        requiredPermission: "ops.dispatch",
      },
      {
        id: "zones",
        title: "Operating zones",
        url: "/dashboard/zones" as AppPath,
        icon: MapPin,
        badge: "new",
        requiredPermission: "ops.dispatch",
      },
      {
        id: "notifications",
        title: "Broadcasts",
        url: "/dashboard/notifications" as AppPath,
        icon: Bell,
        badge: "new",
        requiredPermission: "notifications.send",
      },
      {
        id: "content",
        title: "App content",
        url: "/dashboard/content" as AppPath,
        icon: LayoutTemplate,
        badge: "new",
        requiredPermission: "content.edit",
      },
      {
        id: "team",
        title: "Team & roles",
        url: "/dashboard/team" as AppPath,
        icon: ShieldCheck,
        badge: "new",
        requiredPermission: "team.manage",
      },
      {
        id: "audit",
        title: "Audit log",
        url: "/dashboard/audit",
        icon: ScrollText,
        requiredPermission: "audit.view",
      },
      {
        id: "config",
        title: "Config",
        url: "/dashboard/config",
        icon: Settings2,
        requiredPermission: "config.edit",
      },
    ],
  },
];

export function filterSidebarItems(groups: NavGroup[], permissions?: string[]): NavGroup[] {
  if (!permissions || permissions.length === 0) return groups;
  const permSet = new Set(permissions);
  return groups
    .map((group) => ({
      ...group,
      items: group.items.filter((item) => !item.requiredPermission || permSet.has(item.requiredPermission)),
    }))
    .filter((group) => group.items.length > 0);
}
