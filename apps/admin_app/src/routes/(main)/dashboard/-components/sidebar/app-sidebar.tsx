import { Link } from "@tanstack/react-router";

import { Command } from "lucide-react";
import { useShallow } from "zustand/react/shallow";

import {
  Sidebar,
  SidebarContent,
  SidebarFooter,
  SidebarHeader,
  SidebarMenu,
  SidebarMenuButton,
  SidebarMenuItem,
} from "@/components/ui/sidebar";
import { APP_CONFIG } from "@/config/app-config";
import { filterSidebarItems, sidebarItems } from "@/navigation/sidebar/sidebar-items";
import type { CurrentAdminUser } from "@/server/admin-api";
import { usePreferencesStore } from "@/stores/preferences/preferences-provider";

import { NavMain } from "./nav-main";
import { NavUser } from "./nav-user";
import { SupportCard } from "./support-card";

interface AppSidebarProps extends React.ComponentProps<typeof Sidebar> {
  currentUser?: CurrentAdminUser;
}

export function AppSidebar({ currentUser, ...props }: AppSidebarProps) {
  const { sidebarVariant, sidebarCollapsible, isSynced } = usePreferencesStore(
    useShallow((s) => ({
      sidebarVariant: s.values.sidebar_variant,
      sidebarCollapsible: s.values.sidebar_collapsible,
      isSynced: s.isSynced,
    })),
  );

  const variant = isSynced ? sidebarVariant : props.variant;
  const collapsible = isSynced ? sidebarCollapsible : props.collapsible;

  const user = currentUser ?? {
    id: "admin",
    phone: "",
    name: "Admin",
    role: "admin",
  };

  return (
    <Sidebar {...props} variant={variant} collapsible={collapsible}>
      <SidebarHeader>
        <SidebarMenu>
          <SidebarMenuItem>
            <SidebarMenuButton render={<Link to="/dashboard/default" />}>
              <Command />
              <span className="font-semibold text-base">{APP_CONFIG.name}</span>
            </SidebarMenuButton>
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarHeader>
      <SidebarContent>
        <NavMain items={filterSidebarItems(sidebarItems, user.permissions)} />
      </SidebarContent>
      <SidebarFooter>
        <SupportCard />
        <NavUser user={user} />
      </SidebarFooter>
    </Sidebar>
  );
}
