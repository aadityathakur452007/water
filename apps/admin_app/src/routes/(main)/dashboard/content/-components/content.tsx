import * as React from "react";

import { LayoutTemplate, Save, Sparkles } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Switch } from "@/components/ui/switch";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import { adminPatchServer } from "@/server/admin-api";

type CmsPayload = {
  home_banner_enabled: boolean;
  home_banner_title: string;
  home_banner_subtitle: string;
  home_banner_tone: "info" | "offer" | "warning";
  home_offer_badge: string;
  catalog_container_title: string;
  catalog_container_subtitle: string;
  support_hours_user: string;
};

export function ContentCms() {
  const { data, isLoading, isError, error } = useAdminQuery<CmsPayload>("/v1/admin/content");
  const invalidate = useInvalidateAdmin();

  const [form, setForm] = React.useState<CmsPayload>({
    home_banner_enabled: false,
    home_banner_title: "",
    home_banner_subtitle: "",
    home_banner_tone: "info",
    home_offer_badge: "",
    catalog_container_title: "20L Water Container",
    catalog_container_subtitle: "Pure RO + UV water · Food-grade 20L container",
    support_hours_user: "7 AM – 9 PM",
  });
  const [busy, setBusy] = React.useState(false);

  React.useEffect(() => {
    if (data) setForm(data);
  }, [data]);

  async function save(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    try {
      await adminPatchServer({
        data: { path: "/v1/admin/content", body: form },
      });
      toast.add({
        title: "Content published live",
        description: "Customer app catalog & banner cache updated immediately.",
      });
      invalidate("/v1/admin/content");
    } catch (err) {
      toast.add({ title: "Publish failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="grid gap-6 lg:grid-cols-[1fr_360px]">
      <Card>
        <CardHeader className="border-b">
          <CardTitle className="flex items-center gap-2 text-xl leading-none">
            <LayoutTemplate className="size-5 text-primary" /> App Content & Live Banners
          </CardTitle>
          <CardDescription>
            Update customer home banners, promo badges, 20L jar listing copy, and support hours without releasing an app update.
          </CardDescription>
        </CardHeader>
        <CardContent className="pt-5">
          {isLoading ? (
            <div className="text-sm text-muted-foreground">Loading live CMS values...</div>
          ) : isError ? (
            <div className="text-sm text-destructive">{errorMessage(error)}</div>
          ) : (
            <form onSubmit={save} className="grid gap-5">
              <div className="flex items-center justify-between rounded-lg border px-4 py-3">
                <div>
                  <div className="text-sm font-medium">Show Home Announcement Banner</div>
                  <div className="text-xs text-muted-foreground">Displays a calm highlight card at the top of the Customer Home tab.</div>
                </div>
                <Switch
                  checked={form.home_banner_enabled}
                  onCheckedChange={(checked) => setForm((f) => ({ ...f, home_banner_enabled: checked }))}
                />
              </div>

              <div className="grid gap-3 sm:grid-cols-2">
                <div className="grid gap-1.5">
                  <Label htmlFor="cms-btitle">Banner headline</Label>
                  <Input
                    id="cms-btitle"
                    value={form.home_banner_title}
                    onChange={(e) => setForm((f) => ({ ...f, home_banner_title: e.target.value }))}
                    placeholder="e.g. Zero delivery fee on morning slot"
                    maxLength={120}
                  />
                </div>
                <div className="grid gap-1.5">
                  <Label>Banner tone</Label>
                  <Select
                    value={form.home_banner_tone}
                    onValueChange={(v) => setForm((f) => ({ ...f, home_banner_tone: (v ?? "info") as CmsPayload["home_banner_tone"] }))}
                  >
                    <SelectTrigger>
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      <SelectItem value="info">Info (Calm Ocean Blue)</SelectItem>
                      <SelectItem value="offer">Offer (Mint / Green Highlight)</SelectItem>
                      <SelectItem value="warning">Notice (Warm Amber)</SelectItem>
                    </SelectContent>
                  </Select>
                </div>
              </div>

              <div className="grid gap-1.5">
                <Label htmlFor="cms-bsub">Banner subtitle</Label>
                <Input
                  id="cms-bsub"
                  value={form.home_banner_subtitle}
                  onChange={(e) => setForm((f) => ({ ...f, home_banner_subtitle: e.target.value }))}
                  placeholder="Optional concise detail shown beneath the headline"
                  maxLength={240}
                />
              </div>

              <div className="grid gap-3 sm:grid-cols-2">
                <div className="grid gap-1.5">
                  <Label htmlFor="cms-badge">Product offer pill (optional)</Label>
                  <Input
                    id="cms-badge"
                    value={form.home_offer_badge}
                    onChange={(e) => setForm((f) => ({ ...f, home_offer_badge: e.target.value }))}
                    placeholder="e.g. Best Value · Most Ordered"
                    maxLength={40}
                  />
                </div>
                <div className="grid gap-1.5">
                  <Label htmlFor="cms-hours">Customer support hours</Label>
                  <Input
                    id="cms-hours"
                    value={form.support_hours_user}
                    onChange={(e) => setForm((f) => ({ ...f, support_hours_user: e.target.value }))}
                    placeholder="7 AM – 9 PM"
                    maxLength={60}
                  />
                </div>
              </div>

              <div className="grid gap-3 sm:grid-cols-2">
                <div className="grid gap-1.5">
                  <Label htmlFor="cms-ptitle">20L listing title</Label>
                  <Input
                    id="cms-ptitle"
                    value={form.catalog_container_title}
                    onChange={(e) => setForm((f) => ({ ...f, catalog_container_title: e.target.value }))}
                    required
                    minLength={2}
                    maxLength={80}
                  />
                </div>
                <div className="grid gap-1.5">
                  <Label htmlFor="cms-psub">20L listing subtitle</Label>
                  <Input
                    id="cms-psub"
                    value={form.catalog_container_subtitle}
                    onChange={(e) => setForm((f) => ({ ...f, catalog_container_subtitle: e.target.value }))}
                    maxLength={140}
                  />
                </div>
              </div>

              <div className="flex justify-end">
                <Button type="submit" disabled={busy}>
                  <Save className="size-4" /> {busy ? "Publishing..." : "Publish live changes"}
                </Button>
              </div>
            </form>
          )}
        </CardContent>
      </Card>

      <Card className="h-fit">
        <CardHeader className="border-b">
          <CardTitle className="flex items-center gap-2 text-base">
            <Sparkles className="size-4 text-primary" /> Customer App Preview
          </CardTitle>
          <CardDescription>Live approximation of what customers see on Home.</CardDescription>
        </CardHeader>
        <CardContent className="flex flex-col gap-4 pt-4">
          {form.home_banner_enabled && form.home_banner_title.trim() ? (
            <div
              className={`rounded-xl border p-3.5 text-sm ${
                form.home_banner_tone === "offer"
                  ? "border-emerald-500/40 bg-emerald-500/10"
                  : form.home_banner_tone === "warning"
                    ? "border-amber-500/40 bg-amber-500/10"
                    : "border-sky-500/40 bg-sky-500/10"
              }`}
            >
              <div className="font-semibold">{form.home_banner_title}</div>
              {form.home_banner_subtitle && (
                <div className="mt-1 text-xs text-muted-foreground">{form.home_banner_subtitle}</div>
              )}
            </div>
          ) : (
            <div className="rounded-xl border border-dashed p-3.5 text-xs text-muted-foreground">
              Home banner is currently hidden.
            </div>
          )}

          <div className="rounded-xl border bg-card p-4 shadow-xs">
            <div className="flex items-center justify-between gap-2">
              <div className="font-semibold">{form.catalog_container_title || "20L Water Container"}</div>
              {form.home_offer_badge.trim() && <Badge variant="secondary">{form.home_offer_badge}</Badge>}
            </div>
            <div className="mt-1 text-xs text-muted-foreground">
              {form.catalog_container_subtitle || "Pure RO + UV water · Food-grade 20L container"}
            </div>
          </div>

          <div className="text-xs text-muted-foreground">
            Support hours shown in app: <span className="font-medium text-foreground">{form.support_hours_user}</span>
          </div>
        </CardContent>
      </Card>
    </div>
  );
}
