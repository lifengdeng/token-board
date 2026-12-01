const assert = require("node:assert/strict");
const { readableSource, parseReading, parseCursorAPISummary, extractIdentity, endTime } = require("../Extension/readings.js");

assert.equal(readableSource("https://gemini.google.com/u/2/usage"), "gemini");
assert.equal(readableSource("https://gemini.google.com/app/private-chat"), null);
assert.equal(readableSource("https://www.workbuddy.cn/docs/workbuddy/Usage"), null);
assert.equal(readableSource("https://one.google.com/ai/activity"), "googleOne");
assert.equal(readableSource("https://other.example/usage"), null);
assert.equal(readableSource("https://cursor.com/dashboard/spending"), "cursor");
assert.equal(readableSource("https://grok.com/dashboard/usage"), "grok");
assert.equal(readableSource("https://grok.com/c/123"), null);
assert.equal(readableSource("https://cursor.com/dashboard/api-keys"), null);

assert.equal(extractIdentity(["Google Account: Example (SAMPLE@EXAMPLE.COM)"]), "sample@example.com");
assert.equal(extractIdentity(["sample@example.com", "other@example.com"]), "");
assert.equal(extractIdentity(["WorkBuddy · 138****6543"]), "138****6543");

// Unanchored timestamps (e.g. billing logs) must NOT be misread as reset times.
assert.equal(endTime("Last invoice 2026-11-30 09:00", new Date(2026, 11, 1).getTime()), undefined);
// Year rollover for anchor-prefixed month/day timestamps without a year.
assert.equal(
  endTime("重置于 1月3日 11:33", new Date(2026, 11, 31).getTime()),
  new Date(2027, 0, 3, 11, 33).getTime() / 1000
);

const gemini = parseReading("gemini", "Ultra 5X\nCurrent usage\n28% used\nResets at 2:35 PM\nWeekly limit\n91% remaining");
assert.equal(gemini.windows.fiveHour.used, 28);
assert.equal(gemini.windows.weekly.used, 9);
assert.ok(gemini.windows.fiveHour.resetsAt > 0);
assert.equal(gemini.plan, "Ultra 5X");

const workspace = parseReading("gemini", "Google Workspace\nWeekly limit\n20% used");
assert.equal(workspace.plan, "Google Workspace");
assert.equal(workspace.accountType, "workspace");
assert.equal(parseReading("gemini", "当前套餐：Google AI Ultra 5X\n每周\n本周剩余 91%").plan, "Google AI Ultra 5X");
assert.equal(parseReading("gemini", "Your plan: Google AI ULTRA (10×)\nWeekly limit\n91% remaining").plan, "Google AI Ultra 10X");
assert.equal(parseReading("gemini", "Ultra 20x\nWeekly limit\n91% remaining").plan, "Ultra 20X");
assert.equal(parseReading("gemini", "Weekly limit\n20% used\nUpgrade to Google AI Ultra").plan, "");

const englishUsage = parseReading("gemini", "Usage limits\nULTRA\nCurrent usage\n0% used Resets at 14:33\nWeekly limit Resets on 3 Dec at 11:33 0% used");
assert.equal(englishUsage.plan, "Ultra");
assert.equal(englishUsage.windows.fiveHour.used, 0);
assert.equal(englishUsage.windows.weekly.used, 0);
assert.ok(englishUsage.windows.weekly.resetsAt > 0);
assert.equal(endTime("Resets on 3 Jan at 11:33", new Date(2026, 11, 31).getTime()),
             new Date(2027, 0, 3, 11, 33).getTime() / 1000);
const observed = new Date(2026, 11, 1).getTime();
assert.equal(endTime("Resets in 6 days, 18 hours", observed), observed / 1000 + 6 * 86400 + 18 * 3600);
assert.equal(endTime("Resets in 1h30m", observed), observed / 1000 + 90 * 60);
assert.equal(endTime("本周剩余 91%\n还有 2天3小时", observed), observed / 1000 + 2 * 86400 + 3 * 3600);
assert.equal(parseReading("gemini", "每周\n本周剩余 91%\n没有使用量").windows.weekly.used, 9);
assert.equal(parseReading("gemini", "仅套餐 100%"), null);
assert.equal(parseReading("googleOne", "AI 积分余额\n1,240").credits, 1240);
assert.deepEqual(parseReading("workbuddy", "套餐与用量\n当前套餐：标准版\n积分余额\n2,480.5\n到期时间：2026-12-20"),
                 { credits: 2480.5, plan: "标准版", expiration: "2026-12-20", accountType: "personal" });
assert.equal(parseReading("workbuddy", "套餐与用量\n当前套餐：企业旗舰版\n积分余额\n500").accountType, "workspace");
assert.equal(parseReading("workbuddy", "购买积分\n积分余额 100"), null);

const cursor = parseReading("cursor", "Current Plan: Pro+\nIncluded Usage\nResets on Dec 15, 2026\nCursor Models\n24% used\nOther Models\n81% remaining\nOn-Demand Spending\n$3.21");
assert.equal(cursor.plan, "Pro+");
assert.deepEqual(cursor.windows, {
    cursorModels: { used: 24, resetDate: "2026-12-15" },
    otherModels: { used: 19, resetDate: "2026-12-15" },
});
assert.equal(cursor.onDemand, 3.21);

// Cursor structured API parser
const apiParsed = parseCursorAPISummary(
  {
    membershipType: "pro_plus",
    billingCycleEnd: "2026-12-15T00:00:00Z",
    individualUsage: {
      plan: { autoPercentUsed: 12, apiPercentUsed: 39 },
      onDemand: { used: 321 }
    }
  },
  { email: "USER@example.com" }
);
assert.equal(apiParsed.identity, "user@example.com");
assert.equal(apiParsed.reading.plan, "Pro+");
assert.equal(apiParsed.reading.windows.cursorModels.used, 12);
assert.equal(apiParsed.reading.windows.otherModels.used, 39);
assert.equal(apiParsed.reading.windows.cursorModels.resetDate, "2026-12-15");
assert.equal(apiParsed.reading.onDemand, 3.21);

// Independent Grok parser
const grok = parseReading("grok", "Current Plan: SuperGrok\nWeekly usage\nRemaining 62%\nResets on 2026-12-15 08:10\nPrepaid credit balance\n$20");
assert.equal(grok.plan, "SuperGrok");
assert.equal(grok.windows.weekly.used, 38);
assert.equal(grok.windows.weekly.resetsAt, new Date(2026, 11, 15, 8, 10).getTime() / 1000);
assert.equal(grok.prepaid, 20);

assert.equal(parseReading("cursor", "Cursor Models\n1000% used"), null);
assert.equal(parseReading("cursor", "Marketing plans up to 80% off"), null);
console.log("Verified quota, Cursor API summary, Grok, identity, and date-rollover parsing.");
