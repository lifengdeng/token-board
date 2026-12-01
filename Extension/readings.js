function readableSource(rawURL) {
  let url;
  try { url = new URL(rawURL); } catch { return null; }
  if (url.protocol !== "https:") return null;
  if (url.hostname === "gemini.google.com" && /^\/(?:u\/\d+\/)?usage\/?$/.test(url.pathname)) return "gemini";
  if (url.hostname === "one.google.com" && /^\/(?:u\/\d+\/)?ai\/activity\/?$/.test(url.pathname)) return "googleOne";
  if (["cursor.com", "www.cursor.com"].includes(url.hostname) &&
      /^\/dashboard(?:\/(?:spending|usage|billing))?\/?$/.test(url.pathname)) return "cursor";
  if (url.hostname === "grok.com" && /^\/dashboard(?:\/usage)?\/?$/.test(url.pathname)) return "grok";
  const hosts = ["workbuddy.cn", "www.workbuddy.cn", "www.codebuddy.cn", "www.workbuddy.ai"];
  if (hosts.includes(url.hostname) && !/^\/(?:docs|chat|pricing|announcement)(?:\/|$)/.test(url.pathname)) return "workbuddy";
  return null;
}

function extractIdentity(lines) {
  const email = new Set();
  const phone = new Set();
  for (const line of lines) {
    if (typeof line !== "string" || line.trim().length > 150) continue;
    for (const address of line.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/ig) || []) {
      email.add(address.toLowerCase());
    }
    for (const number of line.match(/(?<!\d)1[3-9]\d(?:\d{4}|\*{4})\d{4}(?!\d)/g) || []) {
      phone.add(number);
    }
  }
  if (email.size === 1) return [...email][0];
  return !email.size && phone.size === 1 ? [...phone][0] : "";
}

function endTime(text, now) {
  const date = new Date(now);
  const relative = text.match(/(?:resets?\s+in|还有|剩余)\s*((?:\d+\s*(?:d(?:ays?)?|h(?:ours?)?|m(?:in(?:utes?)?)?|天|小时|分钟)(?![a-z])[\s,，]*){1,3})/i);
  if (relative) {
    const scales = { d: 1440, h: 60, m: 1, 天: 1440, 小时: 60, 分钟: 1 };
    let minutes = 0;
    for (const [, quantity, unit] of relative[1].matchAll(/(\d+)\s*([dhm]|天|小时|分钟)/gi)) {
      minutes += Number(quantity) * scales[unit.toLowerCase()];
    }
    return minutes > 0 ? Math.floor((now + minutes * 60000) / 1000) : undefined;
  }

  // Require an explicit reset/expiration anchor prefix so unrelated timestamps (e.g. billing logs) are never misread.
  const full = text.match(/(?:重置[于时间：:\s]*|resets?\s+(?:at|on)\s+|next\s+reset[\s:：]*)(?:(\d{4})[-/年])?(\d{1,2})[-/月](\d{1,2})日?\s+(\d{1,2}):(\d{2})/i);
  if (full) {
    const hasYear = Boolean(full[1]);
    const year = Number(full[1] || date.getFullYear());
    const month = Number(full[2]);
    const day = Number(full[3]);
    const hour = Number(full[4]);
    const minute = Number(full[5]);
    if (month >= 1 && month <= 12 && day >= 1 && day <= 31 && hour <= 23 && minute <= 59) {
      const candidate = new Date(year, month - 1, day, hour, minute, 0, 0);
      if (candidate.getMonth() === month - 1 && candidate.getDate() === day) {
        if (!hasYear && date.getMonth() === 11 && candidate.getMonth() === 0) {
          candidate.setFullYear(year + 1);
        }
        return Math.floor(candidate.getTime() / 1000);
      }
    }
  }

  const named = text.match(/resets?\s+on\s+([A-Za-z]+\s+\d{1,2}|\d{1,2}\s+[A-Za-z]+),?\s+(?:at\s+)?(\d{1,2}:\d{2}(?:\s*[AP]M)?)/i);
  if (named) {
    const reset = new Date(Date.parse(named[1] + " " + date.getFullYear() + " " + named[2]));
    if (Number.isFinite(reset.getTime())) {
      if (date.getMonth() === 11 && reset.getMonth() === 0) reset.setFullYear(date.getFullYear() + 1);
      return Math.floor(reset.getTime() / 1000);
    }
  }

  const clock = text.match(/(?:resets?\s+at|今天|重置时间[：:\s]*)\s*(\d{1,2}):(\d{2})\s*([AP]M)?/i);
  if (!clock) return undefined;
  let hour = Number(clock[1]);
  const minute = Number(clock[2]);
  if (clock[3]) hour = hour % 12 + (clock[3].toUpperCase() === "PM" ? 12 : 0);
  if (hour > 23 || minute > 59) return undefined;
  date.setHours(hour, minute, 0, 0);
  if (date.getTime() < now) date.setDate(date.getDate() + 1);
  return Math.floor(date.getTime() / 1000);
}

function quota(text) {
  const labels = [
    ["fiveHour", /(?:\b(?:5|five)[ -]?hour\b|5\s*小时|当前用量|当前使用量|current usage|short.term limit)/i],
    ["weekly", /(?:\bweekly(?:\s+(?:usage|limit))?\b|\b7[ -]?day\b|本周|每周|周用量|周限额)/i]
  ];
  const lines = text.split(/\n+/).map(line => line.trim()).filter(Boolean);
  const windows = {};
  for (const [key, label] of labels) {
    for (let index = 0; index < lines.length; index++) {
      if (!label.test(lines[index])) continue;
      let end = index + 1;
      while (end < Math.min(index + 7, lines.length)) {
        if (labels.some(([other, pattern]) => other !== key && pattern.test(lines[end]))) break;
        end++;
      }
      const section = lines.slice(index, end).join("\n");
      const used = section.match(/(?:used|已用|已使用|已消耗|使用率)\s*[:：]?\s*(\d{1,3}(?:\.\d+)?)\s*%/i) ||
        section.match(/(\d{1,3}(?:\.\d+)?)\s*%\s*(?:used|已用|已使用|已消耗)/i);
      const remaining = section.match(/(?:remaining|剩余)\s*[:：]?\s*(\d{1,3}(?:\.\d+)?)\s*%/i) ||
        section.match(/(\d{1,3}(?:\.\d+)?)\s*%\s*(?:left|remaining|剩余)/i);
      const percent = used ? Number(used[1]) : remaining ? 100 - Number(remaining[1]) : NaN;
      if (!Number.isFinite(percent) || percent < 0 || percent > 100) continue;
      windows[key] = { used: percent, resetsAt: endTime(section, Date.now()) };
      break;
    }
  }
  return windows;
}

function findCredits(text, label) {
  const number = "([0-9]+(?:[,，][0-9]{3})*(?:\\.[0-9]+)?)";
  const after = new RegExp("(?:^|\\n)\\s*(?:" + label + ")\\s*[:：]?\\s*" + number, "i");
  const before = new RegExp("(?:^|\\n)\\s*" + number + "\\s*(?:" + label + ")(?:\\s|$)", "i");
  const found = text.match(after) || text.match(before);
  return found ? Number(found[1].replace(/[,，]/g, "")) : undefined;
}

function cursorReset(text, now) {
  const anchor = text.match(/(?:resets?\s+(?:on\s+)?|next\s+reset[\s:：]*|重置(?:日期|于)?[\s:：]*)([^\n]+)/i);
  if (!anchor) return {};
  const resetsAt = endTime(anchor[0], now);
  if (resetsAt) return { resetsAt };
  const date = new Date(now);
  const raw = anchor[1].trim();
  const iso = raw.match(/^(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})/);
  const named = raw.match(/^([A-Za-z]{3,9}\s+\d{1,2}|\d{1,2}\s+[A-Za-z]{3,9})(?:,?\s+(\d{4}))?/);
  const local = raw.match(/^(\d{1,2})月(\d{1,2})日/);
  let result;
  if (iso || local) {
    const [year, month, day] = iso ? iso.slice(1) : [date.getFullYear(), ...local.slice(1)];
    result = new Date(Number(year), Number(month) - 1, Number(day));
    if (result.getMonth() !== Number(month) - 1 || result.getDate() !== Number(day)) return {};
  } else if (named) {
    result = new Date(Date.parse(named[1] + " " + (named[2] || date.getFullYear())));
  } else {
    return {};
  }
  if (!Number.isFinite(result.getTime())) return {};
  if (!(iso || named?.[2]) && date.getMonth() === 11 && result.getMonth() === 0)
    result.setFullYear(date.getFullYear() + 1);
  const two = value => String(value).padStart(2, "0");
  return { resetDate: [result.getFullYear(), two(result.getMonth() + 1), two(result.getDate())].join("-") };
}

function parseCursorOrGrokText(text) {
  const lines = text.split(/\n+/).map(line => line.trim()).filter(Boolean);
  const groups = [
    ["cursorModels", /^(?:Cursor\s+Models|Cursor 模型|First[- ]party models)(?:$|[\s:：])/i],
    ["otherModels", /^(?:Other\s+Models|其他模型|Third[- ]party models)(?:$|[\s:：])/i],
    ["weekly", /^(?:Weekly\s+(?:usage|limit|pool|allowance)|每周(?:用量|额度|限额)|本周用量)(?:$|[\s:：])/i],
    ["included", /^(?:Included\s+(?:usage|allowance)|套餐(?:内)?(?:用量|额度))(?:$|[\s:：])/i]
  ];
  const now = Date.now();
  const monthlyResetLine = lines.find(line => /\busage limits? resets?\b|(?:月度|每月|账单周期).*重置/i.test(line));
  const firstGroup = lines.findIndex(line => groups.some(([key, heading]) => key !== "included" && heading.test(line)));
  const header = firstGroup === -1 ? text : lines.slice(0, firstGroup).join("\n");
  const explicitMonthlyReset = cursorReset(monthlyResetLine || "", now);
  const monthlyReset = Object.keys(explicitMonthlyReset).length ? explicitMonthlyReset : cursorReset(header, now);
  const windows = {};
  for (const [key, heading] of groups) {
    for (let index = 0; index < lines.length; index++) {
      if (!heading.test(lines[index])) continue;
      let end = index + 1;
      while (end < Math.min(index + 5, lines.length) &&
             !groups.some(([, next]) => next.test(lines[end])) &&
             !/^(?:On[- ]Demand|Prepaid|Additional usage credits|按量)/i.test(lines[end])) end++;
      const section = lines.slice(index, end).join("\n");
      const explicit = section.match(/(?<![\d.])(\d{1,3}(?:\.\d+)?)\s*%\s*(used|consumed|remaining|left|已用|已使用|剩余)/i);
      const prefixed = section.match(/(used|consumed|remaining|left|已用|已使用|剩余)\s*[:：]?\s*(\d{1,3}(?:\.\d+)?)\s*%/i);
      if (!explicit && !prefixed) continue;
      const percent = Number(explicit?.[1] ?? prefixed[2]);
      if (percent > 100) continue;
      const isRemaining = /remaining|left|剩余/i.test(explicit?.[2] ?? prefixed[1]);
      const sectionReset = cursorReset(section, now);
      const reset = Object.keys(sectionReset).length || key === "weekly" ? sectionReset : monthlyReset;
      windows[key] = { used: isRemaining ? 100 - percent : percent, ...reset };
      break;
    }
  }
  if (windows.cursorModels || windows.otherModels || windows.weekly) delete windows.included;
  const money = label => {
    const match = text.match(new RegExp("(?:^|\\n)\\s*(?:" + label + ")\\s*[:：]?\\s*(?:US)?\\$\\s*([\\d,]+(?:\\.\\d{1,4})?)", "i"));
    return match ? Number(match[1].replaceAll(",", "")) : undefined;
  };
  const prepaid = money("Prepaid (?:credit(?: balance)?|balance)|Additional usage credits balance|预付余额");
  const onDemand = money("On[- ]Demand(?: (?:Usage|Spent|Spending)(?: total)?)?|按量消费");
  if (!Object.keys(windows).length && !Number.isFinite(prepaid) && !Number.isFinite(onDemand)) return null;
  const planPattern = "Hobby|Start|Pro\\+?|Ultra|Teams(?: Standard| Premium)?|Enterprise|SuperGrok|Super|Premium|Plus|Free";
  const labeledPlan = text.match(new RegExp("(?:Current Plan|Your Plan|当前套餐)\\s*[:：]?\\s*(" + planPattern + ")(?=\\s|$)", "i"));
  const standalonePlan = new RegExp("^(?:" + planPattern + ")$", "i");
  const plan = labeledPlan?.[1] || lines.find(line => standalonePlan.test(line)) || "";
  const accountType = /^(?:Teams|Enterprise)/i.test(plan) ? "workspace" : plan ? "personal" : undefined;
  return { windows, prepaid, onDemand, plan, accountType };
}

/**
 * Structured API parser for Cursor `/api/usage-summary` + `/api/auth/me`.
 * Returns `{ reading, identity }` or `null` when the payload lacks recognized quota fields (triggering DOM fallback).
 */
function parseCursorAPISummary(summary, user) {
  if (!summary || typeof summary !== "object") return null;
  const identity = extractIdentity([user?.email, summary?.email].filter(Boolean));
  if (!identity) return null;

  const cycleEndRaw = summary.billingCycleEnd || summary.cycleEnd || summary.resetDate;
  let resetInfo = {};
  if (typeof cycleEndRaw === "string" && cycleEndRaw) {
    const parsed = Date.parse(cycleEndRaw);
    if (Number.isFinite(parsed)) {
      const d = new Date(parsed);
      const two = v => String(v).padStart(2, "0");
      resetInfo = {
        resetsAt: Math.floor(parsed / 1000),
        resetDate: [d.getUTCFullYear(), two(d.getUTCMonth() + 1), two(d.getUTCDate())].join("-")
      };
    }
  }

  const windows = {};
  const individual = summary.individualUsage || summary;
  const planUsage = individual?.plan;

  const extractUsedPercent = bucket => {
    if (!bucket || typeof bucket !== "object") return undefined;
    if (Number.isFinite(bucket.totalPercentUsed) && bucket.totalPercentUsed >= 0 && bucket.totalPercentUsed <= 100) {
      return bucket.totalPercentUsed;
    }
    if (Number.isFinite(bucket.apiPercentUsed) && bucket.apiPercentUsed >= 0 && bucket.apiPercentUsed <= 100) {
      return bucket.apiPercentUsed;
    }
    if (Number.isFinite(bucket.used) && Number.isFinite(bucket.limit) && bucket.limit > 0) {
      return Math.min(100, Math.max(0, (bucket.used / bucket.limit) * 100));
    }
    return undefined;
  };

  if (planUsage) {
    const autoPct = Number.isFinite(planUsage.autoPercentUsed) ? planUsage.autoPercentUsed : undefined;
    const apiPct = Number.isFinite(planUsage.apiPercentUsed) ? planUsage.apiPercentUsed : undefined;
    if (autoPct !== undefined && autoPct >= 0 && autoPct <= 100 && apiPct !== undefined && apiPct >= 0 && apiPct <= 100) {
      windows.cursorModels = { used: autoPct, ...resetInfo };
      windows.otherModels = { used: apiPct, ...resetInfo };
    } else {
      const totalPct = extractUsedPercent(planUsage);
      if (totalPct !== undefined) {
        windows.included = { used: totalPct, ...resetInfo };
      }
    }
  }

  if (individual?.weekly) {
    const weeklyPct = extractUsedPercent(individual.weekly);
    if (weeklyPct !== undefined) windows.weekly = { used: weeklyPct };
  }

  let onDemand;
  if (individual?.onDemand && Number.isFinite(individual.onDemand.used) && individual.onDemand.used >= 0) {
    // Cursor API reports cents for monetary fields (e.g. 321 => $3.21)
    onDemand = Number((individual.onDemand.used / 100).toFixed(4));
  }

  let prepaid;
  if (individual?.prepaid && Number.isFinite(individual.prepaid.remaining) && individual.prepaid.remaining >= 0) {
    prepaid = Number((individual.prepaid.remaining / 100).toFixed(4));
  }

  if (!Object.keys(windows).length && !Number.isFinite(onDemand) && !Number.isFinite(prepaid)) {
    return null;
  }

  const membershipMap = {
    free: "Free",
    hobby: "Hobby",
    pro: "Pro",
    pro_plus: "Pro+",
    ultra: "Ultra",
    team: "Teams",
    teams: "Teams",
    enterprise: "Enterprise"
  };
  const rawPlan = String(summary.membershipType || user?.membershipType || "").toLowerCase();
  const plan = membershipMap[rawPlan] || "";
  const accountType = /^(?:Teams|Enterprise)$/i.test(plan) ? "workspace" : plan ? "personal" : undefined;

  return {
    identity,
    reading: { windows, prepaid, onDemand, plan, accountType }
  };
}

function parseReading(source, text) {
  if (source === "cursor" || source === "grok") return parseCursorOrGrokText(text);
  if (source === "gemini") {
    const windows = quota(text);
    if (!Object.keys(windows).length) return null;
    const titles = text.split(/\n+/).map(line => line.trim().replace(
      /^(?:(?:current|your)\s+(?:plan|subscription)|(?:当前|你的|您的)(?:套餐|订阅))\s*[:：]\s*/i, ""
    ));
    const plan = titles.find(line => /^(?:Google AI\s+)?(?:Ultra(?:\s*(?:(?:5|10|20)[x×]|[(（]\s*(?:5|10|20)[x×]\s*[)）]))?|Pro|Plus|Free|Standard)$/i.test(line))
      ?.replace(/\b(?:ultra|pro|plus|free|standard)\b/gi, word => word[0].toUpperCase() + word.slice(1).toLowerCase())
      .replace(/\s*[(（]?\s*(5|10|20)[x×]\s*[)）]?$/i, " $1X");
    const workspace = titles.some(line => /^Google Workspace$/i.test(line));
    return {
      windows,
      plan: plan || (workspace ? "Google Workspace" : ""),
      accountType: workspace ? "workspace" : plan ? "personal" : undefined
    };
  }
  if (source === "googleOne") {
    const credits = findCredits(text, "AI 积分余额|剩余 AI 积分|剩余积分|AI credits balance|available AI credits|remaining AI credits");
    return Number.isFinite(credits) ? { credits } : null;
  }
  if (source !== "workbuddy" || !/套餐与用量|订阅和用量|订阅与用量|用量管理|套餐与积分|usage\s+(?:and|&)\s+plans|subscription\s+(?:and|&)\s+usage|credits balance/i.test(text)) return null;
  const credits = findCredits(text, "剩余积分(?:总额)?|总剩余积分|积分余额|可用积分(?:总额)?|credits balance|available credits|remaining credits");
  if (!Number.isFinite(credits)) return null;
  const plan = text.match(/(?:当前套餐|当前版本|当前订阅)[：:\s]*(体验版|标准版|高级版|旗舰版|企业旗舰版|企业专享版|企业版)/);
  const expires = text.match(/(?:到期时间|有效期至|到期日期)[：:\s]*(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})/);
  return {
    credits,
    plan: plan ? plan[1] : "",
    accountType: plan ? (plan[1].startsWith("企业") ? "workspace" : "personal") : undefined,
    expiration: expires ? [expires[1], expires[2].padStart(2, "0"), expires[3].padStart(2, "0")].join("-") : undefined
  };
}

if (typeof module !== "undefined") {
  module.exports = { readableSource, parseReading, parseCursorAPISummary, extractIdentity, endTime };
}
