const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const extension = path.join(__dirname, "../Extension");
const source = file => fs.readFileSync(path.join(extension, file), "utf8");

async function sample({ allowed = true, redirected = false, adopted = false } = {}) {
  const events = [];
  const address = "https://gemini.google.com/usage";
  const entry = { accountID: "account", pairCode: "pair", source: "gemini", url: address };
  const listener = () => ({ addListener: () => {} });
  const chrome = {
    storage: { local: { get: async () => ({ profile: "profile", bindings: { "account:gemini": entry } }) } },
    windows: { getLastFocused: async () => ({ id: 5, type: "normal" }) },
    permissions: { contains: async ({ origins }) => {
      assert.deepEqual(Array.from(origins), ["https://gemini.google.com/*"]);
      return allowed;
    } },
    tabs: {
      onUpdated: listener(), onActivated: listener(), onRemoved: listener(),
      create: async options => {
        assert.equal(options.active, false);
        assert.equal(options.windowId, 5);
        events.push("open");
        return { id: 20 };
      },
      update: async (id, options) => {
        assert.equal(id, 20);
        assert.equal(options.url, address);
      },
      get: async id => ({ id, url: redirected ? "https://accounts.google.com/" : address, status: "complete", active: adopted }),
      remove: async id => { assert.equal(id, 20); events.push("close"); },
    },
    alarms: { onAlarm: listener(), get: async () => ({}), create: async () => {} },
    runtime: {
      onInstalled: listener(), onStartup: listener(), onMessage: listener(),
      connectNative: () => ({ onDisconnect: listener(), onMessage: listener(), postMessage() {} }),
      sendNativeMessage: async (_, message) => {
        assert.equal(message.accountID, entry.accountID);
        assert.equal(message.pairCode, entry.pairCode);
        assert.equal(message.identity, "sample@example.com");
        assert.equal(message.windows.weekly.used, 10);
        events.push("sample");
        return { ok: true };
      },
    },
    scripting: { executeScript: async () => [{ result: {
      text: "Weekly limit\n90% remaining",
      activeGoogle: ["Google Account: Example (sample@example.com)"],
    } }] },
  };
  const context = vm.createContext({ chrome, URL, URLSearchParams, setTimeout: callback => callback() });
  context.importScripts = file => vm.runInContext(source(file), context);
  vm.runInContext(source("background.js"), context);
  await vm.runInContext("refreshAll()", context);
  return events;
}

async function cursorAPIFirstNoTabs() {
  const events = [];
  const address = "https://cursor.com/dashboard/spending";
  const entry = { accountID: "cursor-acc", pairCode: "pair", source: "cursor", url: address };
  const listener = () => ({ addListener: () => {} });
  const chrome = {
    storage: { local: { get: async () => ({ profile: "profile", bindings: { "cursor-acc:cursor": entry } }) } },
    windows: { getLastFocused: async () => { events.push("window"); return { id: 1, type: "normal" }; } },
    permissions: { contains: async () => true },
    tabs: {
      onUpdated: listener(), onActivated: listener(), onRemoved: listener(),
      create: async () => { events.push("tab-opened"); return { id: 99 }; }
    },
    alarms: { onAlarm: listener(), get: async () => ({}), create: async () => {} },
    runtime: {
      onInstalled: listener(), onStartup: listener(), onMessage: listener(),
      connectNative: () => ({ onDisconnect: listener(), onMessage: listener(), postMessage() {} }),
      sendNativeMessage: async (_, message) => {
        assert.equal(message.identity, "api@example.com");
        assert.equal(message.windows.cursorModels.used, 15);
        assert.equal(message.onDemand, 1.5);
        events.push("native-sent");
        return { ok: true };
      }
    },
    scripting: { executeScript: async () => { events.push("script"); return []; } }
  };
  const fetch = async url => {
    events.push("fetch:" + new URL(url).pathname);
    if (url.endsWith("/api/usage-summary")) {
      return {
        ok: true, status: 200,
        json: async () => ({
          membershipType: "pro",
          individualUsage: { plan: { autoPercentUsed: 15, apiPercentUsed: 25 }, onDemand: { used: 150 } }
        })
      };
    }
    return { ok: true, status: 200, json: async () => ({ email: "api@example.com" }) };
  };
  const context = vm.createContext({ chrome, fetch, URL, URLSearchParams, setTimeout: callback => callback() });
  context.importScripts = file => vm.runInContext(source(file), context);
  vm.runInContext(source("background.js"), context);
  await vm.runInContext("refreshAll()", context);
  assert.deepEqual(events, ["fetch:/api/usage-summary", "fetch:/api/auth/me", "native-sent"]);
}

async function grokPopupAuthorize() {
  const events = [];
  const submitButton = {};
  let submit;
  const form = { querySelector: () => submitButton, addEventListener: (_, fn) => { submit = fn; } };
  const status = {};
  const document = { querySelector: selector => ({ form, "#instruction": {}, "#status": status })[selector] };
  const chrome = {
    tabs: { query: async () => [{ id: 42, url: "https://grok.com/dashboard/usage" }] },
    permissions: { contains: async () => false, request: async ({ origins }) => {
      assert.deepEqual(Array.from(origins), ["https://grok.com/*"]);
      events.push("authorize-grok");
      return true;
    } },
    runtime: { sendMessage: async message => {
      assert.equal(message.tabID, 42);
      events.push("sync-grok");
      return { ok: true };
    } },
  };
  const context = vm.createContext({ chrome, document, URL });
  vm.runInContext(source("readings.js"), context);
  vm.runInContext(source("popup.js"), context);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(submitButton.textContent, "授权并同步");
  await submit({ preventDefault() {} });
  assert.deepEqual(events, ["authorize-grok", "sync-grok"]);
  assert.match(status.textContent, /已同步/);
}

async function verify() {
  assert.deepEqual(await sample(), ["open", "sample", "close"]);
  assert.deepEqual(await sample({ allowed: false }), []);
  assert.deepEqual(await sample({ redirected: true }), ["open", "close"]);
  assert.deepEqual(await sample({ adopted: true }), ["open"]);
  await cursorAPIFirstNoTabs();
  await grokPopupAuthorize();
  console.log("Verified unattended browser refresh, API-first zero-tab Cursor refresh, and Grok authorization.");
}

verify().catch(error => { console.error(error); process.exitCode = 1; });
