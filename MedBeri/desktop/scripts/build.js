const fs = require("node:fs");
const path = require("node:path");
const { Resvg } = require("@resvg/resvg-js");
const pngToIco = require("png-to-ico");

const desktopRoot = path.resolve(__dirname, "..");
const modules = path.join(desktopRoot, "node_modules");
const frontendRoot = path.resolve(desktopRoot, "..", "warehouse-prototype");
const vendorRoot = path.join(frontendRoot, "vendor");

async function build() {
  const assets = [
    [path.join(modules, "xlsx", "dist", "xlsx.full.min.js"), path.join(vendorRoot, "xlsx.full.min.js")],
    [path.join(modules, "@supabase", "supabase-js", "dist", "umd", "supabase.js"), path.join(vendorRoot, "supabase.js")]
  ];
  fs.mkdirSync(vendorRoot, { recursive: true });
  for (const [source, target] of assets) {
    if (!fs.existsSync(source)) throw new Error("Не найдена локальная библиотека: " + source);
    fs.copyFileSync(source, target);
  }

  const configSource = path.join(desktopRoot, "..", "supabase-config.js");
  if (!fs.existsSync(configSource)) throw new Error("Не найдена конфигурация Supabase.");
  fs.copyFileSync(configSource, path.join(frontendRoot, "supabase-config.js"));

  const indexPath = path.join(frontendRoot, "index.html");
  let html = fs.readFileSync(indexPath, "utf8");
  html = html.replace('https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js', './vendor/xlsx.full.min.js');
  html = html.replace('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', './vendor/supabase.js');
  html = html.replace('../supabase-config.js', './supabase-config.js');
  fs.writeFileSync(indexPath, html, "utf8");

  const iconDir = path.join(desktopRoot, "src-tauri", "icons");
  fs.mkdirSync(iconDir, { recursive: true });
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256"><rect width="256" height="256" rx="56" fill="#392719"/><path d="M128 35c-25 34-62 72-62 112a62 62 0 0 0 124 0c0-40-37-78-62-112Z" fill="#d6a342"/><path d="M128 79c-15 22-36 43-36 68a36 36 0 0 0 72 0c0-25-21-46-36-68Z" fill="#fff3d6"/><path d="M128 105c-8 13-19 24-19 39a19 19 0 0 0 38 0c0-15-11-26-19-39Z" fill="#d6a342"/></svg>`;
  const png = new Resvg(svg, { fitTo: { mode: "width", value: 256 } }).render().asPng();
  fs.writeFileSync(path.join(iconDir, "icon.png"), png);
  fs.writeFileSync(path.join(iconDir, "icon.ico"), await pngToIco(png));
  console.log("Desktop frontend prepared: local Excel/Supabase assets, config and Windows icon.");
}
build().catch(error => { console.error(error); process.exit(1); });
