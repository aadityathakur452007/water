import { MessageCircle } from "lucide-react";

import { Button } from "@/components/ui/button";

export function WhatsAppAdminButton() {
  return (
    <Button
      variant="outline"
      size="sm"
      className="inline-flex min-h-11 items-center gap-1.5 border-emerald-500/40 bg-emerald-50/50 text-emerald-600 text-xs hover:bg-emerald-100/50 md:h-8 md:min-h-8 dark:bg-emerald-950/20 dark:text-emerald-400"
      render={
        <a href="https://wa.me/917828442476" target="_blank" rel="noreferrer" aria-label="Contact Admin on WhatsApp" />
      }
    >
      <MessageCircle className="size-3.5" />
      <span className="hidden sm:inline">WhatsApp Help</span>
    </Button>
  );
}

export const GitHubRepositoriesMenu = WhatsAppAdminButton;
