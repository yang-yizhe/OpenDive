/* OpenDive landing page — language switching and small progressive enhancements. */
(function () {
  "use strict";

  var root = document.documentElement;
  var STORAGE_KEY = "opendive-lang";

  var translations = {
    en: {
      "meta.title": "OpenDive — Talk to your Mac. Watch it work.",
      "meta.description": "OpenDive is a native macOS voice agent. It listens on-device, understands when you've finished speaking, and operates your desktop with AI.",
      "meta.ogTitle": "OpenDive — Talk to your Mac. Watch it work.",
      "meta.ogDescription": "OpenDive is a native macOS voice agent. It listens on-device, understands when you've finished speaking, and operates your desktop with AI.",

      "nav.skip": "Skip to content",
      "nav.primaryAria": "Primary",
      "nav.brandAria": "OpenDive home",
      "nav.demos": "Demos",
      "nav.features": "Features",
      "nav.start": "Get started",
      "nav.docs": "Docs",
      "nav.githubAria": "OpenDive on GitHub",
      "nav.langAria": "Language",
      "href.guide": "https://github.com/yang-yizhe/OpenDive/blob/main/docs/USER_GUIDE.md",

      "hero.eyebrow": "Open source · Native Swift 6 · MIT",
      "hero.title1": "Talk to your Mac.",
      "hero.title2": "Watch it work.",
      "hero.lede": "OpenDive listens on-device, knows when you've finished speaking, and operates your desktop with AI.",
      "hero.ctaDownload": "Download for macOS",
      "hero.ctaGithub": "View on GitHub",
      "hero.meta": "v0.1.0 · Apple Silicon · macOS 14+ · MIT",
      "hero.consoleAria": "Illustration: you say “Open Edge” and OpenDive opens Microsoft Edge via the local fast path.",
      "hero.island": "Listening",
      "hero.userTag": "You",
      "hero.said": "“Open Edge”",
      "hero.result": "Microsoft Edge is open",
      "hero.resultMeta": "Local fast path",
      "hero.caption": "OpenDive is working on your desktop",

      "chip.browser": "Open the browser",
      "chip.summarize": "Summarize this page",
      "chip.delete": "Delete this file",
      "chip.play": "Play 2048",
      "chip.weather": "Check San Francisco weather",
      "chip.volume": "Turn the volume up",
      "chip.stop": "Stop",
      "chip.write": "Draft a meeting notice",

      "demos.kicker": "In action",
      "demos.title": "Watch it take the wheel.",
      "demos.lede": "Recorded on a real macOS desktop. Press play and watch the work get done.",
      "demo.play": "Play video",
      "demo.download": "Download the MP4",
      "demo1.kicker": "Browser · Computer use",
      "demo1.title": "From desktop to 2048",
      "demo1.desc": "Open Edge, search for 2048, open the result and start playing — all by voice.",
      "demo1.aria": "Demo video: open Edge from the desktop, search for 2048 and start playing",
      "demo1.tag1": "Local fast path",
      "demo1.tag2": "Browser control",
      "demo2.kicker": "Mail · Computer use",
      "demo2.title": "Inbox to compose",
      "demo2.desc": "Log in to the demo mailbox, open the first email and summarize it, then fill in a new message in the compose window.",
      "demo2.aria": "Demo video: log in to the demo mailbox, summarize an email and fill in the compose window",
      "demo2.tag1": "Computer use",
      "demo2.tag2": "Summarize",
      "demo3.kicker": "Finder · Safety",
      "demo3.title": "Delete asks first",
      "demo3.desc": "Ask OpenDive to delete a demo file. It pauses for your confirmation, then moves the file to the Trash.",
      "demo3.aria": "Demo video: a confirmation prompt appears before a demo file is moved to the Trash",
      "demo3.tag1": "Confirmation",
      "demo3.tag2": "Finder",
      "demo4.kicker": "Weather · Search",
      "demo4.title": "Shenzhen to San Francisco",
      "demo4.desc": "Check the weather in Shenzhen, then search for San Francisco and open its forecast.",
      "demo4.aria": "Demo video: check Shenzhen weather, then search for and open the San Francisco forecast",
      "demo4.tag1": "Computer use",
      "demo4.tag2": "In-app search",

      "features.kicker": "Under the hood",
      "features.title": "Native to the core.",
      "features.lede": "A local voice pipeline, a fast path for the small stuff, and a computer-use model for the rest.",
      "feat.voice.kicker": "Voice",
      "feat.voice.title": "Hear it locally",
      "feat.voice.desc": "The full voice cascade runs on-device: LocalVQE, Silero VAD, Smart Turn, SenseVoice ASR and optional Kokoro TTS.",
      "feat.voice.badge": "All on-device",
      "feat.voice.optional": "optional",
      "feat.turn.kicker": "Endpointing",
      "feat.turn.title": "Knows when you're done",
      "feat.turn.desc": "Smart Turn v3.2 CoreML marks the real end of a spoken turn, so a mid-sentence pause doesn't cut you off.",
      "feat.turn.quote": "“uh… um…”",
      "feat.turn.pill": "Still listening",
      "feat.fast.kicker": "Fast path",
      "feat.fast.title": "Small things stay local",
      "feat.fast.desc": "Open or switch apps, open URLs, scroll, turn pages, adjust volume or stop — no cloud round trip.",
      "feat.fast.c1": "Open apps",
      "feat.fast.c2": "Open URLs",
      "feat.fast.c3": "Scroll & page",
      "feat.fast.c4": "Volume",
      "feat.fast.c5": "Stop",
      "feat.cua.kicker": "Computer use",
      "feat.cua.title": "Sees the screen. Takes the steps.",
      "feat.cua.desc": "Reads the accessibility tree, switches to Set-of-Mark screenshots when needed, and acts through the model provider you choose.",
      "feat.cua.badge": "BYOK",
      "feat.cua.c1": "AX tree",
      "feat.cua.c3": "Click · type · scroll",
      "feat.native.kicker": "Swift 6",
      "feat.native.title": "A real Mac app",
      "feat.native.desc": "Written in Swift 6 for Apple Silicon. No Electron, no bundled runtime.",
      "feat.visible.kicker": "In the open",
      "feat.visible.title": "Visible, never in the way",
      "feat.visible.desc": "A notch/island shows state and both sides of the conversation; centered captions appear without stealing focus.",
      "feat.visible.island": "Listening",
      "feat.visible.caption": "Opened Microsoft Edge",
      "feat.safe.kicker": "Guardrails",
      "feat.safe.title": "Destructive actions ask first",
      "feat.safe.desc": "Deletes wait for your confirmation. Double-Esc is a global emergency stop; in Drive mode, moving the mouse hands control back.",
      "feat.safe.confirm": "Delete this file?",
      "feat.safe.confirmBtn": "Confirm",
      "feat.safe.stop": "Emergency stop",

      "start.kicker": "Get started",
      "start.title": "Four steps to your first command.",
      "start.lede": "Download, grant access, load the voice models, and start talking.",
      "start.s1.title": "Download the DMG",
      "start.s1.desc": "Get the latest Apple Silicon build from GitHub Releases and drag OpenDive into Applications.",
      "start.s2.title": "Grant permissions",
      "start.s2.desc": "Allow Microphone, Accessibility and Screen Recording in the onboarding window.",
      "start.s3.title": "Load voice models",
      "start.s3.desc": "Download the on-device voice stack from the model window; Smart Turn arrives on first use.",
      "start.s4.title": "Add a key. Start listening.",
      "start.s4.desc": "Pick a provider, save your API key to the Keychain, then hit Start Voice Listening.",
      "start.providersLabel": "Bring your own model",
      "providers.deepseek": "DeepSeek Official",
      "providers.compat": "OpenAI-compatible",
      "providers.gemini": "Gemini Live",
      "providers.optional": "optional",
      "start.guide": "Read the user guide",
      "start.guidesLabel": "Guides",
      "start.source": "Source on GitHub",

      "footer.tagline": "Talk to your Mac. Watch it work.",
      "footer.product": "Product",
      "footer.resources": "Resources",
      "footer.licenseCol": "License",
      "footer.guide": "User guide",
      "footer.releases": "Releases",
      "footer.license": "MIT License",
      "footer.copy": "© OpenDive. Open source under the MIT License.",
      "footer.made": "Native Swift 6 for Apple Silicon."
    },

    zh: {
      "meta.title": "OpenDive — 说句话，Mac 就动手。",
      "meta.description": "OpenDive 是一款原生 macOS 语音桌面助手：在本地聆听，判断你何时说完，再用 AI 帮你操作桌面。",
      "meta.ogTitle": "OpenDive — 说句话，Mac 就动手。",
      "meta.ogDescription": "OpenDive 是一款原生 macOS 语音桌面助手：在本地聆听，判断你何时说完，再用 AI 帮你操作桌面。",

      "nav.skip": "跳到正文",
      "nav.primaryAria": "主导航",
      "nav.brandAria": "OpenDive 首页",
      "nav.demos": "演示",
      "nav.features": "特性",
      "nav.start": "开始使用",
      "nav.docs": "文档",
      "nav.githubAria": "在 GitHub 查看 OpenDive",
      "nav.langAria": "语言",
      "href.guide": "https://github.com/yang-yizhe/OpenDive/blob/main/docs/USER_GUIDE.zh-CN.md",

      "hero.eyebrow": "开源 · 原生 Swift 6 · MIT",
      "hero.title1": "说句话，",
      "hero.title2": "Mac 就动手。",
      "hero.lede": "OpenDive 在本地聆听，判断你何时说完，再用 AI 帮你操作桌面。",
      "hero.ctaDownload": "下载 macOS 版",
      "hero.ctaGithub": "在 GitHub 查看",
      "hero.meta": "v0.1.0 · Apple Silicon · macOS 14+ · MIT",
      "hero.consoleAria": "示意图：你说“打开 Edge 浏览器”，OpenDive 通过本地极速通道打开 Microsoft Edge。",
      "hero.island": "正在聆听",
      "hero.userTag": "你说",
      "hero.said": "“打开 Edge 浏览器”",
      "hero.result": "已打开 Microsoft Edge",
      "hero.resultMeta": "本地极速通道",
      "hero.caption": "OpenDive 正在操作你的桌面",

      "chip.browser": "打开浏览器",
      "chip.summarize": "总结这个页面",
      "chip.delete": "删掉这个文件",
      "chip.play": "一直玩 2048",
      "chip.weather": "查一下旧金山天气",
      "chip.volume": "把音量调大",
      "chip.stop": "停",
      "chip.write": "写一封会议通知",

      "demos.kicker": "实际演示",
      "demos.title": "看它接管桌面。",
      "demos.lede": "录制自真实的 macOS 桌面。按下播放，看它把事情一件件做完。",
      "demo.play": "播放演示视频",
      "demo.download": "下载 MP4",
      "demo1.kicker": "浏览器 · 电脑操作",
      "demo1.title": "从桌面到 2048",
      "demo1.desc": "打开 Edge，搜索 2048，点开结果并开始玩，全程只用语音。",
      "demo1.aria": "演示视频：从桌面打开 Edge，搜索 2048 并开始游玩",
      "demo1.tag1": "本地极速通道",
      "demo1.tag2": "浏览器操控",
      "demo2.kicker": "邮箱 · 电脑操作",
      "demo2.title": "从收件箱到写邮件",
      "demo2.desc": "登录演示邮箱，打开第一封邮件并总结，再在写邮件窗口里填好一封新邮件。",
      "demo2.aria": "演示视频：登录演示邮箱，总结邮件并在写邮件窗口填好内容",
      "demo2.tag1": "电脑操作",
      "demo2.tag2": "内容总结",
      "demo3.kicker": "访达 · 安全",
      "demo3.title": "删除之前，先问你",
      "demo3.desc": "让 OpenDive 删除演示文件：它先停下来请你确认，得到许可后再把文件移到废纸篓。",
      "demo3.aria": "演示视频：删除演示文件前弹出确认，确认后文件移入废纸篓",
      "demo3.tag1": "二次确认",
      "demo3.tag2": "访达",
      "demo4.kicker": "天气 · 搜索",
      "demo4.title": "从深圳到旧金山",
      "demo4.desc": "先看深圳的天气，再搜索旧金山并打开当地的天气预报。",
      "demo4.aria": "演示视频：查看深圳天气，再搜索并打开旧金山的天气预报",
      "demo4.tag1": "电脑操作",
      "demo4.tag2": "应用内搜索",

      "features.kicker": "技术内核",
      "features.title": "原生，深入内核。",
      "features.lede": "本地语音管线，处理小事的极速通道，以及处理复杂任务的电脑操作模型。",
      "feat.voice.kicker": "语音",
      "feat.voice.title": "在本地听懂你",
      "feat.voice.desc": "整条语音链路都在端侧运行：LocalVQE、Silero VAD、Smart Turn、SenseVoice 流式识别，以及可选的 Kokoro 语音合成。",
      "feat.voice.badge": "全部在端侧运行",
      "feat.voice.optional": "可选",
      "feat.turn.kicker": "语义判停",
      "feat.turn.title": "知道你说完了",
      "feat.turn.desc": "Smart Turn v3.2 CoreML 找到一句话真正的终点，句中的停顿不会把你打断。",
      "feat.turn.quote": "“那个……呃……”",
      "feat.turn.pill": "还在听",
      "feat.fast.kicker": "极速通道",
      "feat.fast.title": "小事，本地秒办",
      "feat.fast.desc": "打开或切换应用、打开网址、滚动、翻页、调音量、说停就停——不用等云端。",
      "feat.fast.c1": "打开应用",
      "feat.fast.c2": "打开网址",
      "feat.fast.c3": "滚动翻页",
      "feat.fast.c4": "音量",
      "feat.fast.c5": "停止",
      "feat.cua.kicker": "电脑操作",
      "feat.cua.title": "看懂屏幕，动手完成",
      "feat.cua.desc": "读取辅助功能树，必要时切换到 Set-of-Mark 截图，再通过你选择的模型服务执行操作。",
      "feat.cua.badge": "自带模型",
      "feat.cua.c1": "AX 树",
      "feat.cua.c3": "点击 · 输入 · 滚动",
      "feat.native.kicker": "Swift 6",
      "feat.native.title": "地道的 Mac 应用",
      "feat.native.desc": "用 Swift 6 为 Apple Silicon 打造。没有 Electron，也没有随附运行时。",
      "feat.visible.kicker": "全程可见",
      "feat.visible.title": "看得见，不打扰",
      "feat.visible.desc": "刘海/灵动岛展示状态与对话双方；居中字幕出现，却不抢走当前应用的焦点。",
      "feat.visible.island": "正在聆听",
      "feat.visible.caption": "已打开 Microsoft Edge",
      "feat.safe.kicker": "安全护栏",
      "feat.safe.title": "危险操作，先问你",
      "feat.safe.desc": "删除等操作会先等你确认。双击 Esc 随时全局急停；在 Drive 模式下，移动鼠标即可交还控制权。",
      "feat.safe.confirm": "删除这个文件？",
      "feat.safe.confirmBtn": "确认",
      "feat.safe.stop": "全局急停",

      "start.kicker": "开始使用",
      "start.title": "四步，开始你的第一句指令。",
      "start.lede": "下载、授权、载入语音模型，然后开口说话。",
      "start.s1.title": "下载 DMG",
      "start.s1.desc": "从 GitHub Releases 获取最新的 Apple Silicon 版本，把 OpenDive 拖进「应用程序」。",
      "start.s2.title": "授予权限",
      "start.s2.desc": "在引导窗口里允许麦克风、辅助功能和录屏权限。",
      "start.s3.title": "下载语音模型",
      "start.s3.desc": "在语音模型窗口下载端侧语音模型；Smart Turn 会在首次使用时自动下载。",
      "start.s4.title": "填好密钥，开始聆听",
      "start.s4.desc": "选择模型服务，把 API Key 存进钥匙串，然后点击「开启语音监听」。",
      "start.providersLabel": "自选模型服务",
      "providers.deepseek": "DeepSeek 官方",
      "providers.compat": "OpenAI 兼容端点",
      "providers.gemini": "Gemini Live",
      "providers.optional": "可选",
      "start.guide": "阅读用户手册",
      "start.guidesLabel": "手册",
      "start.source": "GitHub 源码",

      "footer.tagline": "说句话，Mac 就动手。",
      "footer.product": "产品",
      "footer.resources": "资源",
      "footer.licenseCol": "许可",
      "footer.guide": "用户手册",
      "footer.releases": "发布版本",
      "footer.license": "MIT 许可证",
      "footer.copy": "© OpenDive。以 MIT 许可证开源。",
      "footer.made": "原生 Swift 6，面向 Apple Silicon。"
    }
  };

  var currentLang = root.dataset.lang === "zh" ? "zh" : "en";
  var langButtons = Array.prototype.slice.call(document.querySelectorAll(".lang-btn"));

  function stringsFor(lang) {
    var merged = {};
    var base = translations.en;
    var extra = translations[lang] || {};
    var key;
    for (key in base) {
      if (Object.prototype.hasOwnProperty.call(base, key)) merged[key] = base[key];
    }
    for (key in extra) {
      if (Object.prototype.hasOwnProperty.call(extra, key)) merged[key] = extra[key];
    }
    return merged;
  }

  function applyLanguage(lang, persist) {
    if (lang !== "zh" && lang !== "en") lang = "en";
    var strings = stringsFor(lang);
    currentLang = lang;

    root.lang = lang === "zh" ? "zh-CN" : "en";
    root.dataset.lang = lang;

    if (strings["meta.title"]) document.title = strings["meta.title"];

    var nodes = document.querySelectorAll("[data-i18n]");
    Array.prototype.forEach.call(nodes, function (el) {
      var value = strings[el.getAttribute("data-i18n")];
      if (typeof value === "string") el.textContent = value;
    });

    nodes = document.querySelectorAll("[data-i18n-aria]");
    Array.prototype.forEach.call(nodes, function (el) {
      var value = strings[el.getAttribute("data-i18n-aria")];
      if (typeof value === "string") el.setAttribute("aria-label", value);
    });

    nodes = document.querySelectorAll("[data-i18n-href]");
    Array.prototype.forEach.call(nodes, function (el) {
      var value = strings[el.getAttribute("data-i18n-href")];
      if (typeof value === "string") el.setAttribute("href", value);
    });

    nodes = document.querySelectorAll("[data-i18n-content]");
    Array.prototype.forEach.call(nodes, function (el) {
      var value = strings[el.getAttribute("data-i18n-content")];
      if (typeof value === "string") el.setAttribute("content", value);
    });

    langButtons.forEach(function (btn) {
      btn.setAttribute("aria-pressed", btn.getAttribute("data-lang") === lang ? "true" : "false");
    });

    if (persist) {
      try {
        window.localStorage.setItem(STORAGE_KEY, lang);
      } catch (e) {
        /* Storage can be unavailable in private windows; the switch still works. */
      }
    }
  }

  applyLanguage(currentLang, false);

  langButtons.forEach(function (btn) {
    btn.addEventListener("click", function () {
      var next = btn.getAttribute("data-lang");
      if (next !== currentLang) applyLanguage(next, true);
    });
  });

  /* Header gains a border and stronger backdrop once the page scrolls. */
  var header = document.getElementById("site-header");
  if (header) {
    var updateHeader = function () {
      header.classList.toggle("is-scrolled", window.scrollY > 8);
    };
    updateHeader();
    window.addEventListener("scroll", updateHeader, { passive: true });
  }

  /* Video cards: big play button, one video at a time. Native controls stay available. */
  var frames = Array.prototype.slice.call(document.querySelectorAll("[data-video-frame]"));
  var videos = frames
    .map(function (frame) { return frame.querySelector("video"); })
    .filter(Boolean);

  videos.forEach(function (video) {
    var frame = video.closest("[data-video-frame]");
    var button = frame ? frame.querySelector(".play-hint") : null;

    var sync = function () {
      if (!frame) return;
      frame.classList.toggle("is-playing", !video.paused && !video.ended);
    };

    if (button) {
      button.addEventListener("click", function () {
        videos.forEach(function (other) {
          if (other !== video && !other.paused) other.pause();
        });
        var attempt = video.play();
        if (attempt && typeof attempt.catch === "function") {
          attempt.catch(function () { /* The native controls remain for any blocked play. */ });
        }
      });
    }

    video.addEventListener("play", function () {
      videos.forEach(function (other) {
        if (other !== video && !other.paused) other.pause();
      });
      sync();
    });
    video.addEventListener("pause", sync);
    video.addEventListener("ended", sync);
    video.addEventListener("emptied", sync);
    sync();
  });

  /* Soft spotlight that follows the pointer across cards (fine pointers only). */
  var finePointer = false;
  try {
    finePointer = window.matchMedia("(hover: hover) and (pointer: fine)").matches;
  } catch (e) {
    finePointer = false;
  }

  if (finePointer) {
    var cards = document.querySelectorAll("[data-spotlight]");
    Array.prototype.forEach.call(cards, function (card) {
      card.addEventListener("pointermove", function (event) {
        var rect = card.getBoundingClientRect();
        card.style.setProperty("--mx", (event.clientX - rect.left).toFixed(0) + "px");
        card.style.setProperty("--my", (event.clientY - rect.top).toFixed(0) + "px");
      });
    });
  }

  /* Highlight the current section in the header navigation. */
  var navLinks = Array.prototype.slice.call(document.querySelectorAll(".nav a[href^='#']"));
  var sections = navLinks
    .map(function (link) {
      return document.querySelector(link.getAttribute("href"));
    })
    .filter(Boolean);

  if ("IntersectionObserver" in window && sections.length) {
    var visible = {};
    var updateActive = function () {
      navLinks.forEach(function (link) {
        var id = link.getAttribute("href").slice(1);
        link.classList.toggle("is-active", !!visible[id]);
      });
    };
    var observer = new IntersectionObserver(
      function (entries) {
        entries.forEach(function (entry) {
          visible[entry.target.id] = entry.isIntersecting;
        });
        updateActive();
      },
      { rootMargin: "-42% 0px -52% 0px", threshold: 0 }
    );
    sections.forEach(function (section) {
      observer.observe(section);
    });
  }
})();
