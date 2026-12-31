import * as React from "react";

import { Bell, Send } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Textarea } from "@/components/ui/textarea";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import { dateTime } from "@/lib/money";
import { adminPostServer } from "@/server/admin-api";

type BroadcastRow = {
  id: string;
  title: string;
  body: string;
  kind: "announcement" | "offer" | "alert";
  audience: "user" | "vendor" | "rider" | "all";
  recipient_count: number;
  created_by: string;
  created_at: string;
};

export function NotificationsCenter() {
  const { data, isLoading, isError, error } = useAdminQuery<{ data: BroadcastRow[] }>("/v1/admin/notifications/broadcasts");
  const invalidate = useInvalidateAdmin();

  const [title, setTitle] = React.useState("");
  const [body, setBody] = React.useState("");
  const [kind, setKind] = React.useState<BroadcastRow["kind"]>("announcement");
  const [audience, setAudience] = React.useState<BroadcastRow["audience"]>("user");
  const [busy, setBusy] = React.useState(false);

  const history = data?.data ?? [];

  async function sendBroadcast(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    try {
      const res = (await adminPostServer({
        data: {
          path: "/v1/admin/notifications/broadcast",
          body: { title: title.trim(), body: body.trim(), kind, audience },
        },
      })) as unknown as BroadcastRow;
      toast.add({
        title: "Broadcast delivered",
        description: `Sent "${res.title ?? title.trim()}" to ${res.recipient_count ?? 0} active accounts.`,
      });
      setTitle("");
      setBody("");
      invalidate("/v1/admin/notifications/broadcasts");
    } catch (err) {
      toast.add({ title: "Send failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="grid gap-6 lg:grid-cols-[400px_1fr]">
      <Card>
        <CardHeader className="border-b">
          <CardTitle className="flex items-center gap-2 text-xl leading-none">
            <Bell className="size-5 text-primary" /> Send Broadcast
          </CardTitle>
          <CardDescription>
            Send offers, service updates, or urgent alerts straight to customer, vendor, or rider inboxes.
          </CardDescription>
        </CardHeader>
        <CardContent className="pt-4">
          <form onSubmit={sendBroadcast} className="grid gap-4">
            <div className="grid grid-cols-2 gap-3">
              <div className="grid gap-1.5">
                <Label>Category</Label>
                <Select value={kind} onValueChange={(v) => setKind((v ?? "announcement") as BroadcastRow["kind"])}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="announcement">Announcement</SelectItem>
                    <SelectItem value="offer">Offer / Promo</SelectItem>
                    <SelectItem value="alert">Service Alert</SelectItem>
                  </SelectContent>
                </Select>
              </div>
              <div className="grid gap-1.5">
                <Label>Audience</Label>
                <Select value={audience} onValueChange={(v) => setAudience((v ?? "user") as BroadcastRow["audience"])}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="user">Customers only</SelectItem>
                    <SelectItem value="vendor">Vendors only</SelectItem>
                    <SelectItem value="rider">Riders only</SelectItem>
                    <SelectItem value="all">Everyone (All apps)</SelectItem>
                  </SelectContent>
                </Select>
              </div>
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="bc-title">Headline</Label>
              <Input
                id="bc-title"
                placeholder="e.g. Zero delivery fee this Sunday"
                value={title}
                onChange={(e) => setTitle(e.target.value)}
                required
                minLength={3}
                maxLength={120}
              />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="bc-body">Message</Label>
              <Textarea
                id="bc-body"
                rows={4}
                placeholder="Write a clear, concise update users can act on..."
                value={body}
                onChange={(e) => setBody(e.target.value)}
                required
                minLength={4}
                maxLength={500}
              />
            </div>
            <Button type="submit" disabled={busy} className="w-full">
              <Send className="size-4" /> {busy ? "Sending..." : "Send notification now"}
            </Button>
          </form>
        </CardContent>
      </Card>

      <Card>
        <CardHeader className="border-b">
          <CardTitle className="text-xl leading-none">Broadcast History</CardTitle>
          <CardDescription>Every campaign sent from this console with live recipient count.</CardDescription>
        </CardHeader>
        <CardContent className="px-0">
          {isLoading ? (
            <div className="p-6 text-sm text-muted-foreground">Loading history...</div>
          ) : isError ? (
            <div className="p-6 text-sm text-destructive">{errorMessage(error)}</div>
          ) : history.length === 0 ? (
            <div className="p-6 text-sm text-muted-foreground">No announcements sent yet.</div>
          ) : (
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>Sent</TableHead>
                  <TableHead>Type</TableHead>
                  <TableHead>Audience</TableHead>
                  <TableHead>Message</TableHead>
                  <TableHead className="text-right">Recipients</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {history.map((row) => (
                  <TableRow key={row.id}>
                    <TableCell className="whitespace-nowrap text-xs text-muted-foreground">
                      {dateTime(row.created_at)}
                    </TableCell>
                    <TableCell>
                      <Badge variant={row.kind === "alert" ? "destructive" : row.kind === "offer" ? "default" : "secondary"}>
                        {row.kind}
                      </Badge>
                    </TableCell>
                    <TableCell className="capitalize">{row.audience}</TableCell>
                    <TableCell>
                      <div className="font-medium">{row.title}</div>
                      <div className="line-clamp-2 text-xs text-muted-foreground">{row.body}</div>
                    </TableCell>
                    <TableCell className="text-right font-medium tabular-nums">{row.recipient_count}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          )}
        </CardContent>
      </Card>
    </div>
  );
}
