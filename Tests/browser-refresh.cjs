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
    alarms: { onAlarm: listener() },
    runtime: {
      onInstalled: listener(), onStartup: listener(), onMessage: listener(),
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

async function cursorConnect() {
  const events = [];
  const submitButton = {};
  let submit;
  const form = { querySelector: () => submitButton, addEventListener: (_, fn) => { submit = fn; } };
  const status = {};
  const document = { querySelector: selector => ({ form, "#instruction": {}, "#status": status })[selector] };
  const chrome = {
    tabs: { query: async () => [{ id: 27, url: "https://cursor.com/dashboard/spending" }] },
    permissions: { contains: async () => false, request: async ({ origins }) => {
      assert.deepEqual(Array.from(origins), ["https://cursor.com/*"]);
      events.push("authorize");
      return true;
    } },
    runtime: { sendMessage: async message => {
      assert.equal(message.tabID, 27);
      events.push("sync");
      return { ok: true };
    } },
  };
  const context = vm.createContext({ chrome, document, URL });
  vm.runInContext(source("readings.js"), context);
  vm.runInContext(source("popup.js"), context);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(submitButton.textContent, "授权并同步");
  await submit({ preventDefault() {} });
  assert.deepEqual(events, ["authorize", "sync"]);
  assert.match(status.textContent, /已同步/);
}

async function cursorProfile({ menu = [], redirected = false } = {}) {
  const events = [];
  const listener = () => ({ addListener() {} });
  const dashboard = { id: 31, windowId: 4, url: "https://cursor.com/dashboard/spending" };
  const settings = "https://cursor.com/dashboard/settings";
  const chrome = {
    tabs: {
      onUpdated: listener(), onActivated: listener(), onRemoved: listener(),
      create: async options => {
        assert.equal(options.windowId, dashboard.windowId);
        assert.equal(options.active, false);
        events.push("open profile");
        return { id: 32 };
      },
      update: async (id, options) => { assert.equal(id, 32); assert.equal(options.url, settings); },
      get: async id => ({ id, url: redirected ? "https://authenticator.cursor.sh/" : settings, status: "complete", active: false }),
      remove: async id => { assert.equal(id, 32); events.push("close profile"); },
    },
    alarms: { onAlarm: listener() },
    runtime: {
      onInstalled: listener(), onStartup: listener(), onMessage: listener(),
      sendNativeMessage: async (_, message) => {
        assert.equal(message.identity, "profile@example.com");
        assert.equal(message.windows.cursorModels.used, 18);
        events.push("pair");
        return { ok: true };
      },
    },
    scripting: { executeScript: async ({target, args}) => {
      if (target.tabId === dashboard.id) {
        return [{result: {text: "Cursor Models\n18% used", cursorMenu: menu, identities: ["unrelated@example.com"]}}];
      }
      assert.equal(target.tabId, 32);
      assert.equal(args[0], settings);
      return [{result: ["Email\nprofile@example.com"]}];
    } },
  };
  const context = vm.createContext({ chrome, dashboard, URL, URLSearchParams, setTimeout: callback => callback() });
  context.importScripts = file => vm.runInContext(source(file), context);
  vm.runInContext(source("background.js"), context);
  const result = await vm.runInContext('pull(dashboard, "cursor", { autoPair: true }, "profile")', context);
  if (redirected) assert.equal(result.state, "identity");
  else assert.equal(result.ok, true);
  return events;
}

async function verify() {
  assert.deepEqual(await sample(), ["open", "sample", "close"]);
  assert.deepEqual(await sample({ allowed: false }), []);
  assert.deepEqual(await sample({ redirected: true }), ["open", "close"]);
  assert.deepEqual(await sample({ adopted: true }), ["open"]);
  await cursorConnect();
  assert.deepEqual(await cursorProfile(), ["open profile", "close profile", "pair"]);
  assert.deepEqual(await cursorProfile({ menu: ["profile@example.com"] }), ["pair"]);
  assert.deepEqual(await cursorProfile({ redirected: true }), ["open profile", "close profile"]);
  console.log("Verified unattended browser refresh, temporary-tab cleanup, and one-click Cursor authorization and sync.");
}

verify().catch(error => { console.error(error); process.exitCode = 1; });
