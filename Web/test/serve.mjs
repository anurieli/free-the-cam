// Serves the built pages for the tests: dist/site at /, dist/host at /host/.
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, join, normalize } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../dist/', import.meta.url));
const port = Number(process.env.PORT ?? 4173);
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.map': 'application/json', '.jpg': 'image/jpeg', '.png': 'image/png' };

createServer(async (request, response) => {
  const path = decodeURIComponent(new URL(request.url ?? '/', 'http://x').pathname);
  const base = path.startsWith('/host/') ? join(root, 'host') : join(root, 'site');
  let file = normalize(join(base, path.startsWith('/host/') ? path.slice('/host'.length) : path));
  if (!file.startsWith(base)) return response.writeHead(403).end();
  if (file.endsWith('/')) file += 'index.html';
  try {
    const body = await readFile(file);
    response.writeHead(200, { 'content-type': types[extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
  } catch {
    response.writeHead(404).end('not found');
  }
}).listen(port, '127.0.0.1', () => console.log(`serving dist on http://127.0.0.1:${port}`));
