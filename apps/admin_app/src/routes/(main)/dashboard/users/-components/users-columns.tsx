import type { ColumnDef } from "@tanstack/react-table";
import { Subscribe } from "@tanstack/react-table";

import { cn } from "cn";
import { Ban, Eye, MoreHorizontal, Truck, Undo2 } from "lucide-react";

import { Avatar, AvatarBadge, AvatarFallback } from "@/components/ui/avatar";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Checkbox } from "@/components/ui/checkbox";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import type { DataTableFeatures } from "@/lib/data-table-features";
import { getInitials } from "@/lib/utils";

import { statusMeta, type UserRow } from "./data";

type UsersMeta = {
  openDetail: (user: UserRow) => void;
  toggleSuspend: (user: UserRow) => void;
  assignVendor: (user: UserRow) => void;
};

function metaOf(table: { options: { meta?: unknown } }): UsersMeta {
  return (
    ((table.options.meta ?? {}) as { shodasha?: UsersMeta }).shodasha ?? {
      openDetail: () => undefined,
      toggleSuspend: () => undefined,
      assignVendor: () => undefined,
    }
  );
}

function RoleCell({ role }: { role: string }) {
  return <span className="whitespace-nowrap">{role}</span>;
}

function StatusBadge({ status }: { status: UserRow["status"] }) {
  const meta = statusMeta[status];

  return (
    <Badge className={cn("gap-1.5 border px-2 py-1 font-medium", meta.badgeClass)} variant="outline">
      <span className={cn("size-1.5 rounded-full", meta.dotClass)} />
      {status}
    </Badge>
  );
}

function getAvatarTone(name: string) {
  const tones = [
    "[&_[data-slot=avatar-fallback]]:bg-amber-100 [&_[data-slot=avatar-fallback]]:text-amber-700 after:border-amber-200 dark:[&_[data-slot=avatar-fallback]]:bg-amber-500/15 dark:[&_[data-slot=avatar-fallback]]:text-amber-300 dark:after:border-amber-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-orange-100 [&_[data-slot=avatar-fallback]]:text-orange-700 after:border-orange-200 dark:[&_[data-slot=avatar-fallback]]:bg-orange-500/15 dark:[&_[data-slot=avatar-fallback]]:text-orange-300 dark:after:border-orange-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-rose-100 [&_[data-slot=avatar-fallback]]:text-rose-700 after:border-rose-200 dark:[&_[data-slot=avatar-fallback]]:bg-rose-500/15 dark:[&_[data-slot=avatar-fallback]]:text-rose-300 dark:after:border-rose-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-pink-100 [&_[data-slot=avatar-fallback]]:text-pink-700 after:border-pink-200 dark:[&_[data-slot=avatar-fallback]]:bg-pink-500/15 dark:[&_[data-slot=avatar-fallback]]:text-pink-300 dark:after:border-pink-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-fuchsia-100 [&_[data-slot=avatar-fallback]]:text-fuchsia-700 after:border-fuchsia-200 dark:[&_[data-slot=avatar-fallback]]:bg-fuchsia-500/15 dark:[&_[data-slot=avatar-fallback]]:text-fuchsia-300 dark:after:border-fuchsia-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-purple-100 [&_[data-slot=avatar-fallback]]:text-purple-700 after:border-purple-200 dark:[&_[data-slot=avatar-fallback]]:bg-purple-500/15 dark:[&_[data-slot=avatar-fallback]]:text-purple-300 dark:after:border-purple-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-violet-100 [&_[data-slot=avatar-fallback]]:text-violet-700 after:border-violet-200 dark:[&_[data-slot=avatar-fallback]]:bg-violet-500/15 dark:[&_[data-slot=avatar-fallback]]:text-violet-300 dark:after:border-violet-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-indigo-100 [&_[data-slot=avatar-fallback]]:text-indigo-700 after:border-indigo-200 dark:[&_[data-slot=avatar-fallback]]:bg-indigo-500/15 dark:[&_[data-slot=avatar-fallback]]:text-indigo-300 dark:after:border-indigo-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-sky-100 [&_[data-slot=avatar-fallback]]:text-sky-700 after:border-sky-200 dark:[&_[data-slot=avatar-fallback]]:bg-sky-500/15 dark:[&_[data-slot=avatar-fallback]]:text-sky-300 dark:after:border-sky-500/20",
    "[&_[data-slot=avatar-fallback]]:bg-emerald-100 [&_[data-slot=avatar-fallback]]:text-emerald-700 after:border-emerald-200 dark:[&_[data-slot=avatar-fallback]]:bg-emerald-500/15 dark:[&_[data-slot=avatar-fallback]]:text-emerald-300 dark:after:border-emerald-500/20",
  ];

  return tones[name.length % tones.length];
}
function getStatusBadge(status: UserRow["status"]) {
  if (status === "Active") {
    return {
      className: "bg-green-600 text-green-950 [&>svg]:text-white",
      icon: Undo2,
    };
  }

  if (status === "Pending KYC" || status === "Restricted") {
    return {
      className: "bg-amber-500 text-amber-950",
      icon: Ban,
    };
  }

  return {
    className: "bg-destructive",
    icon: null,
  };
}

function AvatarCell({ status, name }: { status: UserRow["status"]; name: string }) {
  const badge = getStatusBadge(status);
  const BadgeIcon = badge.icon;

  return (
    <Avatar size="lg" className={cn("font-medium", getAvatarTone(name))}>
      <AvatarFallback>{getInitials(name)}</AvatarFallback>
      <AvatarBadge className={badge.className}>{BadgeIcon ? <BadgeIcon /> : null}</AvatarBadge>
    </Avatar>
  );
}

export const usersColumns: ColumnDef<DataTableFeatures, UserRow>[] = [
  {
    id: "select",
    header: ({ table }) => (
      <div className="flex items-center justify-center">
        <Subscribe source={table.atoms.rowSelection}>
          {() => (
            <Checkbox
              aria-label="Select all users"
              checked={table.getIsAllPageRowsSelected()}
              indeterminate={!table.getIsAllPageRowsSelected() && table.getIsSomePageRowsSelected()}
              onCheckedChange={(value) => table.toggleAllPageRowsSelected(value)}
            />
          )}
        </Subscribe>
      </div>
    ),
    cell: ({ row }) => (
      <div className="flex items-center justify-center">
        <Subscribe source={row.table.atoms.rowSelection} selector={(selection) => Boolean(selection?.[row.id])}>
          {(checked) => (
            <Checkbox
              aria-label={`Select ${row.original.name}`}
              checked={checked}
              onCheckedChange={(value) => row.toggleSelected(value)}
            />
          )}
        </Subscribe>
      </div>
    ),
    enableHiding: false,
    enableSorting: false,
  },
  {
    id: "search",
    accessorFn: (row) => `${row.name} ${row.email}`,
    filterFn: "includesString",
    enableHiding: true,
  },
  {
    accessorKey: "name",
    header: "User",
    cell: ({ row }) => (
      <div className="flex items-center gap-3">
        <AvatarCell status={row.original.status} name={row.original.name} />
        <div className="min-w-0">
          <div className="truncate font-medium text-foreground text-sm">{row.original.name}</div>
          <div className="truncate text-muted-foreground text-sm">{row.original.email}</div>
        </div>
      </div>
    ),
  },
  {
    accessorKey: "role",
    header: "Role",
    filterFn: "equalsString",
    cell: ({ row }) => <RoleCell role={row.original.role} />,
  },
  {
    accessorKey: "source",
    header: "Origin",
    filterFn: "equalsString",
    cell: ({ row }) => {
      if (row.original.source === "Deleted") {
        const paise = row.original.deletedEarningsPaise ?? 0;
        const orders = row.original.deletedOrders ?? 0;
        return (
          <div className="flex flex-col items-start gap-1">
            <Badge variant="outline" className="border-border bg-muted/50 font-normal text-muted-foreground text-xs">
              Deleted account
            </Badge>
            <span className="text-muted-foreground text-xs tabular-nums">
              {`₹${Math.round(paise / 100)} earned · ${orders} order${orders === 1 ? "" : "s"}`}
            </span>
          </div>
        );
      }
      if (row.original.role !== "Customer") {
        return <span className="text-muted-foreground text-xs">—</span>;
      }
      if (row.original.source === "Vendor-added") {
        return (
          <div className="flex flex-col items-start gap-1">
            <Badge
              variant="outline"
              className={
                row.original.isOfflineCustomer
                  ? "border-amber-500/30 bg-amber-500/10 font-normal text-amber-700 text-xs dark:text-amber-300"
                  : "border-sky-500/30 bg-sky-500/10 font-normal text-sky-700 text-xs dark:text-sky-300"
              }
            >
              {row.original.isOfflineCustomer ? "Vendor · Offline" : "Vendor · App"}
            </Badge>
            {row.original.createdByVendorName ? (
              <span className="text-muted-foreground text-xs">{`by ${row.original.createdByVendorName}`}</span>
            ) : null}
          </div>
        );
      }
      return (
        <Badge variant="outline" className="font-normal text-muted-foreground text-xs">
          App signup
        </Badge>
      );
    },
  },
  {
    id: "assignedVendor",
    header: "Assigned Vendor",
    cell: ({ row }) => {
      const vName = row.original.assigned_vendor_name;
      const rPaise = row.original.custom_refill_paise;
      const cPaise = row.original.custom_container_paise;
      if (!vName) {
        return <span className="text-muted-foreground text-xs">—</span>;
      }
      return (
        <div className="flex flex-col items-start gap-1">
          <Badge variant="outline" className="gap-1 font-normal text-xs">
            <Truck className="size-3" />
            {vName}
          </Badge>
          {rPaise != null ? (
            <span className="text-emerald-600 text-xs tabular-nums">
              {`Custom: ₹${Math.round(rPaise / 100)} / ₹${Math.round((cPaise ?? 3000) / 100)}`}
            </span>
          ) : null}
        </div>
      );
    },
  },
  {
    accessorKey: "status",
    header: "Status",
    filterFn: "equalsString",
    cell: ({ row }) => <StatusBadge status={row.original.status} />,
  },
  {
    id: "joinedDate",
    accessorFn: (row) => row.joinedDate,
    header: "Joined date",
    cell: ({ row }) => <div className="text-foreground text-sm">{row.original.joinedDate}</div>,
  },
  {
    id: "actions",
    header: () => <div className="text-right">Actions</div>,
    cell: ({ row }) => {
      const meta = metaOf(row.table);
      const blocked = row.original.status === "Suspended" || row.original.status === "Restricted";
      return (
        <div className="text-right">
          <DropdownMenu>
            <DropdownMenuTrigger
              render={
                <Button
                  aria-label={`Open actions for ${row.original.name}`}
                  className="size-8 rounded-md text-muted-foreground hover:bg-muted/50"
                  size="icon-sm"
                  variant="ghost"
                />
              }
            >
              <MoreHorizontal className="size-4" />
            </DropdownMenuTrigger>
            <DropdownMenuContent align="end">
              <DropdownMenuGroup>
                <DropdownMenuItem onClick={() => meta.openDetail(row.original)}>
                  <Eye /> View profile
                </DropdownMenuItem>
                {row.original.role === "Customer" && row.original.source !== "Deleted" && (
                  <DropdownMenuItem onClick={() => meta.assignVendor(row.original)}>
                    <Truck /> Assign vendor
                  </DropdownMenuItem>
                )}
              </DropdownMenuGroup>
              {row.original.source !== "Deleted" && (
                <>
                  <DropdownMenuSeparator />
                  <DropdownMenuGroup>
                    <DropdownMenuItem variant="destructive" onClick={() => meta.toggleSuspend(row.original)}>
                      {blocked ? <Undo2 /> : <Ban />}
                      {blocked ? "Unblock user" : "Block user"}
                    </DropdownMenuItem>
                  </DropdownMenuGroup>
                </>
              )}
            </DropdownMenuContent>
          </DropdownMenu>
        </div>
      );
    },
    enableHiding: false,
    enableSorting: false,
  },
];
