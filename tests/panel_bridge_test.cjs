// Exercise ha-panel-bridge.js against a stand-in for Home Assistant's app panel and SilverBullet.
// Run: npm install --no-save jsdom && node tests/panel_bridge_test.cjs
"use strict";
const fs = require("fs");
const path = require("path");
const { JSDOM } = require("jsdom");

const SRC = fs.readFileSync(path.join(__dirname, "../silverbullet_wiki/ha-panel-bridge.js"), "utf8");
const HOST = "http://ha.test";
const BASE = "/api/hassio_ingress/TOKEN";
const PREFIX = "/wiki_app";
const PAGES = new Set(["index", "Projects/Life admin planning day", "Runsheets/Weekly reset", "Wi-Fi"]);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let failures = 0;
const ok = (cond, msg) => {
  console.log((cond ? "ok - " : "FAIL - ") + msg);
  if (!cond) failures++;
};

// opts: haPath (tail in Home Assistant's address), propsDelay, sbDelay, framed, origin
function setup(opts) {
  const ha = new JSDOM("", { url: HOST + PREFIX + (opts.haPath || "") }).window;
  const child = new JSDOM("", { url: HOST + BASE + "/", runScripts: "outside-only" }).window;
  const haLog = [];
  let haTail = opts.haPath || "";
  let sbNavs = 0;

  const sendProps = () =>
    child.dispatchEvent(
      new child.MessageEvent("message", {
        data: { type: "home-assistant/properties", narrow: false, route: { prefix: PREFIX, path: haTail } },
        origin: opts.origin || HOST,
        source: ha,
      })
    );
  // Home Assistant's side of the protocol (src/panels/app/ha-panel-app.ts)
  ha.postMessage = (msg, target) => {
    haLog.push({ msg, target });
    if (msg.type === "home-assistant/subscribe-properties") setTimeout(sendProps, opts.propsDelay || 0);
    if (msg.type === "home-assistant/navigate") {
      haTail = msg.path.slice(PREFIX.length);
      setTimeout(sendProps, opts.echoDelay || 0);
    }
  };
  if (opts.framed !== false) Object.defineProperty(child, "parent", { value: ha });
  child.fetch = async (url) => {
    const m = decodeURIComponent(new URL(url, HOST).pathname).match(/\/\.fs\/(.*)\.md$/);
    return { ok: !!m && PAGES.has(m[1]) };
  };

  const nameFromURL = () => decodeURIComponent(child.location.pathname.slice(BASE.length)).replace(/^\/+/, "") || "index";
  const sb = { loaded: null, shown: null };
  // SilverBullet's side: reads the address when it starts, opens the address's page on popstate
  const startSB = () => {
    const client = { ui: { viewState: { current: null } }, currentPath: () => sb.loaded + ".md" };
    sb.loaded = nameFromURL();
    child.client = client;
    child.addEventListener("popstate", () => {
      sbNavs++;
      sb.shown = nameFromURL();
      client.ui.viewState.current = { path: sb.shown + ".md" };
    });
    setTimeout(() => {
      sb.shown = sb.loaded;
      client.ui.viewState.current = { path: sb.loaded + ".md" };
    }, 30);
  };
  const sbClick = (name) => {
    // SilverBullet gives its start page the bare address
    const tail = name === "index" ? "" : encodeURIComponent(name).replace(/%2F/g, "/");
    child.history.pushState({ path: name + ".md" }, "", BASE + "/" + tail);
    child.dispatchEvent(new child.PopStateEvent("popstate", { state: { path: name + ".md" } }));
  };

  child.eval(SRC);
  if (opts.sbDelay === 0) startSB();
  else setTimeout(startSB, opts.sbDelay || 20);
  return { ha, child, haLog, sb, sbClick, haTail: () => haTail, sbNavs: () => sbNavs, sendProps, setHaTail: (t) => (haTail = t) };
}

(async () => {
  {
    const t = setup({ haPath: "/Projects/Life%20admin%20planning%20day", sbDelay: 20 });
    await sleep(400);
    ok(t.sb.loaded === "Projects/Life admin planning day", "deep link before SilverBullet starts opens the page with no extra load");
    ok(t.sbNavs() === 0, "no extra navigation when the link was in place before start");
    ok(t.haLog[0].msg.type === "home-assistant/subscribe-properties", "subscribes to the panel's properties");
    ok(t.haLog.every((e) => e.target === HOST), "only posts to its own origin");
  }
  {
    const t = setup({ haPath: "/Runsheets/Weekly%20reset", sbDelay: 0, propsDelay: 100 });
    await sleep(700);
    ok(t.sb.loaded === "index" && t.sb.shown === "Runsheets/Weekly reset", "deep link arriving after start opens the page");
    ok(t.haTail() === "/Runsheets/Weekly%20reset", "Home Assistant address stays on the page");
  }
  {
    const t = setup({ haPath: "", sbDelay: 0 });
    await sleep(300);
    const navsBefore = t.sbNavs();
    t.sbClick("Runsheets/Weekly reset");
    await sleep(300);
    const nav = t.haLog.filter((e) => e.msg.type === "home-assistant/navigate").pop();
    ok(nav && nav.msg.path === PREFIX + "/Runsheets/Weekly%20reset" && nav.msg.options.replace === true,
      "moving page in the wiki updates Home Assistant's address (replace)");
    ok(t.sbNavs() === navsBefore + 1 && t.sb.shown === "Runsheets/Weekly reset", "Home Assistant's echo doesn't move the wiki again");
    t.sbClick("index");
    await sleep(300);
    ok(t.haTail() === "", "start page gives the bare panel address");
  }
  {
    const t = setup({ haPath: "", sbDelay: 0 });
    await sleep(300);
    t.setHaTail("/Projects/Life%20admin%20planning%20day"); // e.g. an In Home Assistant link to this page
    t.sendProps();
    await sleep(500);
    ok(t.sb.shown === "Projects/Life admin planning day", "Home Assistant moving to another wiki address opens that page");
  }
  {
    const t = setup({ haPath: "/Projects/Life-admin-planning-day", sbDelay: 20 });
    await sleep(800);
    ok(t.sb.shown === "Projects/Life admin planning day", "hyphen form opens the page with spaces");
    ok(t.haTail() === "/Projects/Life%20admin%20planning%20day", "address is corrected to the page's own name");
  }
  {
    const t = setup({ haPath: "/Wi-Fi", sbDelay: 20 });
    await sleep(500);
    ok(t.sb.loaded === "Wi-Fi", "a page whose name has hyphens is opened as it is");
  }
  {
    const t = setup({ haPath: "", sbDelay: 0, echoDelay: 150 });
    await sleep(300);
    t.sbClick("Runsheets/Weekly reset");
    await sleep(20);
    t.sbClick("Wi-Fi");
    await sleep(700);
    ok(t.sb.shown === "Wi-Fi" && t.haTail() === "/Wi-Fi", "late echoes of earlier pages don't pull the wiki back");
  }
  {
    const t = setup({ haPath: "/Wi-Fi", sbDelay: 20, framed: false });
    await sleep(300);
    ok(t.haLog.length === 0 && t.sb.loaded === "index", "does nothing outside Home Assistant's frame");
  }
  {
    const t = setup({ haPath: "/Wi-Fi", sbDelay: 0, propsDelay: 50, origin: "http://evil.test" });
    await sleep(400);
    ok(t.sb.shown === "index", "ignores messages from another origin");
  }
  if (failures) {
    console.log(failures + " failed");
    process.exit(1);
  }
  console.log("all passed");
  process.exit(0);
})();
