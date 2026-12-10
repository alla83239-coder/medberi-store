const fs = require("node:fs");
const path = require("node:path");
const { Resvg } = require("@resvg/resvg-js");
const pngToIco = require("png-to-ico");

const desktopRoot = path.resolve(__dirname, "..");
const modules = path.join(desktopRoot, "node_modules");
const sourceRoot = path.resolve(desktopRoot, "..", "warehouse-prototype");
const frontendDist = path.join(desktopRoot, "frontend-dist");
const vendorRoot = path.join(frontendDist, "vendor");

async function build() {
  const xlsxSource = path.join(modules, "xlsx", "dist", "xlsx.full.min.js");
  const demoSource = path.join(sourceRoot, "demo.html");
  if (!fs.existsSync(xlsxSource)) throw new Error("Не найдена локальная библиотека Excel: " + xlsxSource);
  if (!fs.existsSync(demoSource)) throw new Error("Не найдена локальная рабочая оболочка: " + demoSource);

  fs.rmSync(frontendDist, { recursive: true, force: true });
  fs.mkdirSync(vendorRoot, { recursive: true });

  let html = fs.readFileSync(demoSource, "utf8");
  // The desktop build is deliberately isolated from all cloud pages and external fonts/CDN.
  html = html.replace(/@import url\(['"]https:\/\/fonts\.googleapis\.com\/[^;]+;\s*/g, "");
  html = html.replace(/<script>if\(!window\.XLSX\)\{document\.write\([\s\S]*?\)\}<\/script>/g, "");
  if (/https?:\/\/|supabase|cdn\.jsdelivr|fonts\.googleapis/i.test(html)) {
    throw new Error("В локальной сборке найден внешний ресурс или ссылка на облачную базу.");
  }
  fs.writeFileSync(path.join(frontendDist, "demo.html"), html, "utf8");
  fs.copyFileSync(xlsxSource, path.join(vendorRoot, "xlsx.full.min.js"));

  const iconDir = path.join(desktopRoot, "src-tauri", "icons");
  fs.mkdirSync(iconDir, { recursive: true });
  const svg = \`<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256"><rect width="256" height="256" rx="56" fill="#392719"/><path d="M128 35c-25 34-62 72-62 112a62 62 0 0 0 124 0c0-40-37-78-62-112Z" fill="#d6a342"/><path d="M128 79c-15 22-36 43-36 68a36 36 0 0 0 72 0c0-25-21-46-36-68Z" fill="#fff3d6"/><path d="M128 105c-8 13-19 24-19 39a19 19 0 0 0 38 0c0-15-11-26-19-39Z" fill="#d6a342"/></svg>\`;
  const png = new Resvg(svg, { fitTo: { mode: "width", value: 256 } }).render().asPng();
  fs.writeFileSync(path.join(iconDir, "icon.png"), png);
  fs.writeFileSync(path.join(iconDir, "icon.ico"), await pngToIco(png));
  console.log("Desktop frontend prepared: isolated local workspace, offline Excel library and Windows icon.");
}
build().catch(error => { console.error(error); process.exit(1); });
