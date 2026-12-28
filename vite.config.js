import { fileURLToPath } from "node:url";
import { svelte } from "@sveltejs/vite-plugin-svelte";
import { defineConfig } from "vite";
import { handleApiRequest } from "./back/api.js";

const fromRepo = (rel) => fileURLToPath(new URL(rel, import.meta.url));

function protalkApiPlugin() {
  const middleware = (req, res, next) => {
    if (!req.url || !req.url.startsWith("/api/")) {
      return next();
    }
    handleApiRequest(req, res).catch((err) => {
      if (!res.headersSent) {
        res.writeHead(500, { "Content-Type": "application/json; charset=utf-8" });
        res.end(JSON.stringify({ error: err?.message || "API error" }));
      }
    });
  };

  return {
    name: "protalk-station-api",
    configureServer(server) {
      server.middlewares.use(middleware);
    },
    configurePreviewServer(server) {
      server.middlewares.use(middleware);
    },
  };
}

export default defineConfig({
  root: fromRepo("front"),
  publicDir: fromRepo("front/public"),
  plugins: [svelte(), protalkApiPlugin()],
  server: {
    host: "0.0.0.0",
    port: 3000,
    allowedHosts: true,
  },
  preview: {
    host: "0.0.0.0",
    port: 3000,
    allowedHosts: true,
  },
  build: {
    outDir: fromRepo("front/dist"),
    emptyOutDir: true,
  },
});
