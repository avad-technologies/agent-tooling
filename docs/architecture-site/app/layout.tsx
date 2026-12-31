import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Agent Tooling — Skills, plugins, and MCP for macOS",
  description:
    "A native macOS app for managing skills, plugins, and MCP connections across six coding clients, with local access reviews for T3 Code and companion apps.",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
