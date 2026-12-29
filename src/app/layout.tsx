import type { Metadata, Viewport } from "next";
import { GeistMono } from "geist/font/mono";
import { GeistSans } from "geist/font/sans";
import { themeBootScript } from "@/components/app-chrome";
import { LangProvider } from "@/i18n/client";
import { getLang } from "@/i18n/server";
import "./globals.css";

export const metadata: Metadata = {
  title: { default: "Squad CRM", template: "%s · Squad CRM" },
  description: "Marvz Studio internal CRM for Marvin and the Grokbot agent squad.",
  applicationName: "Squad CRM",
  manifest: "/manifest.webmanifest",
  appleWebApp: { capable: true, title: "Squad CRM", statusBarStyle: "black-translucent" },
  formatDetection: { telephone: false },
  icons: {
    icon: [{ url: "/icons/icon.svg", type: "image/svg+xml" }, { url: "/icons/icon-192.png", sizes: "192x192", type: "image/png" }],
    apple: [{ url: "/icons/apple-touch-icon.png", sizes: "180x180" }],
  },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#fafafa" },
    { media: "(prefers-color-scheme: dark)", color: "#08080a" },
  ],
};

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  const lang = await getLang();
  return (
    <html lang={lang} suppressHydrationWarning className={`${GeistSans.variable} ${GeistMono.variable}`}>
      <head>
        {/* applies the saved Light/Dark choice before first paint */}
        <script dangerouslySetInnerHTML={{ __html: themeBootScript }} />
      </head>
      <body><LangProvider lang={lang}>{children}</LangProvider></body>
    </html>
  );
}
