(() => {
  "use strict";

  const FALLBACK_RELEASES = {
    version: "0.2.0",
    builtAt: "2026-11-27",
    checksumsUrl: "./downloads/SHA256SUMS.txt",
    platforms: {
      macos: {
        name: "macOS",
        minOs: "macOS 14.0+",
        arch: "arm64",
        mode: "direct",
        primary: {
          label: "下载 macOS 磁盘映像 (.dmg)",
          filename: "ZhuoInput-0.2.0-macOS.dmg",
          url: "./downloads/ZhuoInput-0.2.0-macOS.dmg",
          sizeLabel: "-- MB",
          sha256: "",
        },
        secondary: {
          label: "下载用户空间安装器 (.pkg)",
          filename: "ZhuoInput-0.2.0-macOS.pkg",
          url: "./downloads/ZhuoInput-0.2.0-macOS.pkg",
          sizeLabel: "-- MB",
          sha256: "",
        },
      },
      windows: {
        name: "Windows",
        minOs: "Windows 10 / 11",
        arch: "x64 + ARM64",
        mode: "direct",
        primary: {
          label: "下载 Windows 64 位安装包 (.exe)",
          filename: "ZhuoInputSetup-0.2.0-x64.exe",
          url: "./downloads/ZhuoInputSetup-0.2.0-x64.exe",
          sizeLabel: "-- MB",
          sha256: "",
          arch: "x64 (含 x86 WoW64)",
        },
        secondary: {
          label: "下载 Windows ARM64 安装包 (.exe)",
          filename: "ZhuoInputSetup-0.2.0-arm64.exe",
          url: "./downloads/ZhuoInputSetup-0.2.0-arm64.exe",
          sizeLabel: "-- MB",
          sha256: "",
          arch: "ARM64 (含 x86 WoW64)",
        },
      },
      android: {
        name: "Android",
        minOs: "Android 7.0+",
        arch: "arm64-v8a + x86_64",
        mode: "direct",
        primary: {
          label: "下载 Android 安装包 (.apk)",
          filename: "ZhuoInput-0.2.0-Android.apk",
          url: "./downloads/ZhuoInput-0.2.0-Android.apk",
          sizeLabel: "-- MB",
          sha256: "",
        },
      },
      ios: {
        name: "iOS / iPadOS",
        minOs: "iOS 15.0+",
        mode: "store",
        isDefaultStoreUrl: true,
        storeUrl: "https://apps.apple.com/cn/app/zhuoinput/id6740000000",
        label: "前往 App Store 下载 ↗",
      },
      harmonyos: {
        name: "HarmonyOS NEXT",
        minOs: "API 12+",
        mode: "store",
        isDefaultStoreUrl: true,
        storeUrl: "https://appgallery.huawei.com/app/detail?id=com.youdroid.inputmethod.zhuo",
        label: "前往华为应用市场下载 ↗",
      },
    },
  };

  // ---------- Toast ----------
  let toastTimer = null;
  function showToast(msg) {
    const el = document.getElementById("toast");
    if (!el) return;
    el.textContent = msg;
    el.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      el.hidden = true;
    }, 2200);
  }

  async function copyText(text) {
    if (!text) return;
    try {
      await navigator.clipboard.writeText(text);
      showToast("已复制到剪贴板");
    } catch {
      const ta = document.createElement("textarea");
      ta.value = text;
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      ta.remove();
      showToast("已复制到剪贴板");
    }
  }

  // ---------- Theme Toggle ----------
  const rootEl = document.documentElement;
  const savedTheme = localStorage.getItem("zhuo-theme");
  if (savedTheme === "dark" || savedTheme === "light") {
    rootEl.setAttribute("data-theme", savedTheme);
  } else if (window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches) {
    rootEl.setAttribute("data-theme", "dark");
  }

  document.getElementById("theme-toggle")?.addEventListener("click", () => {
    const next = rootEl.getAttribute("data-theme") === "dark" ? "light" : "dark";
    rootEl.setAttribute("data-theme", next);
    localStorage.setItem("zhuo-theme", next);
  });

  // ---------- OS Detection & Releases Binding ----------
  function detectPlatform() {
    const ua = navigator.userAgent || "";
    const platform = navigator.platform || "";
    if (/HarmonyOS|OpenHarmony/i.test(ua)) return "harmonyos";
    if (/Android/i.test(ua)) return "android";
    if (/iPhone|iPad|iPod/i.test(ua)) return "ios";
    if (/Win/i.test(platform) || /Windows/i.test(ua)) return "windows";
    if (/Mac/i.test(platform) || /Macintosh/i.test(ua)) return "macos";
    return "macos";
  }

  const copyPayloadStore = new Map();

  function applyReleases(data) {
    const ver = data.version || "0.2.0";
    document.querySelectorAll("[data-version]").forEach((el) => {
      el.textContent = `v${ver}`;
    });

    const builtAtEl = document.getElementById("release-built-at");
    if (builtAtEl && data.builtAt) {
      builtAtEl.textContent = data.builtAt.replace("T", " ").replace("Z", " UTC");
    }

    const p = data.platforms || {};
    if (p.macos) {
      const macMeta = document.getElementById("mac-meta");
      if (macMeta) macMeta.textContent = `${p.macos.minOs} · ${p.macos.arch}`;
      const dmgA = document.getElementById("dl-macos-dmg");
      const pkgA = document.getElementById("dl-macos-pkg");
      if (dmgA && p.macos.primary) {
        dmgA.href = p.macos.primary.url;
        document.getElementById("dl-macos-dmg-size").textContent = p.macos.primary.sizeLabel;
        if (p.macos.primary.sha256) {
          document.getElementById("hash-macos-dmg").textContent = `SHA256: ${p.macos.primary.sha256.slice(0, 16)}…`;
          copyPayloadStore.set("hash-macos-dmg-full", p.macos.primary.sha256);
        }
      }
      if (pkgA && p.macos.secondary) {
        pkgA.href = p.macos.secondary.url;
        document.getElementById("dl-macos-pkg-size").textContent = p.macos.secondary.sizeLabel;
      }
    }

    if (p.windows) {
      const x64A = document.getElementById("dl-win-x64");
      const armA = document.getElementById("dl-win-arm64");
      if (x64A && p.windows.primary) {
        x64A.href = p.windows.primary.url;
        document.getElementById("dl-win-x64-size").textContent = p.windows.primary.sizeLabel;
        if (p.windows.primary.sha256) {
          document.getElementById("hash-win-x64").textContent = `SHA256: ${p.windows.primary.sha256.slice(0, 16)}…`;
          copyPayloadStore.set("hash-win-x64-full", p.windows.primary.sha256);
        }
      }
      if (armA && p.windows.secondary) {
        armA.href = p.windows.secondary.url;
        document.getElementById("dl-win-arm64-size").textContent = p.windows.secondary.sizeLabel;
      }
    }

    if (p.android && p.android.primary) {
      const apkA = document.getElementById("dl-android-apk");
      if (apkA) {
        apkA.href = p.android.primary.url;
        document.getElementById("dl-android-apk-size").textContent = p.android.primary.sizeLabel;
        if (p.android.primary.sha256) {
          document.getElementById("hash-android-apk").textContent = `SHA256: ${p.android.primary.sha256.slice(0, 16)}…`;
          copyPayloadStore.set("hash-android-apk-full", p.android.primary.sha256);
        }
      }
    }

    if (p.ios?.storeUrl) {
      const iosA = document.getElementById("dl-ios-store");
      if (iosA) iosA.href = p.ios.storeUrl;
    }
    if (p.harmonyos?.storeUrl) {
      const hmA = document.getElementById("dl-harmony-store");
      if (hmA) hmA.href = p.harmonyos.storeUrl;
    }

    // Populate Checksum Table
    const rows = [];
    if (p.macos?.primary) rows.push({ item: p.macos.primary, arch: `macOS (${p.macos.arch})` });
    if (p.macos?.secondary) rows.push({ item: p.macos.secondary, arch: `macOS (${p.macos.arch})` });
    if (p.windows?.primary) rows.push({ item: p.windows.primary, arch: p.windows.primary.arch || "Windows x64" });
    if (p.windows?.secondary) rows.push({ item: p.windows.secondary, arch: p.windows.secondary.arch || "Windows ARM64" });
    if (p.android?.primary) rows.push({ item: p.android.primary, arch: p.android.arch || "Android" });

    const tbody = document.getElementById("checksum-tbody");
    if (tbody) {
      tbody.innerHTML = "";
      rows.forEach(({ item, arch }) => {
        const tr = document.createElement("tr");
        const shortHash = item.sha256 ? `${item.sha256.slice(0, 14)}…${item.sha256.slice(-8)}` : "待生成";

        const tdFile = document.createElement("td");
        const a = document.createElement("a");
        a.className = "inline-link";
        a.href = item.url;
        a.download = "";
        a.textContent = item.filename;
        tdFile.appendChild(a);

        const tdArch = document.createElement("td");
        tdArch.textContent = arch;

        const tdSize = document.createElement("td");
        tdSize.innerHTML = `<code>${item.sizeLabel}</code>`;

        const tdHash = document.createElement("td");
        tdHash.className = "checksum-hash";
        tdHash.title = item.sha256 || "";
        tdHash.textContent = shortHash;

        const tdAction = document.createElement("td");
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "copy-mini-btn";
        btn.textContent = "复制 SHA256";
        btn.addEventListener("click", () => copyText(item.sha256 || ""));
        tdAction.appendChild(btn);

        tr.append(tdFile, tdArch, tdSize, tdHash, tdAction);
        tbody.appendChild(tr);
      });
    }

    // Highlight detected OS card + Hero Primary CTA
    const detected = detectPlatform();
    document.querySelectorAll(".download-card").forEach((card) => {
      card.classList.toggle("is-highlighted", card.dataset.platform === detected);
    });

    const heroCta = document.getElementById("hero-primary-cta");
    const heroLabel = document.getElementById("hero-cta-label");
    const heroSub = document.getElementById("hero-cta-sub");
    const headerCta = document.getElementById("header-cta");

    const ctaMap = {
      macos: {
        href: p.macos?.primary?.url || "#download",
        download: true,
        label: `下载 macOS 版 v${ver} (.dmg)`,
        sub: `${p.macos?.primary?.sizeLabel || ""} · 兼容 macOS 14.0+`,
        header: "下载 macOS 版",
      },
      windows: {
        href: p.windows?.primary?.url || "#download",
        download: true,
        label: `下载 Windows 版 v${ver} (x64 .exe)`,
        sub: `${p.windows?.primary?.sizeLabel || ""} · 支持 Win10/11`,
        header: "下载 Windows 版",
      },
      android: {
        href: p.android?.primary?.url || "#download",
        download: true,
        label: `下载 Android 版 v${ver} (.apk)`,
        sub: `${p.android?.primary?.sizeLabel || ""} · arm64 + x86_64`,
        header: "下载 Android 版",
      },
      ios: {
        href: p.ios?.storeUrl || "#download",
        download: false,
        external: true,
        label: "前往 App Store 获取 iOS 版 ↗",
        sub: "缺省应用商店地址 · 零联网权限扩展",
        header: "App Store",
      },
      harmonyos: {
        href: p.harmonyos?.storeUrl || "#download",
        download: false,
        external: true,
        label: "前往华为应用市场获取 ↗",
        sub: "HarmonyOS NEXT · 缺省商店地址",
        header: "应用市场",
      },
    };

    const selected = ctaMap[detected] || ctaMap.macos;
    if (heroCta && heroLabel && heroSub) {
      heroCta.href = selected.href;
      if (selected.download) {
        heroCta.setAttribute("download", "");
      } else {
        heroCta.removeAttribute("download");
      }
      if (selected.external) {
        heroCta.target = "_blank";
        heroCta.rel = "noopener noreferrer";
      } else {
        heroCta.removeAttribute("target");
        heroCta.removeAttribute("rel");
      }
      heroLabel.textContent = selected.label;
      heroSub.textContent = selected.sub;
    }
    if (headerCta) {
      headerCta.textContent = selected.header;
    }
  }

  const initialData = window.ZHUO_RELEASES || FALLBACK_RELEASES;
  applyReleases(initialData);
  fetch("./releases.json")
    .then((r) => (r.ok ? r.json() : null))
    .then((json) => {
      if (json) applyReleases(json);
    })
    .catch(() => {
      /* file:// offline mode relies cleanly on window.ZHUO_RELEASES */
    });

  // Global copy delegation
  document.addEventListener("click", (ev) => {
    const btn = ev.target.closest("[data-copy-target], [data-copy-text]");
    if (!btn) return;
    if (btn.dataset.copyText) {
      copyText(btn.dataset.copyText);
      return;
    }
    const targetId = btn.dataset.copyTarget;
    if (copyPayloadStore.has(targetId)) {
      copyText(copyPayloadStore.get(targetId));
      return;
    }
    const targetEl = document.getElementById(targetId);
    if (targetEl) {
      copyText(targetEl.textContent.trim());
    }
  });

  // ---------- Interactive IME Sandbox ----------
  const LEXICON = {
    jintiantianqizhenbucuo: [
      { text: "今天天气真不错", hint: "整句首选" },
      { text: "今天天气真", hint: "5字锁词" },
      { text: "今天天气", hint: "4字锁词" },
      { text: "今天", hint: "2字锁词" },
      { text: "近", hint: "单字" },
    ],
    jintiantianqi: [
      { text: "今天天气", hint: "整句" },
      { text: "今天", hint: "前缀" },
      { text: "天", hint: "单字" },
    ],
    jintian: [
      { text: "今天", hint: "常用词" },
      { text: "金天", hint: "同音" },
      { text: "进", hint: "单字" },
    ],
    tianqi: [
      { text: "天气", hint: "常用词" },
      { text: "添置", hint: "联想" },
    ],
    zhenbucuo: [
      { text: "真不错", hint: "常用短语" },
      { text: "真", hint: "单字" },
    ],
    zhrmghg: [
      { text: "中华人民共和国", hint: "超级简拼" },
      { text: "中华人民", hint: "4字" },
      { text: "中华", hint: "2字" },
      { text: "张", hint: "单字" },
    ],
    zhuoshurufa: [
      { text: "卓输入法", hint: "整句首选" },
      { text: "卓", hint: "单字" },
      { text: "着", hint: "单字" },
      { text: "输入法", hint: "高频词" },
    ],
    zhuo: [
      { text: "卓", hint: "首选" },
      { text: "桌", hint: "同音" },
      { text: "捉", hint: "同音" },
      { text: "着", hint: "常用" },
      { text: "浊", hint: "同音" },
    ],
    shurufa: [
      { text: "输入法", hint: "常用词" },
      { text: "输入", hint: "前缀" },
      { text: "数", hint: "单字" },
    ],
    nihao: [
      { text: "你好", hint: "常用词" },
      { text: "拟好", hint: "同音" },
      { text: "泥好", hint: "同音" },
      { text: "你", hint: "单字" },
      { text: "拟", hint: "单字" },
    ],
    ni: [
      { text: "你", hint: "首选" },
      { text: "拟", hint: "同音" },
      { text: "泥", hint: "同音" },
      { text: "逆", hint: "同音" },
    ],
    hao: [
      { text: "好", hint: "首选" },
      { text: "号", hint: "同音" },
      { text: "毫", hint: "同音" },
      { text: "豪", hint: "同音" },
    ],
    nh: [
      { text: "你好", hint: "简拼" },
      { text: "女孩", hint: "简拼" },
      { text: "南海", hint: "简拼" },
      { text: "年华", hint: "简拼" },
      { text: "那好", hint: "简拼" },
    ],
    wind: [
      { text: "windows", hint: "英文联想" },
      { text: "wind", hint: "原词" },
      { text: "window", hint: "英文联想" },
    ],
  };

  function numberToRmbUpper(numStr) {
    const val = Number(numStr);
    if (!Number.isFinite(val) || val < 0 || val >= 1e12) return null;
    const digits = "零壹贰叁肆伍陆柒捌玖";
    const units = ["", "拾", "佰", "仟"];
    const bigUnits = ["", "万", "亿"];
    const [intPartRaw, decPartRaw = ""] = val.toFixed(2).split(".");
    let intPart = Number(intPartRaw);
    let res = "";
    if (intPart === 0) {
      res = "零元";
    } else {
      let groupIdx = 0;
      let zeroPending = false;
      while (intPart > 0) {
        const chunk = intPart % 10000;
        if (chunk === 0) {
          zeroPending = true;
        } else {
          let chunkStr = "";
          let c = chunk;
          let innerZero = false;
          for (let i = 0; i < 4 && c > 0; i++) {
            const d = c % 10;
            if (d === 0) {
              if (chunkStr !== "") innerZero = true;
            } else {
              if (innerZero) {
                chunkStr = "零" + chunkStr;
                innerZero = false;
              }
              chunkStr = digits[d] + units[i] + chunkStr;
            }
            c = Math.floor(c / 10);
          }
          if (chunk < 1000 && Math.floor(intPart / 10000) > 0) {
            chunkStr = "零" + chunkStr;
          }
          res = chunkStr + bigUnits[groupIdx] + (zeroPending ? "零" : "") + res;
          zeroPending = false;
        }
        intPart = Math.floor(intPart / 10000);
        groupIdx++;
      }
      res += "元";
    }
    const jiao = Number(decPartRaw[0] || 0);
    const fen = Number(decPartRaw[1] || 0);
    if (jiao === 0 && fen === 0) {
      res += "整";
    } else {
      if (jiao > 0) res += digits[jiao] + "角";
      else if (fen > 0) res += "零";
      if (fen > 0) res += digits[fen] + "分";
    }
    return res;
  }

  function safeEvalArithmetic(expr) {
    if (!/^[0-9+\-*/().\s]+$/.test(expr)) return null;
    try {
      const out = Function(`"use strict"; return (${expr});`)();
      if (typeof out === "number" && Number.isFinite(out)) {
        return Number.isInteger(out) ? String(out) : String(Number(out.toFixed(6)));
      }
    } catch {
      return null;
    }
    return null;
  }

  function getCandidates(raw) {
    if (!raw) return [];
    const lower = raw.toLowerCase();

    // Dynamic date/time macros
    const now = new Date();
    const pad = (n) => String(n).padStart(2, "0");
    const dateDash = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
    const dateCn = `${now.getFullYear()}年${now.getMonth() + 1}月${now.getDate()}日`;
    const timeStr = `${pad(now.getHours())}:${pad(now.getMinutes())}`;
    const weekdays = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"];

    if (lower === "rq") {
      return [
        { text: dateCn, hint: "日期宏" },
        { text: dateDash, hint: "ISO 日期" },
        { text: "日期", hint: "简拼" },
      ];
    }
    if (lower === "sj") {
      return [
        { text: timeStr, hint: "时间宏" },
        { text: "时间", hint: "简拼" },
        { text: "世界", hint: "简拼" },
      ];
    }
    if (lower === "xq") {
      return [
        { text: weekdays[now.getDay()], hint: "星期宏" },
        { text: "星期", hint: "简拼" },
      ];
    }

    // v-mode
    if (lower.startsWith("v") && raw.length > 1) {
      const body = raw.slice(1);
      const list = [];
      if (/^\d+(\.\d+)?$/.test(body)) {
        const rmb = numberToRmbUpper(body);
        if (rmb) list.push({ text: rmb, hint: "人民币大写" });
      }
      const calc = safeEvalArithmetic(body);
      if (calc !== null) {
        list.push({ text: calc, hint: "v模式计算" });
      }
      list.push({ text: body, hint: "v模式直通" });
      return list;
    }

    if (LEXICON[lower]) {
      return [...LEXICON[lower], { text: raw, hint: "英文原词" }];
    }

    // Prefix matching fallback
    const prefixHits = [];
    for (const [k, items] of Object.entries(LEXICON)) {
      if (k.startsWith(lower)) {
        prefixHits.push({ text: items[0].text, hint: `联想 (${k})` });
      }
    }
    if (prefixHits.length > 0) {
      return [...prefixHits.slice(0, 4), { text: raw, hint: "英文原词" }];
    }

    return [
      { text: raw, hint: "英文原词" },
      { text: `${raw} (卓解码)`, hint: "演示候选" },
    ];
  }

  const sandboxEl = document.getElementById("sandbox-input");
  const committedEl = document.getElementById("committed-text");
  const preeditEl = document.getElementById("preedit-text");
  const panelEl = document.getElementById("candidate-panel");
  const candPreeditEl = document.getElementById("cand-preedit-display");
  const candListEl = document.getElementById("cand-list");
  const hudEl = document.getElementById("ime-mode-hud");
  const hudTextEl = document.getElementById("ime-mode-text");

  const imeState = {
    isEnglish: false,
    committed: "欢迎体验卓输入法，",
    preedit: "jintiantianqizhenbucuo",
    selectedIdx: 0,
    shiftAloneCandidate: false,
  };

  function toggleImeMode() {
    if (imeState.preedit) {
      imeState.committed += imeState.preedit;
      imeState.preedit = "";
    }
    imeState.isEnglish = !imeState.isEnglish;
    renderSandbox();
  }

  function commitCandidate(idx) {
    const cands = getCandidates(imeState.preedit);
    const chosen = cands[idx];
    if (!chosen) return;
    imeState.committed += chosen.text;
    imeState.preedit = "";
    imeState.selectedIdx = 0;
    renderSandbox();
  }

  function renderSandbox() {
    committedEl.textContent = imeState.committed;
    preeditEl.textContent = imeState.preedit;
    hudTextEl.textContent = imeState.isEnglish ? "英" : "中";
    hudEl.classList.toggle("is-en", imeState.isEnglish);

    if (sandboxEl && sandboxEl.value !== imeState.preedit) {
      sandboxEl.value = imeState.preedit;
    }

    const cands = imeState.isEnglish ? [] : getCandidates(imeState.preedit);
    if (!imeState.preedit || imeState.isEnglish || cands.length === 0) {
      panelEl.style.display = "none";
      return;
    }

    panelEl.style.display = "block";
    candPreeditEl.textContent = imeState.preedit;
    candListEl.innerHTML = "";
    cands.slice(0, 5).forEach((c, idx) => {
      const li = document.createElement("li");
      li.className = "cand-item" + (idx === imeState.selectedIdx ? " is-selected" : "");
      li.innerHTML = `<span class="cand-index">${idx + 1}.</span><span>${c.text}</span><span class="cand-hint">${c.hint}</span>`;
      li.addEventListener("click", (e) => {
        e.stopPropagation();
        commitCandidate(idx);
        sandboxEl?.focus();
      });
      candListEl.appendChild(li);
    });
  }

  document.querySelector(".sandbox-editor")?.addEventListener("click", () => {
    sandboxEl?.focus();
  });

  hudEl?.addEventListener("click", () => {
    toggleImeMode();
    sandboxEl?.focus();
  });

  sandboxEl?.addEventListener("keydown", (ev) => {
    if (ev.key === "Shift") {
      imeState.shiftAloneCandidate = true;
      return;
    }
    imeState.shiftAloneCandidate = false;

    if (ev.key === "Escape") {
      imeState.preedit = "";
      imeState.selectedIdx = 0;
      renderSandbox();
      return;
    }

    if (imeState.isEnglish) {
      if (ev.key.length === 1 && !ev.ctrlKey && !ev.metaKey) {
        ev.preventDefault();
        imeState.committed += ev.key;
        renderSandbox();
      } else if (ev.key === "Backspace") {
        ev.preventDefault();
        imeState.committed = imeState.committed.slice(0, -1);
        renderSandbox();
      }
      return;
    }

    if (imeState.preedit) {
      if (ev.key === " " || ev.key === "Enter") {
        ev.preventDefault();
        if (ev.key === "Enter") {
          imeState.committed += imeState.preedit;
          imeState.preedit = "";
          renderSandbox();
        } else {
          commitCandidate(imeState.selectedIdx);
        }
        return;
      }
      if (/^[1-5]$/.test(ev.key) && !imeState.preedit.startsWith("v")) {
        ev.preventDefault();
        commitCandidate(Number(ev.key) - 1);
        return;
      }
      if (ev.key === "ArrowDown" || ev.key === "ArrowRight") {
        ev.preventDefault();
        const max = Math.min(5, getCandidates(imeState.preedit).length);
        imeState.selectedIdx = (imeState.selectedIdx + 1) % max;
        renderSandbox();
        return;
      }
      if (ev.key === "ArrowUp" || ev.key === "ArrowLeft") {
        ev.preventDefault();
        const max = Math.min(5, getCandidates(imeState.preedit).length);
        imeState.selectedIdx = (imeState.selectedIdx - 1 + max) % max;
        renderSandbox();
        return;
      }
    } else if (ev.key === "Backspace") {
      ev.preventDefault();
      imeState.committed = imeState.committed.slice(0, -1);
      renderSandbox();
      return;
    }

    // Smart numeric punctuation in Chinese mode
    if (!imeState.preedit && (ev.key === "." || ev.key === ":")) {
      const prevChar = imeState.committed.slice(-1);
      ev.preventDefault();
      if (/[0-9]/.test(prevChar)) {
        imeState.committed += ev.key;
      } else {
        imeState.committed += ev.key === "." ? "。" : "：";
      }
      renderSandbox();
    }
  });

  sandboxEl?.addEventListener("keyup", (ev) => {
    if (ev.key === "Shift" && imeState.shiftAloneCandidate) {
      imeState.shiftAloneCandidate = false;
      toggleImeMode();
    }
  });

  sandboxEl?.addEventListener("input", () => {
    if (imeState.isEnglish) {
      sandboxEl.value = "";
      return;
    }
    const raw = sandboxEl.value.trim();
    if (!raw) {
      imeState.preedit = "";
      imeState.selectedIdx = 0;
      renderSandbox();
      return;
    }
    if (/^[0-9]+(\.[0-9]*)?$/.test(raw)) {
      imeState.committed += raw;
      imeState.preedit = "";
      sandboxEl.value = "";
      renderSandbox();
      return;
    }
    imeState.preedit = raw;
    imeState.selectedIdx = 0;
    renderSandbox();
  });

  document.querySelectorAll(".preset-btn[data-preset]").forEach((btn) => {
    btn.addEventListener("click", () => {
      const val = btn.dataset.preset;
      imeState.isEnglish = false;
      if (/^[0-9.]+$/.test(val)) {
        imeState.committed += val;
        imeState.preedit = "";
      } else {
        imeState.preedit = val;
        imeState.selectedIdx = 0;
      }
      renderSandbox();
      sandboxEl?.focus();
    });
  });

  document.getElementById("sandbox-clear")?.addEventListener("click", () => {
    imeState.committed = "";
    imeState.preedit = "";
    imeState.selectedIdx = 0;
    renderSandbox();
    sandboxEl?.focus();
  });

  document.querySelectorAll("[data-orientation]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-orientation]").forEach((b) => b.classList.remove("is-active"));
      btn.classList.add("is-active");
      panelEl.classList.toggle("is-vertical", btn.dataset.orientation === "vertical");
      panelEl.classList.toggle("is-horizontal", btn.dataset.orientation !== "vertical");
    });
  });

  document.querySelectorAll("[data-cand-theme]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-cand-theme]").forEach((b) => b.classList.remove("is-active"));
      btn.classList.add("is-active");
      panelEl.classList.remove("is-glass", "is-dark", "is-paper", "is-cobalt");
      panelEl.classList.add(`is-${btn.dataset.candTheme}`);
    });
  });

  renderSandbox();

  // ---------- Shuangpin 5-Schema Keymap Viewer ----------
  const KB_ROWS = [
    ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
    ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";"],
    ["Z", "X", "C", "V", "B", "N", "M"],
  ];

  const SCHEMAS = {
    xiaohe: {
      Q: ["", "iu"], W: ["", "ei"], E: ["", "e"], R: ["", "uan/van"], T: ["", "ue/ve"], Y: ["", "un/vn"], U: ["sh", "u"], I: ["ch", "i"], O: ["", "o/uo"], P: ["", "ie"],
      A: ["", "a"], S: ["", "ong/iong"], D: ["", "ai"], F: ["", "en"], G: ["", "eng"], H: ["", "ang"], J: ["", "an"], K: ["", "ing/uai"], L: ["", "iang/uang"], ";": ["", "—"],
      Z: ["", "ou"], X: ["", "ia/ua"], C: ["", "ao"], V: ["zh", "v/ui"], B: ["", "in"], N: ["", "iao"], M: ["", "ian"],
    },
    ziranma: {
      Q: ["", "iu"], W: ["", "ia/ua"], E: ["", "e"], R: ["", "uan/van"], T: ["", "ue/ve"], Y: ["", "ing/uai"], U: ["sh", "u"], I: ["ch", "i"], O: ["", "o/uo"], P: ["", "un/vn"],
      A: ["", "a"], S: ["", "ong/iong"], D: ["", "iang/uang"], F: ["", "en"], G: ["", "eng"], H: ["", "ang"], J: ["", "an"], K: ["", "ao"], L: ["", "ai"], ";": ["", "—"],
      Z: ["", "ei"], X: ["", "ie"], C: ["", "iao"], V: ["zh", "v/ui"], B: ["", "ou"], N: ["", "in"], M: ["", "ian"],
    },
    sogou: {
      Q: ["", "iu"], W: ["", "ia/ua"], E: ["", "e"], R: ["", "uan/van"], T: ["", "ue/ve"], Y: ["", "uai/v"], U: ["sh", "u"], I: ["ch", "i"], O: ["", "o/uo"], P: ["", "un/vn"],
      A: ["", "a"], S: ["", "ong/iong"], D: ["", "iang/uang"], F: ["", "en"], G: ["", "eng"], H: ["", "ang"], J: ["", "an"], K: ["", "ao"], L: ["", "ai"], ";": ["", "ing"],
      Z: ["", "ei"], X: ["", "ie"], C: ["", "iao"], V: ["zh", "v/ui"], B: ["", "ou"], N: ["", "in"], M: ["", "ian"],
    },
    microsoft: {
      Q: ["", "iu"], W: ["", "ia/ua"], E: ["", "e"], R: ["", "uan/van"], T: ["", "ue/ve"], Y: ["", "v/uai"], U: ["sh", "u"], I: ["ch", "i"], O: ["", "o/uo"], P: ["", "un/vn"],
      A: ["", "a"], S: ["", "ong/iong"], D: ["", "iang/uang"], F: ["", "en"], G: ["", "eng"], H: ["", "ang"], J: ["", "an"], K: ["", "ao"], L: ["", "ai"], ";": ["", "ing"],
      Z: ["", "ei"], X: ["", "ie"], C: ["", "iao"], V: ["zh", "ui/ue/ve"], B: ["", "ou"], N: ["", "in"], M: ["", "ian"],
    },
    zhinengabc: {
      Q: ["", "ei"], W: ["", "ian"], E: ["ch", "e"], R: ["", "iu/er"], T: ["", "iang/uang"], Y: ["", "ing"], U: ["", "u"], I: ["", "i"], O: ["", "o/uo"], P: ["", "uan/van"],
      A: ["zh", "a"], S: ["", "ong/iong"], D: ["", "ia/ua"], F: ["", "en"], G: ["", "eng"], H: ["", "ang"], J: ["", "an"], K: ["", "ao"], L: ["", "ai"], ";": ["", "—"],
      Z: ["", "iao"], X: ["", "ie"], C: ["", "in/uai"], V: ["sh", "v/ve/ue"], B: ["", "ou"], N: ["", "un/vn"], M: ["", "ui/ue/ve"],
    },
  };

  function renderKeyboard(schemaKey) {
    const stage = document.getElementById("keyboard-stage");
    const map = SCHEMAS[schemaKey] || SCHEMAS.xiaohe;
    if (!stage) return;
    stage.innerHTML = "";
    KB_ROWS.forEach((row) => {
      const rowEl = document.createElement("div");
      rowEl.className = "kb-row";
      row.forEach((letter) => {
        const [initial, finals] = map[letter] || ["", ""];
        const keyEl = document.createElement("div");
        keyEl.className = "keycap";
        keyEl.innerHTML = `
          <span class="keycap-letter">${letter}</span>
          <span class="keycap-initial">${initial || "&nbsp;"}</span>
          <span class="keycap-finals">${finals}</span>
        `;
        rowEl.appendChild(keyEl);
      });
      stage.appendChild(rowEl);
    });
  }

  document.querySelectorAll(".schema-tab").forEach((tab) => {
    tab.addEventListener("click", () => {
      document.querySelectorAll(".schema-tab").forEach((t) => t.classList.remove("is-active"));
      tab.classList.add("is-active");
      renderKeyboard(tab.dataset.schema);
    });
  });
  renderKeyboard("xiaohe");

  // ---------- Setup Guide Tabs ----------
  document.querySelectorAll(".guide-tab").forEach((tab) => {
    tab.addEventListener("click", () => {
      const target = tab.dataset.guide;
      document.querySelectorAll(".guide-tab").forEach((t) => t.classList.remove("is-active"));
      tab.classList.add("is-active");
      document.querySelectorAll("[data-guide-panel]").forEach((panel) => {
        panel.classList.toggle("is-active", panel.dataset.guidePanel === target);
      });
    });
  });
})();
