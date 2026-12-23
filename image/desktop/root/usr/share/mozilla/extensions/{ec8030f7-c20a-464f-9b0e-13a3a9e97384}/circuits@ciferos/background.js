// Tor builds a separate circuit for each SOCKS name. Every site in the address bar gets a random one
// the first time it is opened, so everything a page loads travels with that page and with nothing else.
// It is not the site's own name, because Tor repeats these in its list of circuits, and the Mac reads
// that list to draw the route. The labels live here, in memory, and are gone when the browser closes.
const labels = new Map();
const random = () => Array.from(crypto.getRandomValues(new Uint8Array(16)), b => b.toString(16).padStart(2, "0")).join("");
function label(name) {
  if (!labels.has(name)) labels.set(name, random());
  return labels.get(name);
}

const host = url => { try { return new URL(url).hostname; } catch { return ""; } };

function site(r) {
  if (r.type === "main_frame") return host(r.url);
  const top = r.frameAncestors && r.frameAncestors.length ? r.frameAncestors[r.frameAncestors.length - 1].url : null;
  return host(top || r.documentUrl || r.originUrl || "");
}

// A request that no page and no person asked for is the browser or an add-on calling home. It goes to
// a port where nobody listens. Pages, their workers and downloads always say which site they belong to.
const nobodyAsked = r => r.tabId < 0 && r.type !== "main_frame" && !/^https?:/.test(r.documentUrl || r.originUrl || "");

browser.proxy.onRequest.addListener(r => {
  if (nobodyAsked(r)) return { type: "http", host: "127.0.0.1", port: 9 };
  const way = label(site(r));
  return { type: "socks", host: "127.0.0.1", port: 9150, proxyDNS: true,
           username: way, password: "0", connectionIsolationKey: way };
}, { urls: ["<all_urls>"] });
