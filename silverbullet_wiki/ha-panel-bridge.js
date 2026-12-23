// Page links through the Home Assistant panel.
//
// Home Assistant shows the app in an iframe at the Ingress root, so on its own every address
// opens the wiki's start page. The app panel does pass the rest of its own address on: after
// "home-assistant/subscribe-properties" it posts "home-assistant/properties" with `route`
// ({prefix, path}) now and on every change. This script, loaded in the head of every wiki page:
//   - opens the page named by route.path (".../Projects/My%20page" opens "Projects/My page"),
//   - and posts "home-assistant/navigate" (replace) as you move around the wiki, so the
//     Home Assistant address always names the page on screen and can be copied as a link.
// Page names follow SilverBullet's own addresses. A name with hyphens and no spaces that has no
// page of its own also tries hyphens as spaces ("My-page" opens "My page").
// It does nothing outside Home Assistant's frame. It only talks to a parent on the same origin.
(function () {
  "use strict";
  if (window.parent === window) return;

  var m = location.pathname.match(/^\/api\/hassio_ingress\/[^/]+/);
  if (!m) return;
  var BASE = m[0]; // the Ingress path, no trailing slash
  var ORIGIN = location.origin;
  var parentWin = window.parent;

  var panelPrefix = null; // Home Assistant's path for this panel, from route.prefix
  var lastSent = null; // last path posted to Home Assistant
  var echoes = []; // tails we posted that Home Assistant may still echo back

  function decode(s) {
    try {
      return decodeURIComponent(s);
    } catch (e) {
      return s;
    }
  }
  // "Projects/My page" -> "/Projects/My%20page"; "" -> "" (the start page)
  function toTail(name) {
    if (!name) return "";
    return "/" + encodeURIComponent(name).replace(/%2F/g, "/");
  }
  // Any form of a tail -> the page name it stands for
  function toName(tail) {
    return decode(tail || "").replace(/^\/+/, "").replace(/\/+$/, "");
  }
  function currentName() {
    return toName(location.pathname.slice(BASE.length));
  }

  function post(msg) {
    try {
      parentWin.postMessage(msg, ORIGIN);
    } catch (e) {
      /* not our parent */
    }
  }

  function report() {
    if (panelPrefix === null) return;
    var tail = toTail(currentName());
    var path = panelPrefix + tail;
    if (path === lastSent) return;
    lastSent = path;
    echoes.push(toName(tail));
    if (echoes.length > 5) echoes.shift();
    post({ type: "home-assistant/navigate", path: path, options: { replace: true } });
  }

  // Wait until SilverBullet has started and shown its first page (its page view is set then).
  // After 20 seconds, go ahead anyway.
  function whenReady(fn) {
    var tries = 0;
    (function check() {
      var c = window.client;
      var ready = c && c.ui && c.ui.viewState && c.ui.viewState.current;
      if (ready || ++tries > 100) fn();
      else setTimeout(check, 200);
    })();
  }

  function open(name) {
    var target = BASE + (toTail(name) || "/");
    if (!window.client) {
      // SilverBullet hasn't started: it reads the address when it does.
      history.replaceState(null, "", target);
      return;
    }
    whenReady(function () {
      if (currentName() === name) return;
      history.pushState(null, "", target);
      // SilverBullet opens the page in the address on a popstate without state.
      window.dispatchEvent(new PopStateEvent("popstate", { state: null }));
    });
  }

  function pageExists(name) {
    var url = BASE + "/.fs/" + encodeURIComponent(name).replace(/%2F/g, "/") + ".md";
    return fetch(url, { method: "HEAD", credentials: "same-origin" }).then(
      function (r) {
        return r.ok;
      },
      function () {
        return false;
      }
    );
  }

  // Exact name first; "My-page" with no page of its own may mean "My page".
  function resolve(name) {
    if (!name || name.indexOf("-") < 0 || name.indexOf(" ") >= 0) {
      return Promise.resolve(name);
    }
    return pageExists(name).then(function (found) {
      if (found) return name;
      var spaced = name.replace(/-/g, " ");
      return pageExists(spaced).then(function (ok) {
        return ok ? spaced : name;
      });
    });
  }

  function onRoute(route) {
    panelPrefix = typeof route.prefix === "string" ? route.prefix.replace(/\/+$/, "") : "";
    var wanted = toName(route.path);
    var shown = currentName();
    var i = echoes.indexOf(wanted);
    if (i >= 0) {
      // Home Assistant repeating an address we gave it: not a new request.
      echoes.splice(0, i + 1);
      if (wanted !== shown) report();
      return;
    }
    if (wanted === shown) {
      report();
      return;
    }
    resolve(wanted).then(function (name) {
      if (name !== currentName()) open(name);
      lastSent = null;
      setTimeout(report, 0);
    });
  }

  window.addEventListener("message", function (ev) {
    if (ev.source !== parentWin || ev.origin !== ORIGIN) return;
    var d = ev.data;
    if (!d || d.type !== "home-assistant/properties" || !d.route) return;
    onRoute(d.route);
  });

  ["pushState", "replaceState"].forEach(function (fn) {
    var orig = history[fn];
    history[fn] = function () {
      var r = orig.apply(this, arguments);
      setTimeout(report, 0);
      return r;
    };
  });
  window.addEventListener("popstate", function () {
    setTimeout(report, 0);
  });

  post({ type: "home-assistant/subscribe-properties" });
  window.addEventListener("pagehide", function () {
    post({ type: "home-assistant/unsubscribe-properties" });
  });
})();
