#!/usr/bin/python3
"""Drives the desktop's own browser from inside, the way a person would use it. Tests only.
   browser.py start | visit URL | title | probe | films BASE64 | tabs | shut URL | bookmark URL TITLE | bookmarks | password TEXT | passwords
              | signin NAME | signins | prefs | isolation URL... | crowd | quit"""
import json
import os
import socket
import subprocess
import sys
import time

PORT = 2828


class Browser:
    def __init__(self):
        self.s = socket.create_connection(('127.0.0.1', PORT), 30)
        self.s.settimeout(60)
        self.n = 0
        self.read()
        self.call('WebDriver:NewSession', {'capabilities': {'alwaysMatch': {'pageLoadStrategy': 'normal', 'timeouts': {'pageLoad': 45000, 'script': 20000}}}})

    def read(self):
        size = b''
        while not size.endswith(b':'):
            size += self.s.recv(1)
        want, got = int(size[:-1]), b''
        while len(got) < want:
            got += self.s.recv(want - len(got))
        return json.loads(got)

    def call(self, name, args=None):
        self.n += 1
        raw = json.dumps([0, self.n, name, args or {}]).encode()
        self.s.sendall(str(len(raw)).encode() + b':' + raw)
        _, _, error, result = self.read()
        if error:
            raise SystemExit('%s: %s' % (name, error['message']))
        return result.get('value') if isinstance(result, dict) and 'value' in result else result

    def script(self, code, *args, chrome=False):
        self.call('Marionette:SetContext', {'value': 'chrome' if chrome else 'content'})
        try:
            return self.call('WebDriver:ExecuteAsyncScript', {'script': 'const done = arguments[arguments.length - 1], args = arguments; (async () => {' + code + '})().then(done, e => done("ERROR " + e));', 'args': list(args), 'newSandbox': True})
        finally:
            self.call('Marionette:SetContext', {'value': 'content'})

    def allow_http(self, url):
        """What the "Continue to HTTP Site" button does. The private test network has no certificates."""
        self.script('''const p = Services.scriptSecurityManager.createContentPrincipal(Services.io.newURI(args[0]), {});
            Services.perms.addFromPrincipal(p, "https-only-load-insecure", Ci.nsIHttpsOnlyModePermission.LOAD_INSECURE_ALLOW); return 1;''', url, chrome=True)

    def visit(self, url):
        self.allow_http(url)
        self.call('WebDriver:Navigate', {'url': url})
        return self.call('WebDriver:GetTitle')


def main(verb, *args):
    if verb == 'start':
        env = {**os.environ, 'MOZ_MARIONETTE': '1'}
        if args:
            env.update(MOZ_LOG='timestamp,nsHttp:3', MOZ_LOG_FILE=args[0])
        subprocess.Popen(['firefox-esr', '-remote-allow-system-access'], env=env, start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(200):
            try:
                socket.create_connection(('127.0.0.1', PORT), 1).close()
                return 'up'
            except OSError:
                time.sleep(0.1)
        return 'no answer'
    b = Browser()
    if verb == 'visit':
        return b.visit(args[0])
    if verb == 'title':
        return b.call('WebDriver:GetTitle')
    if verb == 'bookmark':
        return b.script('await PlacesUtils.bookmarks.insert({ parentGuid: PlacesUtils.bookmarks.toolbarGuid, url: args[0], title: args[1] }); return 1;', *args, chrome=True)
    if verb == 'bookmarks':
        return b.script('''const db = await PlacesUtils.promiseDBConnection();
            const names = (await db.execute("select b.title t from moz_bookmarks b where b.fk is not null")).map(r => r.getResultByName("t"));
            const seen = (await db.execute("select url from moz_places where visit_count > 0 or last_visit_date is not null")).map(r => r.getResultByName("url"));
            return { names, seen };''', chrome=True)
    if verb == 'tabs':
        return b.script('return [...gBrowser.tabs].map(t => t.linkedBrowser.currentURI.spec);', chrome=True)
    if verb == 'shut':      # opens pages and closes them again, in each of the ways that Firefox remembers
        return b.script('''const get = n => ChromeUtils.importESModule(`resource:///modules/sessionstore/${n}.sys.mjs`)[n];
            const there = (w, t) => new Promise(ok => { const wait = () => t.linkedBrowser.currentURI.spec.includes("shut") && !w.gBrowser.getTabForBrowser(t.linkedBrowser).hasAttribute("busy") ? ok() : setTimeout(wait, 50); wait(); });
            const page = async (w, how) => { const t = w.gBrowser.addTrustedTab(args[0] + "?shut-" + how); await there(w, t); await get("TabStateFlusher").flush(t.linkedBrowser); return t; };
            const windowShut = async how => { const w = window.OpenBrowserWindow(); await new Promise(ok => { const wait = () => w.gBrowserInit?.delayedStartupFinished ? ok() : setTimeout(wait, 50); wait(); });
              await page(w, how); const gone = new Promise(ok => w.addEventListener("unload", ok, { once: true })); w.close(); await gone; };
            await windowShut("window");
            gBrowser.removeTab(await page(window, "tab"));
            await gBrowser.removeTabGroup(gBrowser.addTabGroup([await page(window, "group")]));
            gBrowser.addTabGroup([await page(window, "saved")]).saveAndClose();
            await windowShut("last");
            await get("TabStateFlusher").flushWindow(window); await get("SessionSaver").run(); return gBrowser.tabs.length;''', args[0], chrome=True)
    if verb == 'password':
        return b.script('''const l = Cc["@mozilla.org/login-manager/loginInfo;1"].createInstance(Ci.nsILoginInfo);
            l.init("https://bank.example", "https://bank.example", null, "me", args[0], "", ""); await Services.logins.addLoginAsync(l); return 1;''', args[0], chrome=True)
    if verb == 'signin':    # a cookie that ends with the browser. Firefox keeps those next to the tabs, not with the others
        return b.script('Services.cookies.add("bank.example", "/", args[0], "yes", true, true, true, Date.now() + 1e8, {}, Ci.nsICookie.SAMESITE_LAX, Ci.nsICookie.SCHEME_HTTPS); return 1;', args[0], chrome=True)
    if verb == 'signins':
        return b.script('return Services.cookies.getCookiesFromHost("bank.example", {}).map(c => c.name);', chrome=True)
    if verb == 'passwords':
        return b.script('return (await Services.logins.getAllLogins()).map(l => l.password);', chrome=True)
    if verb == 'probe':
        return b.script('''const c = document.createElement("canvas"), g = c.getContext("2d"); c.width = c.height = 16; g.fillStyle = "#fa0"; g.fillRect(0, 0, 16, 16);
            const px = [...g.getImageData(0, 0, 16, 16).data]; let gl = null; try { gl = document.createElement("canvas").getContext("webgl"); } catch {}
            const fonts = ["Geist", "Inter", "Cantarell", "DejaVu Sans", "Carlito", "Caladea", "Liberation Sans", "Liberation Serif", "Liberation Mono", "OpenSymbol", "Noto Sans"].filter(f => ["monospace", "serif"].some(other => ["mmmmiiii", "\\ue4c4\\ue010\\ue00a"].some(t => { g.font = "40px " + other; const a = g.measureText(t).width; g.font = `40px "${f}", ${other}`; return g.measureText(t).width !== a; })));
            return { zone: Intl.DateTimeFormat().resolvedOptions().timeZone, offset: new Date().getTimezoneOffset(), languages: navigator.languages, agent: navigator.userAgent, platform: navigator.platform,
              cores: navigator.hardwareConcurrency, webrtc: typeof RTCPeerConnection, webgl: gl !== null, canvasHonest: px.every((v, i) => v === [255, 170, 0, 255][i % 4]), geolocation: "geolocation" in navigator,
              battery: "getBattery" in navigator, devices: typeof navigator.mediaDevices, ratio: devicePixelRatio, screen: [screen.width, screen.height], inner: [innerWidth, innerHeight], fonts,
              memory: navigator.deviceMemory ?? null, gpc: navigator.globalPrivacyControl ?? null, gpu: typeof navigator.gpu };''')
    if verb == 'prefs':
        return b.script('''return { proxy: [Services.prefs.getIntPref("network.proxy.type"), Services.prefs.getCharPref("network.proxy.socks"), Services.prefs.getIntPref("network.proxy.socks_port"), Services.prefs.getBoolPref("network.proxy.socks_remote_dns")],
            locked: ["network.proxy.type", "network.proxy.socks", "privacy.resistFingerprinting", "media.peerconnection.enabled", "dom.security.https_only_mode"].every(p => Services.prefs.prefIsLocked(p)),
            sandbox: Services.prefs.getIntPref("security.sandbox.content.level"), addons: (await ChromeUtils.importESModule("resource://gre/modules/AddonManager.sys.mjs").AddonManager.getAddonsByTypes(["extension"])).filter(a => a.isActive && !a.isSystem && !a.isBuiltin).map(a => a.id) };''', chrome=True)
    if verb == 'isolation':
        # The SOCKS name each of these addresses goes out under.
        return b.script('''const { NetUtil } = ChromeUtils.importESModule("resource://gre/modules/NetUtil.sys.mjs"), pps = Cc["@mozilla.org/network/protocol-proxy-service;1"].getService(Ci.nsIProtocolProxyService);
            const ask = url => new Promise(ok => { const p = Services.scriptSecurityManager.createContentPrincipal(Services.io.newURI(url), {}), ch = NetUtil.newChannel({ uri: url, loadingPrincipal: p, securityFlags: Ci.nsILoadInfo.SEC_ALLOW_CROSS_ORIGIN_SEC_CONTEXT_IS_NULL, contentPolicyType: Ci.nsIContentPolicy.TYPE_DOCUMENT });
              pps.asyncResolve(ch, 0, { onProxyAvailable: (r, c, i) => ok(i && [i.type, i.host, i.port, i.username, i.password]) }); });
            return await Promise.all(args[0].map(ask));''', list(args), chrome=True)
    if verb == 'crowd':     # a page that opens as many connections as the browser lets it, each to another host
        b.visit('http://web.test/')
        return b.script('for (let i = 0; i < 400; i++) window.fetch(`http://n${i}.web.test/cgi-bin/slow`, { mode: "no-cors" }).catch(() => {}); return 400;')
    if verb == 'films':     # two films with sound at the same time, and what the sound card does meanwhile
        b.call('WebDriver:Navigate', {'url': 'data:text/html,<title>films</title>'})
        b.call('WebDriver:ExecuteScript', {'script': 'document.notifyUserGestureActivation();', 'args': [], 'sandbox': 'system', 'newSandbox': True})      # the click of a person
        b.script("""window.films = [0, 1].map(() => { const v = document.createElement("video"); v.src = "data:video/mp4;base64," + args[0]; v.loop = true; document.body.append(v); return v; });
            window.said = Promise.all(window.films.map(v => v.play().then(() => "plays", String))); return 1;""", args[0])
        time.sleep(1.5)
        card = []
        for _ in range(2):
            time.sleep(0.4)
            card.append(dict(line.replace(' ', '').strip().split(':', 1) for line in open('/proc/asound/card0/pcm0p/sub0/status') if ':' in line))
        said = b.script("""const said = await Promise.race([window.said, new Promise(r => setTimeout(r, 3000, ["no answer"]))]), frames = window.films.map(v => v.getVideoPlaybackQuality().totalVideoFrames);
            window.films.forEach(v => v.pause()); return { said, frames };""")
        return {**said, 'card': [c.get('state', 'closed') for c in card], 'moves': card[0].get('hw_ptr') != card[1].get('hw_ptr')}
    if verb == 'quit':
        return b.call('Marionette:Quit', {'flags': ['eAttemptQuit']})
    raise SystemExit('unknown ' + verb)


print(json.dumps(main(*sys.argv[1:])))
