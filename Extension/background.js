importScripts("readings.js");

const HOST = "app.tokenboard.bridge";
const backgroundTabs = new Map();
const refreshing = new Map();
let cursorRefreshPort;

async function readPage(tabID) {
  const [injection] = await chrome.scripting.executeScript({
    target: { tabId: tabID },
    func: () => {
      const main = document.getElementById("xap-skip-link-target") || document.querySelector("main,[role=main]") || document.body;
      const nodes = document.querySelectorAll(
        "header [aria-label], header [title], nav [aria-label], [aria-label*='Google Account'], " +
        "[aria-label*='Google 账号'], [aria-label*='Google 帐号'], [role=menu], header button, header a, " +
        "[data-account-email], [data-account-phone], [role=button][aria-label], button[aria-label], [aria-haspopup]"
      );
      const identities = Array.from(nodes).flatMap(el => el.getClientRects().length ?
        [el.getAttribute("aria-label"), el.getAttribute("title"), el.getAttribute("data-account-email"),
          el.getAttribute("data-account-phone"), el.innerText] : []
      ).filter(Boolean);
      const activeGoogle = [...document.querySelectorAll(
        "[aria-label^='Google Account:'], [aria-label^='Google 账号'], [aria-label^='Google 帐号'], " +
        "a[href^='https://accounts.google.com/SignOutOptions']"
      )].filter(el => el.getClientRects().length).flatMap(el => [el.getAttribute("aria-label"), el.getAttribute("title")])
        .filter(Boolean);
      const account = [...document.querySelectorAll("[data-account-email], [data-user-email], [aria-label*='account' i], [aria-label*='profile' i]")].filter(el => el.getClientRects().length)
        .flatMap(el => [el.getAttribute("data-account-email"), el.getAttribute("data-user-email"), el.getAttribute("aria-label"), el.innerText]).filter(Boolean);
      const cursorMenu = [...document.querySelectorAll('[role="menu"][aria-label="Account"]')]
        .filter(el => el.getClientRects().length).flatMap(el => el.innerText.split(/\n+/));
      return { text: main.innerText.slice(0, 32000), identities, activeGoogle, account, cursorMenu };
    }
  });
  return injection.result;
}

async function readCursorDashboardIdentity(tab, page) {
  const dashboard = new URL(tab.url);
  if (dashboard.hostname === "grok.com") return extractIdentity(page.account) || extractIdentity(page.identities);
  const menuIdentity = extractIdentity(page.cursorMenu);
  if (menuIdentity) return menuIdentity;

  const settingsURL = new URL("/dashboard/settings", dashboard.origin).href;
  return withBackgroundTab(settingsURL, tab.windowId, async (tabId, temporary) => {
    for (const delay of [650, 1200, 2200]) {
      await new Promise(resolve => setTimeout(resolve, delay));
      const profile = await chrome.tabs.get(tabId);
      if (temporary.adopted || profile.active) return "";
      if (profile.status !== "complete") continue;
      if (profile.url !== settingsURL) return "";
      const [injection] = await chrome.scripting.executeScript({
        target: { tabId },
        args: [settingsURL],
        func: expectedURL => {
          if (location.href !== expectedURL) return [];
          return [...document.querySelectorAll(".dashboard-profile-form-cell")].filter(row => {
            const label = row.querySelector(".dashboard-cell-label")?.textContent.trim().toLowerCase();
            return row.getClientRects().length && ["email", "email address", "邮箱", "电子邮件", "电子邮件地址"].includes(label);
          }).map(row => row.innerText.trim());
        }
      });
      const identity = extractIdentity(injection.result || []);
      if (identity) return identity;
    }
    return "";
  }).catch(() => "");
}

async function pull(tab, source, binding, profile) {
  if (readableSource(tab.url) !== source) return { error: "请在同一账号的官方用量页同步。" };
  const page = await readPage(tab.id);
  const reading = parseReading(source, page.text);
  if (!reading) return { state: "usage", error: "当前页面未显示可识别的额度。请打开官方用量页后重试。" };
  const identity = source === "cursor" ? await readCursorDashboardIdentity(tab, page) :
    extractIdentity(source === "workbuddy" ? page.identities : page.activeGoogle);
  if (!identity) return { state: "identity", error: source === "cursor" ?
    "未能核验 Cursor 账号。请展开用量页的用户菜单，再点「同步当前用量」。" :
    "未找到唯一账号标识。请展开网页头像菜单后重试。" };
  const reply = await chrome.runtime.sendNativeMessage(HOST, { ...reading, ...binding, profile, source, identity });
  if (reply?.error?.startsWith("网页当前账号未通过核验")) return { ...reply, state: "identity" };
  return reply;
}

let profilePromise;
function getProfile() {
  profilePromise ??= (async () => {
    const settings = await chrome.storage.local.get("profile");
    if (settings.profile) return settings.profile;
    const profile = crypto.randomUUID();
    await chrome.storage.local.set({ profile });
    return profile;
  })().catch(error => {
    profilePromise = null;
    throw error;
  });
  return profilePromise;
}

async function connect({ tabID }) {
  const tab = await chrome.tabs.get(tabID);
  const source = readableSource(tab.url);
  if (!source) return { error: "请先打开 Gemini 用量页、Google One 积分页、WorkBuddy 套餐与用量页或 Cursor 用量页。" };
  const reply = await pull(tab, source, { autoPair: true }, await getProfile());
  if (reply.ok) await rememberBinding(reply, source, tab.url);
  return reply;
}

function readConnectionMarker(address) {
  const source = readableSource(address);
  if (!source || source === "googleOne") return null;
  const url = new URL(address);
  const flowID = new URLSearchParams(url.hash.slice(1)).get("token-board");
  return flowID && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(flowID) ? { source, flowID } : null;
}

function usageURL(address) {
  if (!readConnectionMarker(address)) return address;
  const url = new URL(address);
  url.hash = "";
  return url.href;
}

async function rememberBinding(binding, source, address) {
  if (!binding.accountID || !binding.pairCode) return;
  const url = usageURL(address);
  const { bindings = {} } = await chrome.storage.local.get("bindings");
  for (const [key, entry] of Object.entries(bindings)) {
    if (entry.source === source && entry.url === url) delete bindings[key];
  }
  bindings[binding.accountID + ":" + source] = {
    accountID: binding.accountID, pairCode: binding.pairCode, source, url
  };
  await chrome.storage.local.set({ bindings });
  await ensureRefreshAlarm();
}

async function ensureRefreshAlarm() {
  const { profile, bindings = {} } = await chrome.storage.local.get(["profile", "bindings"]);
  if (Object.keys(bindings).length && !await chrome.alarms.get("sampleUsage")) {
    await chrome.alarms.create("sampleUsage", { periodInMinutes: 15 });
  }
  if (profile && Object.values(bindings).some(entry => entry.source === "cursor")) watchCursorRefresh(profile);
}

const syncingTabs = new Set();

async function reportConnection(flow, state) {
  return chrome.runtime.sendNativeMessage(HOST, { ...flow, state });
}

async function syncConnectionTab(tab, address) {
  const key = "connection:" + tab.id;
  const marker = readConnectionMarker(address);
  const saved = (await chrome.storage.session.get(key))[key];
  const flow = marker || saved;
  if (!flow) return false;
  if (marker && marker.flowID !== saved?.flowID) {
    const response = await reportConnection(marker, "ready");
    if (!response?.ok) return false;
    await chrome.storage.session.set({ [key]: marker });
  }
  if (tab.status !== "complete" || syncingTabs.has(tab.id)) return true;
  syncingTabs.add(tab.id);
  try {
    const profile = await getProfile();
    for (const delay of [0, 1600, 4000, 7000]) {
      if (delay) await new Promise(resolve => setTimeout(resolve, delay));
      const latest = await chrome.tabs.get(tab.id);
      if (latest.status !== "complete") continue;
      if (readableSource(latest.url) !== flow.source) {
        if ((await reportConnection(flow, "login"))?.inactive) await chrome.storage.session.remove(key);
        return true;
      }
      const reply = await pull(latest, flow.source, { autoPair: true, flowID: flow.flowID }, profile);
      if (reply?.ok) {
        await rememberBinding(reply, flow.source, latest.url);
        await chrome.storage.session.remove(key);
        return true;
      }
      if (reply?.inactive || (await reportConnection(flow, reply?.state || "invalid"))?.inactive) {
        await chrome.storage.session.remove(key);
        return false;
      }
      if (!reply?.state) return true;
    }
    return true;
  } finally {
    syncingTabs.delete(tab.id);
  }
}

async function withBackgroundTab(url, windowId, action) {
  const { id: tabId } = await chrome.tabs.create({ url: "about:blank", windowId, active: false });
  const temporary = { adopted: false };
  backgroundTabs.set(tabId, temporary);
  try {
    await chrome.tabs.update(tabId, { url });
    return await action(tabId, temporary);
  } finally {
    try {
      const tab = await chrome.tabs.get(tabId);
      if (!temporary.adopted && !tab.active) await chrome.tabs.remove(tabId);
    } catch { /* The tab may already be closed. */ }
    backgroundTabs.delete(tabId);
  }
}

async function refreshBinding(entry, profile, windowId) {
  if (readableSource(entry.url) !== entry.source) return "binding";
  const origins = [new URL(entry.url).origin + "/*"];
  if (!await chrome.permissions.contains({ origins })) return "permission";
  return withBackgroundTab(entry.url, windowId, async (tabId, temporary) => {
    let state = "usage";
    for (const delay of [1200, 1800, 3000, 5000]) {
      await new Promise(resolve => setTimeout(resolve, delay));
      const tab = await chrome.tabs.get(tabId);
      if (temporary.adopted || tab.active) return "browser";
      if (tab.status !== "complete") continue;
      if (readableSource(tab.url) !== entry.source) return "login";
      if (usageURL(tab.url) !== entry.url) return "binding";
      const { accountID, pairCode } = entry;
      const reply = await pull(tab, entry.source, { accountID, pairCode }, profile);
      if (reply?.ok) return "ok";
      if (reply?.error === "该配对已失效。") {
        await forgetBinding(entry);
        return "binding";
      }
      if (!reply?.state) return "binding";
      state = reply.state;
    }
    return state;
  });
}

async function refreshInChrome(entry, profile) {
  const key = entry.accountID + ":" + entry.source;
  if (refreshing.has(key)) return refreshing.get(key);
  const operation = (async () => {
    const window = await chrome.windows.getLastFocused({ windowTypes: ["normal"] });
    if (window.type !== "normal") return "browser";
    return refreshBinding(entry, profile, window.id);
  })().catch(() => "browser").finally(() => refreshing.delete(key));
  refreshing.set(key, operation);
  return operation;
}

function watchCursorRefresh(profile) {
  if (cursorRefreshPort) return;
  const port = chrome.runtime.connectNative(HOST);
  cursorRefreshPort = port;
  port.onDisconnect.addListener(() => {
    // Reading lastError suppresses Chrome's warning when the app has moved or is updating.
    void chrome.runtime.lastError;
    if (cursorRefreshPort !== port) return;
    cursorRefreshPort = null;
    chrome.alarms.create("cursorRefreshPort", { delayInMinutes: 1 }).catch(() => {});
  });
  port.onMessage.addListener(message => handleCursorRefresh(message, profile).catch(() => {}));
  port.postMessage({ kind: "watchCursorRefresh", profile });
}

async function handleCursorRefresh({ kind, accountID, requestID }, profile) {
  if (kind !== "cursorRefresh") return;
  const { bindings = {} } = await chrome.storage.local.get("bindings");
  const entry = bindings[accountID + ":cursor"];
  const state = entry ? await refreshInChrome(entry, profile) : "binding";
  await chrome.runtime.sendNativeMessage(HOST, { kind: "cursorRefreshResult", accountID, requestID, profile, state });
}

async function forgetBinding({ accountID, pairCode, source }) {
  const { bindings = {} } = await chrome.storage.local.get("bindings");
  const key = accountID + ":" + source;
  if (bindings[key]?.pairCode !== pairCode) return;
  delete bindings[key];
  await chrome.storage.local.set({ bindings });
}

async function refreshAll() {
  const { profile, bindings = {} } = await chrome.storage.local.get(["profile", "bindings"]);
  if (!profile || !Object.keys(bindings).length) return;
  for (const entry of Object.values(bindings)) await refreshInChrome(entry, profile);
}

chrome.tabs.onUpdated.addListener(async (tabID, change, tab) => {
  if (backgroundTabs.has(tabID)) return;
  if (change.url || change.status) {
    try { if (await syncConnectionTab(tab, change.url || tab.url)) return; } catch { /* Await the next update. */ }
  }
  if (change.status !== "complete" || !readableSource(tab.url)) return;
  const { profile, bindings = {} } = await chrome.storage.local.get(["profile", "bindings"]);
  const entry = Object.values(bindings).find(binding => binding.url === usageURL(tab.url));
  if (!profile || !entry) return;
  await new Promise(resolve => setTimeout(resolve, 1400));
  try {
    const updated = await chrome.tabs.get(tabID);
    if (usageURL(updated.url) !== entry.url) return;
    const binding = { accountID: entry.accountID, pairCode: entry.pairCode };
    const reply = await pull(updated, entry.source, binding, profile);
    if (reply?.error === "该配对已失效。") await forgetBinding(entry);
  } catch { /* Keep the last verified reading. */ }
});

chrome.tabs.onActivated.addListener(({ tabId }) => {
  const temporary = backgroundTabs.get(tabId);
  if (temporary) {
    temporary.adopted = true;
    return;
  }
  chrome.tabs.get(tabId).then(tab => syncConnectionTab(tab, tab.url)).catch(() => {});
});

chrome.tabs.onRemoved.addListener(tabID => {
  chrome.storage.session.remove("connection:" + tabID).catch(() => {});
});

chrome.alarms.onAlarm.addListener(({ name }) => {
  if (name === "sampleUsage") refreshAll().catch(() => {});
  if (name === "cursorRefreshPort") ensureRefreshAlarm().catch(() => {});
});

chrome.runtime.onInstalled.addListener(async () => {
  await ensureRefreshAlarm();
  for (const tab of await chrome.tabs.query({})) {
    if (!readConnectionMarker(tab.url)) continue;
    syncConnectionTab(tab, tab.url).catch(() => {});
  }
});

chrome.runtime.onStartup.addListener(() => {
  ensureRefreshAlarm().catch(() => {});
});

ensureRefreshAlarm().catch(() => {});

chrome.runtime.onMessage.addListener((request, sender, sendResponse) => {
  if (sender.id !== chrome.runtime.id || request?.type !== "connect") return;
  connect(request).then(sendResponse, error => {
    const message = String(error?.message || "");
    sendResponse({
      error: /native messaging host|native host/i.test(message) ?
        "请先在 Token Board 账号设置中启用浏览器连接。" : "同步未完成。请检查网页登录状态并重试。"
    });
  });
  return true;
});
