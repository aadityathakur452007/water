import * as React from "react";

import { Plus, ShieldCheck } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Checkbox } from "@/components/ui/checkbox";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Switch } from "@/components/ui/switch";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import { dateTime, phoneMasked } from "@/lib/money";
import { adminPatchServer, adminPostServer } from "@/server/admin-api";

type TeamMember = {
  id: string;
  name: string;
  phone: string;
  suspended: boolean;
  created_at: string;
  admin_role: "super_admin" | "ops" | "finance" | "viewer";
  grant: string[];
  revoke: string[];
  permissions: string[];
};

type TeamResponse = {
  data: TeamMember[];
  presets: Record<string, { label: string; permissions: string[] }>;
  all_permissions: string[];
};

const PERM_LABELS: Record<string, string> = {
  "users.view": "View users, vendors & orders",
  "users.manage": "Verify, suspend, password reset & assign customers",
  "vendors.manage": "Create/verify vendors, edit vendor capacity & rates",
  "ops.dispatch": "Dispatch routes, assign orders, returns, quality & zones",
  "finance.view": "View payments, payouts, custody & ledger",
  "refunds.act": "Approve refunds, payouts, write-offs & day close",
  "reports.export": "Download CSV business reports",
  "notifications.send": "Send broadcast notifications & offers",
  "content.edit": "Edit home banner, offer badge & catalog copy",
  "config.edit": "Edit system config & margins",
  "audit.view": "View & export audit log",
  "team.manage": "Manage admin team roles & permissions",
};

const ROLE_OPTIONS: Array<{ value: TeamMember["admin_role"]; label: string }> = [
  { value: "super_admin", label: "Super Admin" },
  { value: "ops", label: "Operations Lead" },
  { value: "finance", label: "Finance & Accounts" },
  { value: "viewer", label: "Read-Only Analyst" },
];

export function Team() {
  const { data, isLoading, isError, error } = useAdminQuery<TeamResponse>("/v1/admin/team");
  const invalidate = useInvalidateAdmin();

  const [addOpen, setAddOpen] = React.useState(false);
  const [editMember, setEditMember] = React.useState<TeamMember | null>(null);

  const [name, setName] = React.useState("");
  const [phone, setPhone] = React.useState("");
  const [role, setRole] = React.useState<TeamMember["admin_role"]>("ops");
  const [grant, setGrant] = React.useState<string[]>([]);
  const [revoke, setRevoke] = React.useState<string[]>([]);
  const [suspended, setSuspended] = React.useState(false);
  const [busy, setBusy] = React.useState(false);

  const members = data?.data ?? [];
  const presets = data?.presets ?? {};
  const allPerms = data?.all_permissions ?? Object.keys(PERM_LABELS);

  function openAdd() {
    setName("");
    setPhone("");
    setRole("ops");
    setGrant([]);
    setRevoke([]);
    setSuspended(false);
    setAddOpen(true);
  }

  function openEdit(m: TeamMember) {
    setEditMember(m);
    setName(m.name);
    setRole(m.admin_role);
    setGrant(m.grant ?? []);
    setRevoke(m.revoke ?? []);
    setSuspended(m.suspended);
  }

  function togglePerm(perm: string) {
    const presetSet = new Set(presets[role]?.permissions ?? []);
    const isPreset = presetSet.has(perm);
    const currentlyChecked = isPreset ? !revoke.includes(perm) : grant.includes(perm);

    if (isPreset) {
      setRevoke((prev) => (currentlyChecked ? [...prev, perm] : prev.filter((p) => p !== perm)));
    } else {
      setGrant((prev) => (currentlyChecked ? prev.filter((p) => p !== perm) : [...prev, perm]));
    }
  }

  function isChecked(perm: string): boolean {
    const presetSet = new Set(presets[role]?.permissions ?? []);
    return presetSet.has(perm) ? !revoke.includes(perm) : grant.includes(perm);
  }

  async function submitCreate(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    try {
      await adminPostServer({
        data: {
          path: "/v1/admin/team",
          body: { name: name.trim(), phone: phone.trim(), admin_role: role, grant, revoke },
        },
      });
      toast.add({ title: "Team member added", description: `${name.trim()} now has ${role.replace("_", " ")} access.` });
      setAddOpen(false);
      invalidate("/v1/admin/team");
    } catch (err) {
      toast.add({ title: "Could not add member", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  async function submitEdit(e: React.FormEvent) {
    e.preventDefault();
    if (!editMember) return;
    setBusy(true);
    try {
      await adminPatchServer({
        data: {
          path: `/v1/admin/team/${editMember.id}`,
          body: { name: name.trim(), admin_role: role, grant, revoke, suspended },
        },
      });
      toast.add({ title: "Permissions updated", description: `Saved access rules for ${name.trim()}.` });
      setEditMember(null);
      invalidate("/v1/admin/team");
    } catch (err) {
      toast.add({ title: "Update failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  const permissionChecklist = (
    <div className="grid max-h-60 gap-2 overflow-y-auto rounded-lg border p-3">
      {allPerms.map((perm) => {
        const presetSet = new Set(presets[role]?.permissions ?? []);
        const checked = isChecked(perm);
        const overridden = (presetSet.has(perm) && !checked) || (!presetSet.has(perm) && checked);
        return (
          <label key={perm} className="flex cursor-pointer items-start gap-2.5 text-sm">
            <Checkbox checked={checked} onCheckedChange={() => togglePerm(perm)} className="mt-0.5" />
            <div className="flex-1 leading-tight">
              <span className="font-medium">{PERM_LABELS[perm] ?? perm}</span>
              <div className="flex items-center gap-2 text-xs text-muted-foreground">
                <code>{perm}</code>
                {overridden && <Badge variant="outline">Override</Badge>}
              </div>
            </div>
          </label>
        );
      })}
    </div>
  );

  return (
    <div className="flex flex-col gap-6">
      <Card>
        <CardHeader className="flex flex-row items-center justify-between gap-4 border-b">
          <div>
            <CardTitle className="flex items-center gap-2 text-xl leading-none">
              <ShieldCheck className="size-5 text-primary" /> Team & Roles
            </CardTitle>
            <CardDescription>
              Control which team members can view data, dispatch orders, issue refunds, edit banners, or manage billing.
            </CardDescription>
          </div>
          <Button size="sm" onClick={openAdd}>
            <Plus className="size-4" /> Add admin
          </Button>
        </CardHeader>
        <CardContent className="px-0">
          {isLoading ? (
            <div className="p-6 text-sm text-muted-foreground">Loading admin team...</div>
          ) : isError ? (
            <div className="p-6 text-sm text-destructive">{errorMessage(error)}</div>
          ) : (
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>Member</TableHead>
                  <TableHead>Phone</TableHead>
                  <TableHead>Role</TableHead>
                  <TableHead>Effective Access</TableHead>
                  <TableHead>Status</TableHead>
                  <TableHead>Added</TableHead>
                  <TableHead className="text-right">Action</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {members.map((m) => (
                  <TableRow key={m.id}>
                    <TableCell className="font-medium">{m.name}</TableCell>
                    <TableCell className="tabular-nums text-muted-foreground">{phoneMasked(m.phone)}</TableCell>
                    <TableCell>
                      <Badge variant={m.admin_role === "super_admin" ? "default" : "secondary"}>
                        {presets[m.admin_role]?.label ?? m.admin_role}
                      </Badge>
                    </TableCell>
                    <TableCell className="text-xs text-muted-foreground">
                      {m.permissions.length} permissions
                      {(m.grant.length > 0 || m.revoke.length > 0) && (
                        <span className="ml-1.5 text-amber-600 dark:text-amber-400">
                          (+{m.grant.length} / -{m.revoke.length})
                        </span>
                      )}
                    </TableCell>
                    <TableCell>
                      <Badge variant={m.suspended ? "destructive" : "outline"}>
                        {m.suspended ? "Suspended" : "Active"}
                      </Badge>
                    </TableCell>
                    <TableCell className="text-xs text-muted-foreground">{dateTime(m.created_at)}</TableCell>
                    <TableCell className="text-right">
                      <Button size="sm" variant="outline" onClick={() => openEdit(m)}>
                        Edit access
                      </Button>
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          )}
        </CardContent>
      </Card>

      <Dialog open={addOpen} onOpenChange={setAddOpen}>
        <DialogContent className="sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>Add Admin Team Member</DialogTitle>
            <DialogDescription>Choose a role preset and customize exact permissions.</DialogDescription>
          </DialogHeader>
          <form onSubmit={submitCreate} className="grid gap-4">
            <div className="grid gap-3 sm:grid-cols-2">
              <div className="grid gap-1.5">
                <Label htmlFor="tm-name">Full name</Label>
                <Input id="tm-name" value={name} onChange={(e) => setName(e.target.value)} required minLength={2} />
              </div>
              <div className="grid gap-1.5">
                <Label htmlFor="tm-phone">Mobile (+91...)</Label>
                <Input id="tm-phone" value={phone} onChange={(e) => setPhone(e.target.value)} placeholder="+9198..." required />
              </div>
            </div>
            <div className="grid gap-1.5">
              <Label>Role preset</Label>
              <Select
                value={role}
                onValueChange={(v) => {
                  const next = (v ?? "ops") as TeamMember["admin_role"];
                  setRole(next);
                  setGrant([]);
                  setRevoke([]);
                }}
              >
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {ROLE_OPTIONS.map((o) => (
                    <SelectItem key={o.value} value={o.value}>
                      {o.label}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
            <div className="grid gap-1.5">
              <Label>Permission checklist</Label>
              {permissionChecklist}
            </div>
            <DialogFooter>
              <Button type="button" variant="outline" onClick={() => setAddOpen(false)}>
                Cancel
              </Button>
              <Button type="submit" disabled={busy}>
                {busy ? "Creating..." : "Create team member"}
              </Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>

      <Dialog open={editMember !== null} onOpenChange={(o) => !o && setEditMember(null)}>
        <DialogContent className="sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>Edit Access — {editMember?.name}</DialogTitle>
            <DialogDescription>Updating a role immediately revokes their active session to enforce new rules.</DialogDescription>
          </DialogHeader>
          <form onSubmit={submitEdit} className="grid gap-4">
            <div className="grid gap-3 sm:grid-cols-2">
              <div className="grid gap-1.5">
                <Label htmlFor="ed-name">Name</Label>
                <Input id="ed-name" value={name} onChange={(e) => setName(e.target.value)} required minLength={2} />
              </div>
              <div className="grid gap-1.5">
                <Label>Role preset</Label>
                <Select
                  value={role}
                  onValueChange={(v) => {
                    const next = (v ?? "ops") as TeamMember["admin_role"];
                    setRole(next);
                    setGrant([]);
                    setRevoke([]);
                  }}
                >
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {ROLE_OPTIONS.map((o) => (
                      <SelectItem key={o.value} value={o.value}>
                        {o.label}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </div>
            </div>
            <div className="flex items-center justify-between rounded-lg border px-3 py-2">
              <div>
                <div className="text-sm font-medium">Suspend admin access</div>
                <div className="text-xs text-muted-foreground">Blocks sign-in and revokes all active tokens.</div>
              </div>
              <Switch checked={suspended} onCheckedChange={setSuspended} />
            </div>
            <div className="grid gap-1.5">
              <Label>Permission checklist</Label>
              {permissionChecklist}
            </div>
            <DialogFooter>
              <Button type="button" variant="outline" onClick={() => setEditMember(null)}>
                Cancel
              </Button>
              <Button type="submit" disabled={busy}>
                {busy ? "Saving..." : "Save access"}
              </Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>
    </div>
  );
}
