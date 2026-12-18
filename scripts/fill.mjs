import { readFileSync } from "node:fs";

export function fill(template, vars) {
  const missing = new Set();
  const text = template.replace(/\{\{(\w+)\}\}/g, (_, key) => {
    if (!(key in vars)) {
      missing.add(key);
      return "";
    }
    return String(vars[key]);
  });
  if (missing.size) throw new Error(`no value for ${[...missing].join(", ")}`);
  return text;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const [templatePath, varsPath] = process.argv.slice(2);
  process.stdout.write(fill(readFileSync(templatePath, "utf8"), JSON.parse(readFileSync(varsPath, "utf8"))));
}
