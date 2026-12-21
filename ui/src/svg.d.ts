// SVG files are imported as text (`with { type: "text" }`), so Bun.build puts them into the script.
declare module "*.svg" { const text: string; export default text; }
