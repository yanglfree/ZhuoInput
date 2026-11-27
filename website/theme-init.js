(() => {
  "use strict";
  try {
    var root = document.documentElement;
    var saved = localStorage.getItem("zhuo-theme");
    if (saved === "dark" || saved === "light") {
      root.setAttribute("data-theme", saved);
    } else if (window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches) {
      root.setAttribute("data-theme", "dark");
    } else {
      root.setAttribute("data-theme", "light");
    }
  } catch {
    /* ignore storage restrictions */
  }
})();
