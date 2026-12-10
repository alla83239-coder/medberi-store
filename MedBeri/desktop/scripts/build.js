const fs = require("node:fs");
const path = require("node:path");

const desktopRoot = path.resolve(__dirname, "..");
const packageRoot = path.resolve(desktopRoot, "node_modules", "xlsx", "dist");
const frontendRoot = path.resolve(desktopRoot, "..", "warehouse-prototype");
const vendorRoot = path.join(frontendRoot, "vendor");
const source = path.join(packageRoot, "xlsx.full.min.js");
const target = path.join(vendorRoot, "xlsx.full.min.js");

if (!fs.existsSync(source)) {
  throw new Error("Локальная библиотека Excel не найдена. Выполните npm install в MedBeri/desktop.");
}
fs.mkdirSync(vendorRoot, { recursive: true });
fs.copyFileSync(source, target);
console.log("Excel engine copied into desktop frontend:", target);
