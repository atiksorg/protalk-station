import http from "node:http";
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { handleApiRequest } from "./api.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const FRONT_DIST_DIR = path.resolve(__dirname, "..", "front", "dist");
const PORT = Number(process.env.PORT || 3000);
const HOST = process.env.HOST || "0.0.0.0";

const MIME_TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".webp": "image/webp",
  ".woff2": "font/woff2",
  ".ico": "image/x-icon",
};

async function serveStatic(req, res) {
  const url = new URL(req.url || "/", "http://localhost");
  const reqPath = url.pathname === "/" ? "/index.html" : decodeURIComponent(url.pathname);
  const candidate = path.resolve(FRONT_DIST_DIR, "." + reqPath);

  if (!candidate.startsWith(FRONT_DIST_DIR + path.sep) && candidate !== path.join(FRONT_DIST_DIR, "index.html")) {
    res.writeHead(403);
    res.end("Forbidden");
    return;
  }

  let fileToServe = candidate;
  try {
    const stat = await fs.stat(fileToServe);
    if (stat.isDirectory()) {
      fileToServe = path.join(FRONT_DIST_DIR, "index.html");
    }
  } catch {
    fileToServe = path.join(FRONT_DIST_DIR, "index.html");
  }

  try {
    const content = await fs.readFile(fileToServe);
    const ext = path.extname(fileToServe).toLowerCase();
    const cacheControl = fileToServe.includes(`${path.sep}assets${path.sep}`)
      ? "public, max-age=31536000, immutable"
      : "no-cache";
    res.writeHead(200, {
      "Content-Type": MIME_TYPES[ext] || "application/octet-stream",
      "Cache-Control": cacheControl,
      "X-Content-Type-Options": "nosniff",
    });
    if ((req.method || "GET").toUpperCase() === "HEAD") {
      res.end();
    } else {
      res.end(content);
    }
  } catch {
    res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
    res.end("ProTalk Station frontend build not found. Run `npm run build` first.");
  }
}

const server = http.createServer(async (req, res) => {
  const handled = await handleApiRequest(req, res);
  if (!handled) {
    await serveStatic(req, res);
  }
});

server.listen(PORT, HOST, () => {
  console.log(`ProTalk Station running on http://${HOST}:${PORT}`);
});
