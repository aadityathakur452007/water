import { devtools } from "@tanstack/devtools-vite";
import { tanstackStart } from "@tanstack/react-start/plugin/vite";

import tailwindcss from "@tailwindcss/vite";
import viteReact from "@vitejs/plugin-react";
import { nitro } from "nitro/vite";
import { defineConfig } from "vite";

// Applied to every worker (SSR) response via Nitro route rules. Static assets
// served from .output/public get the same headers from public/_headers.
const SECURITY_HEADERS = {
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "Referrer-Policy": "strict-origin-when-cross-origin",
  "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
  // 'unsafe-inline' is required by the SSR theme-boot inline script.
  "Content-Security-Policy": [
    "default-src 'self'",
    "script-src 'self' 'unsafe-inline' https://static.cloudflareinsights.com",
    "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
    "font-src 'self' https://fonts.gstatic.com data:",
    "img-src 'self' data: blob: https:",
    "connect-src 'self' https: wss:",
    "frame-ancestors 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "object-src 'none'",
  ].join("; "),
};

const config = defineConfig(({ mode }) => ({
  resolve: { tsconfigPaths: true },
  build: {
    sourcemap: false,
  },
  plugins: [
    ...(mode === "development"
      ? [
          devtools({
            injectSource: {
              enabled: true,
              ignore: {
                components: ["FullCalendar"],
              },
            },
          }),
        ]
      : []),
    tailwindcss(),
    tanstackStart(),
    nitro({
      routeRules: {
        "/**": { headers: SECURITY_HEADERS },
      },
    }),
    viteReact(),
  ],
}));

export default config;
