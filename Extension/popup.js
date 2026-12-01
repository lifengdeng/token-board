const form = document.querySelector("form");
const instruction = document.querySelector("#instruction");
const status = document.querySelector("#status");
const button = form.querySelector("button");
let currentTab;
let optionalPermission;

function inspectTab() {
  return chrome.tabs.query({ active: true, currentWindow: true }).then(async ([tab]) => {
    const source = readableSource(tab?.url);
    form.hidden = true;
    optionalPermission = null;
    if (!source) {
      instruction.textContent = "扩展已安装。请回到 Token Board，在「添加账号」中选择服务并发起连接。";
      return null;
    }
    if (source === "cursor" || source === "grok") {
      const permission = { origins: [new URL(tab.url).origin + "/*"] };
      if (!await chrome.permissions.contains(permission)) optionalPermission = permission;
    }
    const label = source === "grok" ? "Grok" : "Cursor";
    instruction.textContent = optionalPermission
      ? `允许访问这个 ${label} 用量网站后，Token Board 会立即同步。`
      : source === "workbuddy"
        ? "同步当前登录的 WorkBuddy 账号。找不到账号时，请展开页面上的头像菜单。"
        : "同步当前登录账号的用量。同步后可以关闭用量页。";
    button.textContent = optionalPermission ? "授权并同步" : "同步当前用量";
    currentTab = tab;
    button.disabled = false;
    form.hidden = false;
    return tab;
  }).catch(() => {
    instruction.textContent = "无法读取当前标签页。可以回到 Token Board 重新发起连接。";
    return null;
  });
}

inspectTab();

form.addEventListener("submit", async event => {
  event.preventDefault();
  const tab = currentTab;
  if (!tab) return;
  button.disabled = true;
  try {
    if (optionalPermission) {
      if (!await chrome.permissions.request(optionalPermission)) {
        status.textContent = "等待网站授权。";
        return;
      }
      optionalPermission = null;
      button.textContent = "同步当前用量";
    }
    status.textContent = "正在读取…";
    const response = await chrome.runtime.sendMessage({ type: "connect", tabID: tab.id });
    status.textContent = response?.ok ? "已同步。可以在 Token Board 查看。" : response?.error || "同步未完成。";
  } catch {
    status.textContent = "同步未完成。请保持官方用量页打开后重试。";
  } finally {
    button.disabled = false;
  }
});
