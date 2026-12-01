const form = document.querySelector("form");
const instruction = document.querySelector("#instruction");
const status = document.querySelector("#status");
const button = form.querySelector("button");
let currentTab;
let cursorPermission;

function inspectTab() {
  return chrome.tabs.query({ active: true, currentWindow: true }).then(async ([tab]) => {
    const source = readableSource(tab?.url);
    form.hidden = true;
    cursorPermission = null;
    if (!source) {
      instruction.textContent = "扩展已安装。请回到 Token Board，在「添加账号」中选择服务并发起连接。";
      return null;
    }
    if (source === "cursor") {
      const permission = { origins: [new URL(tab.url).origin + "/*"] };
      if (!await chrome.permissions.contains(permission)) cursorPermission = permission;
    }
    instruction.textContent = cursorPermission ? "允许访问这个 Cursor 用量网站后，Token Board 会立即同步。" : source === "workbuddy" ?
      "同步当前登录的 WorkBuddy 账号。找不到账号时，请展开页面上的头像菜单。" :
      "同步当前登录账号的用量。同步后可以关闭用量页。";
    button.textContent = cursorPermission ? "授权并同步" : "同步当前用量";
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
    if (cursorPermission) {
      if (!await chrome.permissions.request(cursorPermission)) {
        status.textContent = "等待网站授权。";
        return;
      }
      cursorPermission = null;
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
