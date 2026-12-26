--- The service worker of a web app, which lets it start without a connection.
const fs = require("fs")
const path = require("path")
const sha256 = require("util.sha256")

--- What the page needs to run. All of it is of one build, or the app may not start.
const APP_FILES = { "index.html", "app.js", "app.wasm", "app.bundle" }

--- Starts the app from what the browser kept. A new version is loaded in the background, whole and
--- checked, and is what starts the next time: a page never gets files of two of them.
const WORKER = [[
const FILES = @FILES@;
const scope = registration.scope, prefix = 'lde:' + scope + ':', current = prefix + '@VERSION@';
const types = { html: 'text/html', js: 'text/javascript', wasm: 'application/wasm' };
const ours = async () => (await caches.keys()).filter((name) => name.startsWith(prefix));

const load = async (name, hash) => {
  // What did not change since the last version is here already.
  for (const other of await ours()) {
    const kept = await (await caches.open(other)).match(scope + name);
    if (kept && kept.headers.get('x-hash') == hash) return kept;
  }
  const response = await fetch(name == 'index.html' ? scope : scope + name, { cache: 'no-cache' });
  if (!response.ok) throw Error(name + ': HTTP status ' + response.status);
  const body = await response.arrayBuffer();
  const digest = [...new Uint8Array(await crypto.subtle.digest('SHA-256', body))].map((b) => b.toString(16).padStart(2, '0')).join('');
  // Some hosts add to a page, and it works with any version. The rest is from another version if it differs:
  // this one is tried again later.
  if (digest != hash && name != 'index.html') throw Error(name + ' is not of this version');
  const type = types[name.split('.').pop()] || 'application/octet-stream';
  return new Response(body, { headers: { 'Content-Type': type, 'x-hash': digest } });
};

addEventListener('install', (event) => event.waitUntil((async () => {
  const names = Object.keys(FILES), files = await Promise.all(names.map((name) => load(name, FILES[name])));
  const cache = await caches.open(current);
  await Promise.all(names.map((name, i) => cache.put(scope + name, files[i])));
})()));
addEventListener('activate', (event) => event.waitUntil((async () => {
  for (const name of await ours()) if (name != current) await caches.delete(name);
})()));
addEventListener('message', (event) => { if (event.data == 'next') skipWaiting(); });

addEventListener('fetch', (event) => {
  const request = event.request, url = request.url.split(/[?#]/)[0], isPage = request.mode == 'navigate';
  const name = url == scope ? 'index.html' : url.slice(scope.length);
  if (request.method != 'GET' || !url.startsWith(scope) || !FILES[name]) return;
  event.respondWith((async () => {
    const next = registration.waiting;
    // The page is being loaded, so nothing runs that the new version could be taken from under.
    if (isPage && next && next.state == 'installed' && (await clients.matchAll()).length < 2) {
      next.postMessage('next');
      return new Response('', { headers: { 'Content-Type': 'text/html', Refresh: '0' } });
    }
    return await (await caches.open(current)).match(scope + name) || fetch(request);
  })());
});
]]

--- For an app that is not kept: a browser goes on with the worker of an earlier version until it gets
--- this one, which removes itself and what was kept.
const NO_WORKER = [[
addEventListener('install', () => skipWaiting());
addEventListener('activate', (event) => event.waitUntil((async () => {
  for (const name of await caches.keys()) if (name.startsWith('lde:' + registration.scope + ':')) await caches.delete(name);
  await registration.unregister();
})()));
]]

---@param dir string # Of the app.
---@return string
local function makeWorker(dir)
	const files, hashes = {}, {} ---@type string[], string[]
	for index, name in ipairs(APP_FILES) do
		hashes[index] = sha256.sumhexa(assert(fs.read(path.join(dir, name)), "could not read " .. name))
		files[index] = ("\n  '%s': '%s',"):format(name, hashes[index])
	end
	return (WORKER:gsub("@(%u+)@", {
		FILES = "{" .. table.concat(files) .. "\n}",
		VERSION = sha256.sumhexa(table.concat(hashes)):sub(1, 16),
	}))
end

---@param dir string
---@param isOffline boolean
---@return string
return function(dir, isOffline) return isOffline and makeWorker(dir) or NO_WORKER end
