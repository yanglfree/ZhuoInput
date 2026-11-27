(() => {
  "use strict";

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

  // ---------- Theme Toggle & OS Change Sync ----------
  const rootEl = document.documentElement;
  const themeBtn = document.getElementById("theme-toggle");
  const colorSchemeQuery = window.matchMedia
    ? window.matchMedia("(prefers-color-scheme: dark)")
    : null;

  function applyTheme(theme, persist) {
    rootEl.setAttribute("data-theme", theme);
    if (themeBtn) {
      themeBtn.setAttribute("aria-pressed", theme === "dark" ? "true" : "false");
    }
    if (persist) {
      try {
        localStorage.setItem("zhuo-theme", theme);
      } catch {
        /* ignore storage restrictions */
      }
    }
  }

  let savedTheme = null;
  try {
    savedTheme = localStorage.getItem("zhuo-theme");
  } catch {
    savedTheme = null;
  }

  if (savedTheme === "dark" || savedTheme === "light") {
    applyTheme(savedTheme, false);
  } else {
    applyTheme(colorSchemeQuery && colorSchemeQuery.matches ? "dark" : "light", false);
  }

  colorSchemeQuery?.addEventListener("change", (ev) => {
    try {
      const manual = localStorage.getItem("zhuo-theme");
      if (manual === "dark" || manual === "light") return;
    } catch {
      /* ignore */
    }
    applyTheme(ev.matches ? "dark" : "light", false);
  });

  themeBtn?.addEventListener("click", () => {
    const next = rootEl.getAttribute("data-theme") === "dark" ? "light" : "dark";
    applyTheme(next, true);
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
    return "unknown";
  }

  const copyPayloadStore = new Map();

  function setCardButton(containerId, node) {
    const container = document.getElementById(containerId);
    if (!container) return;
    container.replaceChildren(node);
  }

  function updateStoreCard({
    platData,
    statusId,
    actionsId,
    buttonId,
    footerId,
    defaultSoonLabel,
    availableLabel,
  }) {
    if (!platData) return;
    const isAvailable =
      platData.status === "available" &&
      typeof platData.storeUrl === "string" &&
      platData.storeUrl.startsWith("https://");

    const statusEl = document.getElementById(statusId);
    if (statusEl) {
      statusEl.textContent = isAvailable ? "商店可用" : "即将上架";
      statusEl.className = "status-pill " + (isAvailable ? "status-ready" : "status-soon");
    }

    if (isAvailable) {
      const a = document.createElement("a");
      a.className = "btn btn-store btn-block";
      a.id = buttonId;
      a.href = platData.storeUrl;
      a.target = "_blank";
      a.rel = "noopener noreferrer";

      const mainSpan = document.createElement("span");
      mainSpan.textContent = platData.label || availableLabel;
      const metaSpan = document.createElement("span");
      metaSpan.className = "btn-meta";
      metaSpan.textContent = platData.storeName || "官方商店";
      a.append(mainSpan, metaSpan);
      setCardButton(actionsId, a);

      const footerEl = document.getElementById(footerId);
      if (footerEl) {
        const preview = document.createElement("code");
        preview.className = "hash-preview";
        preview.textContent = platData.storeUrl.replace(/^https?:\/\//, "");
        const copyBtn = document.createElement("button");
        copyBtn.className = "copy-mini-btn";
        copyBtn.type = "button";
        copyBtn.dataset.copyText = platData.storeUrl;
        copyBtn.textContent = "复制链接";
        footerEl.replaceChildren(preview, copyBtn);
      }
    } else {
      const btn = document.createElement("button");
      btn.className = "btn btn-disabled btn-block";
      btn.id = buttonId;
      btn.type = "button";
      btn.disabled = true;

      const mainSpan = document.createElement("span");
      mainSpan.textContent = platData.label || defaultSoonLabel;
      const metaSpan = document.createElement("span");
      metaSpan.className = "btn-meta";
      metaSpan.textContent = "审核筹备中";
      btn.append(mainSpan, metaSpan);
      setCardButton(actionsId, btn);

      const footerEl = document.getElementById(footerId);
      if (footerEl) {
        const msg = document.createElement("span");
        msg.className = "hash-preview";
        msg.textContent = "上架后将在此提供商店入口";
        footerEl.replaceChildren(msg);
      }
    }
  }

  function applyReleases(data) {
    if (!data || typeof data !== "object") return;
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
      if (macMeta) {
        const archNote = p.macos.arch === "arm64" ? "仅支持 Apple Silicon（M1 及更新）" : p.macos.arch;
        macMeta.textContent = `${archNote} · ${p.macos.minOs}`;
      }
      const dmgA = document.getElementById("dl-macos-dmg");
      const pkgA = document.getElementById("dl-macos-pkg");
      if (dmgA && p.macos.primary) {
        dmgA.href = p.macos.primary.url;
        const sizeEl = document.getElementById("dl-macos-dmg-size");
        if (sizeEl) sizeEl.textContent = p.macos.primary.sizeLabel;
        if (p.macos.primary.sha256) {
          const hashEl = document.getElementById("hash-macos-dmg");
          if (hashEl) hashEl.textContent = `SHA256: ${p.macos.primary.sha256.slice(0, 16)}…`;
          copyPayloadStore.set("hash-macos-dmg-full", p.macos.primary.sha256);
        }
      }
      if (pkgA && p.macos.secondary) {
        pkgA.href = p.macos.secondary.url;
        const sizeEl = document.getElementById("dl-macos-pkg-size");
        if (sizeEl) sizeEl.textContent = p.macos.secondary.sizeLabel;
      }
    }

    if (p.windows) {
      const x64A = document.getElementById("dl-win-x64");
      const armA = document.getElementById("dl-win-arm64");
      if (x64A && p.windows.primary) {
        x64A.href = p.windows.primary.url;
        const sizeEl = document.getElementById("dl-win-x64-size");
        if (sizeEl) sizeEl.textContent = p.windows.primary.sizeLabel;
        if (p.windows.primary.sha256) {
          const hashEl = document.getElementById("hash-win-x64");
          if (hashEl) hashEl.textContent = `SHA256: ${p.windows.primary.sha256.slice(0, 16)}…`;
          copyPayloadStore.set("hash-win-x64-full", p.windows.primary.sha256);
        }
      }
      if (armA && p.windows.secondary) {
        armA.href = p.windows.secondary.url;
        const sizeEl = document.getElementById("dl-win-arm64-size");
        if (sizeEl) sizeEl.textContent = p.windows.secondary.sizeLabel;
      }
    }

    if (p.android && p.android.primary) {
      const apkA = document.getElementById("dl-android-apk");
      if (apkA) {
        apkA.href = p.android.primary.url;
        const sizeEl = document.getElementById("dl-android-apk-size");
        if (sizeEl) sizeEl.textContent = p.android.primary.sizeLabel;
        if (p.android.primary.sha256) {
          const hashEl = document.getElementById("hash-android-apk");
          if (hashEl) hashEl.textContent = `SHA256: ${p.android.primary.sha256.slice(0, 16)}…`;
          copyPayloadStore.set("hash-android-apk-full", p.android.primary.sha256);
        }
      }
    }

    updateStoreCard({
      platData: p.ios,
      statusId: "status-ios",
      actionsId: "actions-ios",
      buttonId: "dl-ios-store",
      footerId: "footer-ios",
      defaultSoonLabel: "App Store 即将上架",
      availableLabel: "前往 App Store 下载 ↗",
    });

    updateStoreCard({
      platData: p.harmonyos,
      statusId: "status-harmonyos",
      actionsId: "actions-harmonyos",
      buttonId: "dl-harmony-store",
      footerId: "footer-harmonyos",
      defaultSoonLabel: "华为应用市场即将上架",
      availableLabel: "前往华为应用市场下载 ↗",
    });

    // Populate Checksum Table with safe DOM APIs
    const rows = [];
    if (p.macos?.primary) rows.push({ item: p.macos.primary, arch: `macOS (${p.macos.arch})` });
    if (p.macos?.secondary) rows.push({ item: p.macos.secondary, arch: `macOS (${p.macos.arch})` });
    if (p.windows?.primary) rows.push({ item: p.windows.primary, arch: p.windows.primary.arch || "Windows x64" });
    if (p.windows?.secondary) rows.push({ item: p.windows.secondary, arch: p.windows.secondary.arch || "Windows ARM64" });
    if (p.android?.primary) rows.push({ item: p.android.primary, arch: p.android.arch || "Android" });

    const tbody = document.getElementById("checksum-tbody");
    if (tbody) {
      tbody.replaceChildren();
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
        const sizeCode = document.createElement("code");
        sizeCode.textContent = item.sizeLabel;
        tdSize.appendChild(sizeCode);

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

    const iosReady =
      p.ios?.status === "available" &&
      typeof p.ios?.storeUrl === "string" &&
      p.ios.storeUrl.startsWith("https://");
    const hmReady =
      p.harmonyos?.status === "available" &&
      typeof p.harmonyos?.storeUrl === "string" &&
      p.harmonyos.storeUrl.startsWith("https://");

    const ctaMap = {
      macos: {
        href: p.macos?.primary?.url || "#download",
        download: true,
        label: `下载 macOS 版 v${ver} (.dmg)`,
        sub: `${p.macos?.primary?.sizeLabel || ""} · 仅支持 Apple Silicon · macOS 14+`,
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
      ios: iosReady
        ? {
            href: p.ios.storeUrl,
            download: false,
            external: true,
            label: "前往 App Store 获取 iOS 版 ↗",
            sub: "零联网权限系统键盘扩展",
            header: "App Store",
          }
        : {
            href: "#download",
            download: false,
            external: false,
            label: "iOS 版即将上架 · 查看桌面端",
            sub: "macOS / Windows / Android 现已开放直装下载",
            header: "查看下载",
          },
      harmonyos: hmReady
        ? {
            href: p.harmonyos.storeUrl,
            download: false,
            external: true,
            label: "前往华为应用市场获取 ↗",
            sub: "HarmonyOS NEXT 原生 IMEKit",
            header: "应用市场",
          }
        : {
            href: "#download",
            download: false,
            external: false,
            label: "HarmonyOS NEXT 版即将上架 · 查看桌面端",
            sub: "macOS / Windows / Android 现已开放直装下载",
            header: "查看下载",
          },
      unknown: {
        href: "#download",
        download: false,
        external: false,
        label: "选择你的平台 ↓",
        sub: "macOS (Apple Silicon) · Windows · Android",
        header: "立即下载",
      },
    };

    const selected = ctaMap[detected] || ctaMap.unknown;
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

  if (document.getElementById("download")) {
    const hydrateReleases = () => {
      fetch("./releases.json")
        .then((r) => (r.ok ? r.json() : null))
        .then((json) => {
          if (json) applyReleases(json);
        })
        .catch(() => {
          /* Static HTML already hydrated by sync_website_releases.py */
        });
    };
    if (typeof requestIdleCallback === "function") {
      requestIdleCallback(hydrateReleases, { timeout: 800 });
    } else {
      setTimeout(hydrateReleases, 0);
    }
  }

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
      { text: "今", hint: "单字" },
      { text: "近", hint: "同音" },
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
      { text: "天齐", hint: "同音" },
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
      { text: "输入法", hint: "高频词" },
    ],
    zhuo: [
      { text: "卓", hint: "首选" },
      { text: "桌", hint: "同音" },
      { text: "捉", hint: "同音" },
      { text: "着", hint: "常用" },
      { text: "浊", hint: "同音" },
      { text: "拙", hint: "同音" },
      { text: "琢", hint: "同音" },
      { text: "酌", hint: "同音" },
    ],
    shurufa: [
      { text: "输入法", hint: "常用词" },
      { text: "输入", hint: "前缀" },
      { text: "数", hint: "单字" },
    ],
    nihao: [
      { text: "你好", hint: "常用词" },
      { text: "拟好", hint: "同音" },
      { text: "你", hint: "单字" },
      { text: "拟", hint: "单字" },
    ],
    ni: [
      { text: "你", hint: "首选" },
      { text: "拟", hint: "同音" },
      { text: "泥", hint: "同音" },
      { text: "逆", hint: "同音" },
      { text: "尼", hint: "同音" },
      { text: "妮", hint: "同音" },
      { text: "匿", hint: "同音" },
    ],
    hao: [
      { text: "好", hint: "首选" },
      { text: "号", hint: "同音" },
      { text: "毫", hint: "同音" },
      { text: "豪", hint: "同音" },
      { text: "浩", hint: "同音" },
      { text: "耗", hint: "同音" },
      { text: "皓", hint: "同音" },
    ],
    nh: [
      { text: "你好", hint: "简拼" },
      { text: "女孩", hint: "简拼" },
      { text: "南海", hint: "简拼" },
      { text: "年华", hint: "简拼" },
      { text: "那好", hint: "简拼" },
      { text: "能耗", hint: "简拼" },
      { text: "内耗", hint: "简拼" },
      { text: "拿回", hint: "简拼" },
    ],
    woaini: [
      { text: "我爱你", hint: "常用短语" },
      { text: "我爱", hint: "2字" },
      { text: "我", hint: "单字" },
    ],
    wo: [
      { text: "我", hint: "首选" },
      { text: "握", hint: "同音" },
      { text: "窝", hint: "同音" },
      { text: "卧", hint: "同音" },
      { text: "沃", hint: "同音" },
      { text: "喔", hint: "同音" },
    ],
    ai: [
      { text: "爱", hint: "首选" },
      { text: "艾", hint: "同音" },
      { text: "矮", hint: "同音" },
      { text: "挨", hint: "同音" },
    ],
    xiexie: [
      { text: "谢谢", hint: "常用词" },
      { text: "写写", hint: "同音" },
      { text: "谢", hint: "单字" },
    ],
    zaoshanghao: [
      { text: "早上好", hint: "常用短语" },
      { text: "早上", hint: "2字" },
    ],
    wanshanghao: [
      { text: "晚上好", hint: "常用短语" },
      { text: "晚上", hint: "2字" },
    ],
    mingtianjian: [
      { text: "明天见", hint: "常用短语" },
      { text: "明天", hint: "2字" },
    ],
    womenyiqi: [
      { text: "我们一起", hint: "常用短语" },
      { text: "我们", hint: "2字" },
    ],
    women: [
      { text: "我们", hint: "常用词" },
      { text: "我", hint: "单字" },
    ],
    zhongguo: [
      { text: "中国", hint: "常用词" },
      { text: "忠国", hint: "同音" },
      { text: "中", hint: "单字" },
    ],
    beijing: [
      { text: "北京", hint: "城市" },
      { text: "背景", hint: "同音" },
      { text: "北", hint: "单字" },
    ],
    shanghai: [
      { text: "上海", hint: "城市" },
      { text: "伤害", hint: "同音" },
      { text: "商海", hint: "同音" },
    ],
    shenzhen: [
      { text: "深圳", hint: "城市" },
      { text: "深", hint: "单字" },
    ],
    gongzuo: [
      { text: "工作", hint: "常用词" },
      { text: "共做", hint: "同音" },
    ],
    xuexi: [
      { text: "学习", hint: "常用词" },
      { text: "学", hint: "单字" },
    ],
    kaifa: [
      { text: "开发", hint: "常用词" },
      { text: "开", hint: "单字" },
    ],
    chengxuyuan: [
      { text: "程序员", hint: "常用词" },
      { text: "程序", hint: "2字" },
    ],
    jianpan: [
      { text: "键盘", hint: "常用词" },
      { text: "简盘", hint: "同音" },
    ],
    shuangpin: [
      { text: "双拼", hint: "输入法" },
      { text: "双", hint: "单字" },
    ],
    pinyin: [
      { text: "拼音", hint: "输入法" },
      { text: "拼", hint: "单字" },
    ],
    cidian: [
      { text: "词典", hint: "常用词" },
      { text: "辞典", hint: "同音" },
    ],
    ciku: [
      { text: "词库", hint: "常用词" },
      { text: "此库", hint: "同音" },
    ],
    jietu: [
      { text: "截图", hint: "常用词" },
      { text: "解图", hint: "同音" },
    ],
    yinsi: [
      { text: "隐私", hint: "常用词" },
      { text: "因私", hint: "同音" },
    ],
    kuaisu: [
      { text: "快速", hint: "常用词" },
      { text: "快", hint: "单字" },
    ],
    chuncui: [
      { text: "纯粹", hint: "常用词" },
      { text: "纯", hint: "单字" },
    ],
    ganjing: [
      { text: "干净", hint: "常用词" },
      { text: "甘井", hint: "同音" },
    ],
    shunshou: [
      { text: "顺手", hint: "常用词" },
      { text: "顺", hint: "单字" },
    ],
    diannao: [
      { text: "电脑", hint: "常用词" },
      { text: "电", hint: "单字" },
    ],
    shouji: [
      { text: "手机", hint: "常用词" },
      { text: "收集", hint: "同音" },
      { text: "手记", hint: "同音" },
    ],
    chifan: [
      { text: "吃饭", hint: "常用词" },
      { text: "吃", hint: "单字" },
    ],
    hecha: [
      { text: "喝茶", hint: "常用词" },
      { text: "核查", hint: "同音" },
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

  /**
   * Recursive-descent arithmetic parser supporting +, -, *, /, unary +/-,
   * parentheses, and decimals (strict-CSP safe without dynamic code execution).
   */
  function safeEvalArithmetic(expr) {
    if (!expr || expr.length > 64 || !/^[0-9+\-*/().\s]+$/.test(expr)) return null;
    let pos = 0;
    const len = expr.length;
    const MAX_DEPTH = 16;

    function skipWs() {
      while (pos < len && /\s/.test(expr[pos])) pos++;
    }

    function parseExpr(depth) {
      if (depth > MAX_DEPTH) return NaN;
      let val = parseTerm(depth + 1);
      if (!Number.isFinite(val)) return NaN;
      while (true) {
        skipWs();
        if (pos >= len) break;
        const op = expr[pos];
        if (op === "+" || op === "-") {
          pos++;
          const rhs = parseTerm(depth + 1);
          if (!Number.isFinite(rhs)) return NaN;
          val = op === "+" ? val + rhs : val - rhs;
        } else {
          break;
        }
      }
      return val;
    }

    function parseTerm(depth) {
      if (depth > MAX_DEPTH) return NaN;
      let val = parseFactor(depth + 1);
      if (!Number.isFinite(val)) return NaN;
      while (true) {
        skipWs();
        if (pos >= len) break;
        const op = expr[pos];
        if (op === "*" || op === "/") {
          pos++;
          const rhs = parseFactor(depth + 1);
          if (!Number.isFinite(rhs)) return NaN;
          if (op === "/") {
            if (rhs === 0) return NaN;
            val = val / rhs;
          } else {
            val = val * rhs;
          }
        } else {
          break;
        }
      }
      return val;
    }

    function parseFactor(depth) {
      if (depth > MAX_DEPTH) return NaN;
      skipWs();
      if (pos >= len) return NaN;
      const ch = expr[pos];
      if (ch === "+" || ch === "-") {
        pos++;
        const inner = parseFactor(depth + 1);
        return ch === "-" ? -inner : inner;
      }
      if (ch === "(") {
        pos++;
        const inner = parseExpr(depth + 1);
        skipWs();
        if (expr[pos] !== ")") return NaN;
        pos++;
        return inner;
      }
      const start = pos;
      let dots = 0;
      let digits = 0;
      while (pos < len) {
        const c = expr[pos];
        if (c >= "0" && c <= "9") {
          digits++;
          pos++;
        } else if (c === ".") {
          dots++;
          if (dots > 1) return NaN;
          pos++;
        } else {
          break;
        }
      }
      if (digits === 0) return NaN;
      return Number(expr.slice(start, pos));
    }

    const out = parseExpr(0);
    skipWs();
    if (pos !== len || !Number.isFinite(out)) return null;
    return Number.isInteger(out) ? String(out) : String(Number(out.toFixed(6)));
  }

  function getCandidateLookup(raw) {
    if (!raw) return { items: [], isMiss: false };
    const lower = raw.toLowerCase();

    const now = new Date();
    const pad = (n) => String(n).padStart(2, "0");
    const dateDash = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
    const dateCn = `${now.getFullYear()}年${now.getMonth() + 1}月${now.getDate()}日`;
    const timeStr = `${pad(now.getHours())}:${pad(now.getMinutes())}`;
    const weekdays = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"];

    if (lower === "rq") {
      return {
        items: [
          { text: dateCn, hint: "日期宏" },
          { text: dateDash, hint: "ISO 日期" },
          { text: "日期", hint: "简拼" },
        ],
        isMiss: false,
      };
    }
    if (lower === "sj") {
      return {
        items: [
          { text: timeStr, hint: "时间宏" },
          { text: "时间", hint: "简拼" },
          { text: "世界", hint: "简拼" },
        ],
        isMiss: false,
      };
    }
    if (lower === "xq") {
      return {
        items: [
          { text: weekdays[now.getDay()], hint: "星期宏" },
          { text: "星期", hint: "简拼" },
        ],
        isMiss: false,
      };
    }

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
      return { items: list, isMiss: false };
    }

    if (LEXICON[lower]) {
      return {
        items: [...LEXICON[lower], { text: raw, hint: "英文原词" }],
        isMiss: false,
      };
    }

    const prefixHits = [];
    for (const [k, items] of Object.entries(LEXICON)) {
      if (k.startsWith(lower)) {
        prefixHits.push({ text: items[0].text, hint: `联想 (${k})` });
      }
    }
    if (prefixHits.length > 0) {
      return {
        items: [...prefixHits.slice(0, 9), { text: raw, hint: "英文原词" }],
        isMiss: false,
      };
    }

    return {
      items: [{ text: raw, hint: "英文原词" }],
      isMiss: true,
    };
  }

  const PAGE_SIZE = 5;
  const sandboxEl = document.getElementById("sandbox-input");
  const committedEl = document.getElementById("committed-text");
  const preeditEl = document.getElementById("preedit-text");
  const panelEl = document.getElementById("candidate-panel");
  const candPreeditEl = document.getElementById("cand-preedit-display");
  const candPageHintEl = document.getElementById("cand-page-hint");
  const candListEl = document.getElementById("cand-list");
  const candMissHintEl = document.getElementById("cand-miss-hint");
  const imeNoticeEl = document.getElementById("sandbox-ime-notice");
  const hudEl = document.getElementById("ime-mode-hud");
  const hudTextEl = document.getElementById("ime-mode-text");

  const imeState = {
    isEnglish: false,
    isComposing: false,
    committed: "欢迎体验卓输入法，",
    preedit: "jintiantianqizhenbucuo",
    selectedIdx: 0,
    page: 0,
    shiftAloneCandidate: false,
  };

  function toggleImeMode() {
    if (imeState.preedit) {
      imeState.committed += imeState.preedit;
      imeState.preedit = "";
      imeState.page = 0;
      imeState.selectedIdx = 0;
    }
    imeState.isEnglish = !imeState.isEnglish;
    renderSandbox();
  }

  function getCurrentPageSlice() {
    const { items, isMiss } = imeState.isEnglish
      ? { items: [], isMiss: false }
      : getCandidateLookup(imeState.preedit);
    const totalPages = Math.max(1, Math.ceil(items.length / PAGE_SIZE));
    if (imeState.page >= totalPages) imeState.page = totalPages - 1;
    if (imeState.page < 0) imeState.page = 0;
    const start = imeState.page * PAGE_SIZE;
    const pageItems = items.slice(start, start + PAGE_SIZE);
    if (imeState.selectedIdx >= pageItems.length) {
      imeState.selectedIdx = Math.max(0, pageItems.length - 1);
    }
    return { pageItems, totalPages, isMiss };
  }

  function commitCandidate(localIdx) {
    const { pageItems } = getCurrentPageSlice();
    const chosen = pageItems[localIdx];
    if (!chosen) return;
    imeState.committed += chosen.text;
    imeState.preedit = "";
    imeState.page = 0;
    imeState.selectedIdx = 0;
    renderSandbox();
  }

  function renderSandbox() {
    if (!sandboxEl || !committedEl || !preeditEl || !panelEl || !candListEl) return;
    committedEl.textContent = imeState.committed;
    preeditEl.textContent = imeState.preedit;
    if (hudTextEl) hudTextEl.textContent = imeState.isEnglish ? "英" : "中";
    if (hudEl) {
      hudEl.classList.toggle("is-en", imeState.isEnglish);
      hudEl.setAttribute("aria-pressed", imeState.isEnglish ? "true" : "false");
    }
    if (imeNoticeEl) {
      imeNoticeEl.hidden = !imeState.isComposing;
    }

    if (!imeState.isComposing && sandboxEl.value !== imeState.preedit) {
      sandboxEl.value = imeState.preedit;
    }

    const { pageItems, totalPages, isMiss } = getCurrentPageSlice();
    if (!imeState.preedit || imeState.isEnglish || pageItems.length === 0) {
      panelEl.style.display = "none";
      return;
    }

    panelEl.style.display = "block";
    if (candPreeditEl) candPreeditEl.textContent = imeState.preedit;
    if (candPageHintEl) {
      candPageHintEl.textContent =
        totalPages > 1
          ? `第 ${imeState.page + 1}/${totalPages} 页 · -/= 翻页 · Space / 1-5 选词`
          : "Space / 1-5 选词";
    }
    if (candMissHintEl) {
      candMissHintEl.hidden = !isMiss;
    }

    candListEl.replaceChildren();
    pageItems.forEach((c, idx) => {
      const li = document.createElement("li");
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "cand-item" + (idx === imeState.selectedIdx ? " is-selected" : "");

      const idxSpan = document.createElement("span");
      idxSpan.className = "cand-index";
      idxSpan.textContent = `${idx + 1}.`;

      const textSpan = document.createElement("span");
      textSpan.textContent = c.text;

      const hintSpan = document.createElement("span");
      hintSpan.className = "cand-hint";
      hintSpan.textContent = c.hint;

      btn.append(idxSpan, textSpan, hintSpan);
      btn.addEventListener("click", (e) => {
        e.stopPropagation();
        commitCandidate(idx);
        sandboxEl.focus();
      });
      li.appendChild(btn);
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

  sandboxEl?.addEventListener("compositionstart", () => {
    imeState.isComposing = true;
    renderSandbox();
  });

  sandboxEl?.addEventListener("compositionend", () => {
    imeState.isComposing = false;
    if (sandboxEl) {
      sandboxEl.value = imeState.preedit;
    }
    renderSandbox();
  });

  sandboxEl?.addEventListener("keydown", (ev) => {
    if (ev.isComposing || imeState.isComposing) return;

    if (ev.key === "Shift") {
      imeState.shiftAloneCandidate = true;
      return;
    }
    imeState.shiftAloneCandidate = false;

    if (ev.key === "Escape") {
      imeState.preedit = "";
      imeState.page = 0;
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
      const { pageItems, totalPages } = getCurrentPageSlice();
      if (ev.key === " " || ev.key === "Enter") {
        ev.preventDefault();
        if (ev.key === "Enter") {
          imeState.committed += imeState.preedit;
          imeState.preedit = "";
          imeState.page = 0;
          imeState.selectedIdx = 0;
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
      if (ev.key === "=" && !imeState.preedit.startsWith("v")) {
        ev.preventDefault();
        if (imeState.page + 1 < totalPages) {
          imeState.page += 1;
          imeState.selectedIdx = 0;
          renderSandbox();
        }
        return;
      }
      if (ev.key === "-" && !imeState.preedit.startsWith("v")) {
        ev.preventDefault();
        if (imeState.page > 0) {
          imeState.page -= 1;
          imeState.selectedIdx = 0;
          renderSandbox();
        }
        return;
      }
      if (ev.key === "ArrowDown" || ev.key === "ArrowRight") {
        ev.preventDefault();
        const max = Math.max(1, pageItems.length);
        imeState.selectedIdx = (imeState.selectedIdx + 1) % max;
        renderSandbox();
        return;
      }
      if (ev.key === "ArrowUp" || ev.key === "ArrowLeft") {
        ev.preventDefault();
        const max = Math.max(1, pageItems.length);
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
    if (ev.isComposing || imeState.isComposing) return;
    if (ev.key === "Shift" && imeState.shiftAloneCandidate) {
      imeState.shiftAloneCandidate = false;
      toggleImeMode();
    }
  });

  sandboxEl?.addEventListener("input", (ev) => {
    if (ev.isComposing || imeState.isComposing) return;
    if (imeState.isEnglish) {
      sandboxEl.value = "";
      return;
    }
    const raw = sandboxEl.value.trim();
    if (!raw) {
      imeState.preedit = "";
      imeState.page = 0;
      imeState.selectedIdx = 0;
      renderSandbox();
      return;
    }
    if (/^[0-9]+(\.[0-9]*)?$/.test(raw)) {
      imeState.committed += raw;
      imeState.preedit = "";
      imeState.page = 0;
      sandboxEl.value = "";
      renderSandbox();
      return;
    }
    imeState.preedit = raw;
    imeState.page = 0;
    imeState.selectedIdx = 0;
    renderSandbox();
  });

  document.querySelectorAll(".preset-btn[data-preset]").forEach((btn) => {
    btn.addEventListener("click", () => {
      const val = btn.dataset.preset;
      imeState.isEnglish = false;
      imeState.isComposing = false;
      if (/^[0-9.]+$/.test(val)) {
        imeState.committed += val;
        imeState.preedit = "";
      } else {
        imeState.preedit = val;
        imeState.page = 0;
        imeState.selectedIdx = 0;
      }
      renderSandbox();
      sandboxEl?.focus();
    });
  });

  document.getElementById("sandbox-clear")?.addEventListener("click", () => {
    imeState.committed = "";
    imeState.preedit = "";
    imeState.page = 0;
    imeState.selectedIdx = 0;
    renderSandbox();
    sandboxEl?.focus();
  });

  const orientationButtons = Array.from(document.querySelectorAll("[data-orientation]"));
  orientationButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      orientationButtons.forEach((b) => {
        const active = b === btn;
        b.classList.toggle("is-active", active);
        b.setAttribute("aria-pressed", active ? "true" : "false");
      });
      if (panelEl) {
        panelEl.classList.toggle("is-vertical", btn.dataset.orientation === "vertical");
        panelEl.classList.toggle("is-horizontal", btn.dataset.orientation !== "vertical");
      }
    });
  });

  const candThemeButtons = Array.from(document.querySelectorAll("[data-cand-theme]"));
  candThemeButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      candThemeButtons.forEach((b) => {
        const active = b === btn;
        b.classList.toggle("is-active", active);
        b.setAttribute("aria-pressed", active ? "true" : "false");
      });
      if (panelEl) {
        panelEl.classList.remove("is-glass", "is-dark", "is-paper", "is-cobalt");
        panelEl.classList.add(`is-${btn.dataset.candTheme}`);
      }
    });
  });

  renderSandbox();

  // ---------- Accessible Tablist Helper ----------
  function initTablist(tabSelector, onActivate) {
    const tabs = Array.from(document.querySelectorAll(tabSelector));
    if (tabs.length === 0) return;

    function activate(tab, moveFocus) {
      tabs.forEach((t) => {
        const isCurrent = t === tab;
        t.classList.toggle("is-active", isCurrent);
        t.setAttribute("aria-selected", isCurrent ? "true" : "false");
        t.setAttribute("tabindex", isCurrent ? "0" : "-1");
      });
      if (moveFocus) tab.focus();
      onActivate(tab);
    }

    tabs.forEach((tab, idx) => {
      tab.addEventListener("click", () => activate(tab, false));
      tab.addEventListener("keydown", (ev) => {
        let nextIdx = null;
        if (ev.key === "ArrowRight") nextIdx = (idx + 1) % tabs.length;
        else if (ev.key === "ArrowLeft") nextIdx = (idx - 1 + tabs.length) % tabs.length;
        else if (ev.key === "Home") nextIdx = 0;
        else if (ev.key === "End") nextIdx = tabs.length - 1;
        if (nextIdx !== null) {
          ev.preventDefault();
          activate(tabs[nextIdx], true);
        }
      });
    });
  }

  // ---------- Shuangpin 5-Schema Keymap Viewer (from ./shuangpin.json) ----------
  const KB_ROW_KEYS = [
    ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
    ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";"],
    ["Z", "X", "C", "V", "B", "N", "M"],
  ];

  let shuangpinLayouts = null;
  let activeSchema = "xiaohe";

  function renderKeyboard(schemaKey) {
    activeSchema = schemaKey;
    const stage = document.getElementById("keyboard-stage");
    const zeroRuleEl = document.getElementById("shuangpin-zero-rule");
    if (!stage) return;

    if (!shuangpinLayouts || !shuangpinLayouts[schemaKey]) {
      stage.textContent = "双拼键位数据加载中…";
      return;
    }

    const schemaData = shuangpinLayouts[schemaKey];
    const keyMap = new Map();
    (schemaData.keys || []).forEach((k) => keyMap.set(k.key, k));

    stage.replaceChildren();
    KB_ROW_KEYS.forEach((row) => {
      const rowEl = document.createElement("div");
      rowEl.className = "kb-row";
      row.forEach((letter) => {
        const info = keyMap.get(letter) || { key: letter, initial: "", finals: [], enabled: true };
        const keyEl = document.createElement("div");
        keyEl.className = "keycap" + (info.enabled ? "" : " is-unused");

        const letterEl = document.createElement("span");
        letterEl.className = "keycap-letter";
        letterEl.textContent = letter;

        const initEl = document.createElement("span");
        initEl.className = "keycap-initial";
        initEl.textContent = info.initial || "\u00a0";

        const finalsEl = document.createElement("span");
        finalsEl.className = "keycap-finals";
        finalsEl.textContent = info.enabled
          ? (info.finals && info.finals.length > 0 ? info.finals.join("/") : "—")
          : "不使用";

        keyEl.append(letterEl, initEl, finalsEl);
        rowEl.appendChild(keyEl);
      });
      stage.appendChild(rowEl);
    });

    if (zeroRuleEl) {
      zeroRuleEl.textContent = schemaData.zeroInitialRule || "";
    }
  }

  if (document.getElementById("keyboard-stage")) {
    initTablist(".schema-tab", (tab) => {
      document.getElementById("keyboard-stage")?.setAttribute("aria-labelledby", tab.id);
      renderKeyboard(tab.dataset.schema);
    });

    const loadShuangpin = () => {
      fetch("./shuangpin.json")
        .then((r) => (r.ok ? r.json() : null))
        .then((json) => {
          if (json && json.schemas) {
            shuangpinLayouts = json.schemas;
            renderKeyboard(activeSchema);
          }
        })
        .catch(() => {
          const stage = document.getElementById("keyboard-stage");
          if (stage) stage.textContent = "未能加载双拼键位表，请通过 HTTP 服务访问本页。";
        });
    };
    if (typeof requestIdleCallback === "function") {
      requestIdleCallback(loadShuangpin, { timeout: 600 });
    } else {
      setTimeout(loadShuangpin, 0);
    }
  }

  // ---------- Setup Guide Tabs ----------
  initTablist(".guide-tab", (tab) => {
    const target = tab.dataset.guide;
    document.querySelectorAll("[data-guide-panel]").forEach((panel) => {
      const isMatch = panel.dataset.guidePanel === target;
      panel.classList.toggle("is-active", isMatch);
      panel.hidden = !isMatch;
    });
  });
})();
