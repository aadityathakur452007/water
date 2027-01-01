import * as React from "react";

import { useNavigate } from "@tanstack/react-router";

import { ArrowRight, Eye, EyeOff, Loader2, ShieldCheck } from "lucide-react";

import { Button } from "@/components/ui/button";
import { Field, FieldDescription, FieldGroup, FieldLabel } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { toast } from "@/components/ui/toast";
import { loginVendorVerifyServer } from "@/server/vendor-session";

/**
 * Vendor phone + access-code login — accounts are admin-created, so there is
 * no OTP step and no signup link. Error copy stays generic (no oracle for
 * valid phones vs codes); 429 names the wait.
 */
export function VendorLoginForm() {
  const navigate = useNavigate();
  const [phone, setPhone] = React.useState("+91 ");
  const [code, setCode] = React.useState("");
  const [showCode, setShowCode] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    const normalized = normalizePhone(phone);
    if (!normalized) {
      setError("Enter a valid 10-digit Indian mobile number.");
      return;
    }
    if (code.trim().length < 4) {
      setError("Enter the access code issued by your admin.");
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const result = await loginVendorVerifyServer({ data: { phone: normalized, code: code.trim() } });
      if (!result.ok) {
        if (result.status === 429) {
          setError("Too many attempts — wait a moment and try again.");
        } else if (result.status === 409) {
          setError("Too many active devices on this number — contact admin.");
        } else if (result.status === 0) {
          setError(result.message);
        } else {
          setError("Invalid phone or access code.");
        }
        return;
      }
      toast.add({ title: "Signed in", description: "Today's route is ready." });
      await navigate({ to: "/vendor", replace: true });
    } catch (e) {
      setError(e instanceof Error ? e.message : "Sign-in failed.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <form noValidate onSubmit={(e) => void onSubmit(e)} className="flex flex-col gap-4">
      <FieldGroup className="gap-4">
        <Field className="gap-1.5">
          <FieldLabel htmlFor="vendor-phone">Phone number</FieldLabel>
          <Input
            id="vendor-phone"
            value={phone}
            onChange={(e) => {
              const digits = e.target.value.replace(/\D/g, "");
              const clean = digits.length > 10 && digits.startsWith("91") ? digits.slice(-10) : digits.slice(0, 10);
              setPhone(clean ? `+91 ${clean}` : "+91 ");
            }}
            inputMode="numeric"
            autoComplete="tel"
            placeholder="+91 98XXX XXXXX"
            className="tabular-nums"
          />
          <FieldDescription>Use the 10-digit mobile number registered by your admin.</FieldDescription>
        </Field>
        <Field className="gap-1.5">
          <FieldLabel htmlFor="vendor-code">Access code</FieldLabel>
          <div className="relative">
            <Input
              id="vendor-code"
              type={showCode ? "text" : "password"}
              value={code}
              onChange={(e) => setCode(e.target.value)}
              autoComplete="one-time-code"
              placeholder="Issued by admin"
              className="pr-10 tabular-nums"
            />
            <button
              type="button"
              onClick={() => setShowCode((s) => !s)}
              aria-label={showCode ? "Hide access code" : "Show access code"}
              className="absolute inset-y-0 right-0 flex w-11 min-h-11 items-center justify-center text-muted-foreground hover:text-foreground focus-visible:outline-2 focus-visible:outline-ring"
            >
              {showCode ? <EyeOff className="size-4" aria-hidden /> : <Eye className="size-4" aria-hidden />}
            </button>
          </div>
          <FieldDescription>Forgot your code? Request a new one from your admin.</FieldDescription>
        </Field>
        {error ? (
          <div role="alert" className="flex flex-col gap-1.5 rounded-md bg-destructive/10 px-3 py-2">
            <p className="font-medium text-destructive text-xs">{error}</p>
            <a
              href="https://wa.me/917828442476?text=Hello%20Admin%2C%20I%20need%20help%20signing%20in%20to%20my%20vendor%20account."
              target="_blank"
              rel="noreferrer"
              className="font-medium text-destructive text-xs underline hover:opacity-80"
            >
              Contact Admin on WhatsApp
            </a>
          </div>
        ) : null}
      </FieldGroup>
      <Button className="w-full" type="submit" disabled={busy}>
        {busy ? <Loader2 className="animate-spin" aria-hidden /> : null}
        {busy ? "Checking…" : "Sign in"}
        <ArrowRight aria-hidden />
      </Button>
      <div className="flex flex-col items-center justify-center gap-1.5 text-center text-muted-foreground text-xs">
        <a
          href="https://wa.me/917828442476?text=Hello%20Admin%2C%20I%20need%20vendor%20support."
          target="_blank"
          rel="noreferrer"
          className="text-primary underline hover:opacity-80"
        >
          Need help? Contact Admin on WhatsApp
        </a>
        <p className="flex items-center gap-1">
          <ShieldCheck className="size-3.5" aria-hidden />
          Private vendor session · only your agency data is shown
        </p>
      </div>
    </form>
  );
}

function normalizePhone(input: string): string | null {
  const digits = input.replace(/\D/g, "");
  const last10 = digits.slice(-10);
  if (last10.length !== 10 || !/^[6-9]/.test(last10)) return null;
  return `+91${last10}`;
}
