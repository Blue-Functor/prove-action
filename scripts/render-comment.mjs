import { copyFileSync, existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { basename, extname, join } from "node:path";
import { parseArgs } from "node:util";

export const MARKER = "<!-- prove-ci -->";
const COMPACT_START = "<!-- prove-ci:compact -->";
const COMPACT_END = "<!-- prove-ci:compact-end -->";
const EARLIER = "<!-- prove-ci:earlier -->";
const RUN_START = "<!-- prove-ci:run -->";
const RUN_END = "<!-- prove-ci:run-end -->";
const MAX_EARLIER = 3;
const MAX_SCREENSHOTS = 6;
const MAX_RECORDINGS = 2;
const MAX_VIDEO_BYTES = 10 * 1024 * 1024;
const MAX_BODY = 60000;
const IMAGE_TYPES = new Set([".png", ".jpg", ".jpeg", ".gif", ".webp"]);
const VIDEO_TYPES = new Set([".mp4", ".mov", ".webm"]);

const VERDICTS = ["FAIL", "COULD NOT VERIFY", "PASS", "NOT NEEDED"];
const LABELS = { android: "Android", ios: "iOS", web: "Web" };
const RESULT_MARKS = { pass: "pass", fail: "**fail**", unclear: "unclear" };

export function parsePlatforms(text) {
  return [...new Set(String(text ?? "").toLowerCase().split(/[\s,]+/).filter(Boolean))];
}

export function normalizeVerdict(value) {
  const upper = String(value ?? "").trim().toUpperCase().replace(/[_-]+/g, " ");
  if (VERDICTS.includes(upper)) return upper;
  if (upper === "PASSED") return "PASS";
  if (upper === "FAILED") return "FAIL";
  return "COULD NOT VERIFY";
}

export function overallState(verdicts) {
  if (!verdicts.length) return { state: "error", verdict: "COULD NOT VERIFY" };
  const worst = VERDICTS.find((v) => verdicts.includes(v));
  const state = { FAIL: "failure", "COULD NOT VERIFY": "error", PASS: "success", "NOT NEEDED": "success" }[worst];
  return { state, verdict: worst };
}

export function modelName(id) {
  const match = /^claude-([a-z]+)-(\d+)-(\d+)/.exec(String(id ?? ""));
  if (!match) return String(id ?? "");
  return `${match[1][0].toUpperCase()}${match[1].slice(1)} ${match[2]}.${match[3]}`;
}

export function reviewVerdict(text) {
  const match = /Verdict:?\**\s*\**\s*(READY|SMALL FIXES|NEEDS DECISION|NOT READY)/i.exec(text ?? "");
  return match ? match[1].toUpperCase() : null;
}

function cell(text) {
  return String(text ?? "").replace(/\r?\n+/g, " ").replace(/\|/g, "\\|").trim();
}

function oneLine(text) {
  return String(text ?? "").replace(/\s+/g, " ").trim();
}

function safeName(platform, file) {
  const name = basename(String(file)).replace(/[^A-Za-z0-9._-]+/g, "-");
  return `${platform}-${name}`;
}

function captionFromName(file) {
  const ext = extname(file);
  return basename(file, ext).replace(/^\d+[-_ ]*/, "").replace(/[-_]+/g, " ").trim() || basename(file);
}

function label(result) {
  return result.verdict.ci?.label || LABELS[result.platform] || result.platform;
}

function missingVerdict(platform, jobResult) {
  const why = {
    cancelled: "The job was cancelled before it wrote a verdict.",
    skipped: "The job was skipped.",
    failure: "The job failed before it wrote a verdict. The run log has the details.",
  }[jobResult] ?? "The job ended without a verdict. The run log has the details.";
  return { platform, verdict: "COULD NOT VERIFY", line: `${LABELS[platform] ?? platform}: could not verify. ${why}` };
}

export function loadResults({ root, platforms, needs = {}, prefix = "" }) {
  return platforms.map((platform) => {
    const dir = join(root, `${prefix}${platform}`);
    const file = join(dir, "verdict.json");
    let verdict;
    try {
      verdict = JSON.parse(readFileSync(file, "utf8"));
    } catch {
      verdict = missingVerdict(platform, needs[platform]?.result);
    }
    verdict.verdict = normalizeVerdict(verdict.verdict);
    return { platform, dir, verdict };
  });
}

function pickMedia(result, attachments) {
  const screenshots = [];
  const recordings = [];
  const skipped = [];
  const take = (entry, kind) => {
    const file = typeof entry === "string" ? entry : entry?.file;
    if (!file) return;
    const source = join(result.dir, file);
    const ext = extname(file).toLowerCase();
    if (!existsSync(source)) {
      skipped.push(`${file} (missing)`);
      return;
    }
    if (kind === "image" && !IMAGE_TYPES.has(ext)) return skipped.push(`${file} (not an image)`);
    if (kind === "video" && !VIDEO_TYPES.has(ext)) return skipped.push(`${file} (not a video)`);
    if (kind === "video" && statSync(source).size > MAX_VIDEO_BYTES) return skipped.push(`${file} (over 10 MB, in the run's artifact)`);
    const name = safeName(result.platform, file);
    attachments.push({ source, name });
    const caption = oneLine(typeof entry === "string" ? "" : entry.caption) || captionFromName(file);
    (kind === "image" ? screenshots : recordings).push({ name, caption });
  };
  for (const entry of (result.verdict.key_screenshots ?? []).slice(0, MAX_SCREENSHOTS)) take(entry, "image");
  for (const entry of (result.verdict.recordings ?? []).slice(0, MAX_RECORDINGS)) take(entry, "video");
  return { screenshots, recordings, skipped };
}

function screenshotTable(screenshots) {
  const rows = [];
  for (let i = 0; i < screenshots.length; i += 3) {
    const group = screenshots.slice(i, i + 3);
    rows.push(`| ${group.map((s, j) => `${i + j + 1}. ${cell(s.caption)}`).join(" | ")} |`);
    rows.push(`| ${group.map(() => "---").join(" | ")} |`);
    rows.push(`| ${group.map((s) => `![${cell(s.caption)}](./${s.name})`).join(" | ")} |`);
    rows.push("");
  }
  return rows.join("\n");
}

function judgeLine(judge) {
  if (!judge || judge.ran === false) return null;
  const counts = ["pass", "fail", "unclear"]
    .filter((k) => Number.isFinite(judge[k]))
    .map((k) => `${judge[k]} ${k}`)
    .join(", ");
  const note = oneLine(judge.note);
  if (!counts && !note) return null;
  return `**Judge:** ${[counts, note].filter(Boolean).join(". ")}`;
}

function detailsBlock(result, skipped) {
  const v = result.verdict;
  const parts = [];
  const checks = Array.isArray(v.checks) ? v.checks : [];
  if (checks.length) {
    parts.push("| # | Step | Expected | Saw | Result |", "| --- | --- | --- | --- | --- |");
    checks.forEach((c, i) => {
      parts.push(`| ${i + 1} | ${cell(c.step)} | ${cell(c.expected)} | ${cell(c.saw)} | ${RESULT_MARKS[c.result] ?? cell(c.result)} |`);
    });
    parts.push("");
  }
  const list = (title, items) => {
    if (Array.isArray(items) && items.length) parts.push(`**${title}:** ${items.map(oneLine).join("; ")}`, "");
  };
  list("Not checked", v.not_checked);
  list("Left behind", v.left_behind);
  list("Not attached", skipped);
  if (v.ci?.device) parts.push(`**Device:** ${oneLine(v.ci.device)}`, "");
  if (v.ci?.dev_client) parts.push(`**Dev client:** ${oneLine(v.ci.dev_client)}`, "");
  if (!parts.length) return "";
  const summary = [checks.length ? `${checks.length} checks` : null, "details"].filter(Boolean).join(" · ");
  return `<details><summary>${summary}</summary>\n\n${parts.join("\n").trim()}\n\n</details>`;
}

function platformSection(result, attachments) {
  const v = result.verdict;
  const { screenshots, recordings, skipped } = pickMedia(result, attachments);
  const out = [`#### ${label(result)}: ${v.verdict}`, ""];
  if (v.summary) out.push(oneLine(v.summary), "");
  if (screenshots.length) out.push(screenshotTable(screenshots));
  for (const r of recordings) out.push(r.caption, "", `![${r.caption}](./${r.name})`, "");
  const judge = judgeLine(v.judge);
  if (judge) out.push(judge, "");
  const details = detailsBlock(result, skipped);
  if (details) out.push(details, "");
  return out.join("\n");
}

export function headline(results, requested, appPlatforms) {
  const groups = new Map();
  for (const r of results) {
    const key = r.verdict.verdict;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(label(r));
  }
  const words = { PASS: "PASS on", FAIL: "FAIL on", "COULD NOT VERIFY": "could not verify on", "NOT NEEDED": "not needed on" };
  const parts = VERDICTS.filter((v) => groups.has(v)).map((v) => `${words[v]} ${groups.get(v).join(" and ")}`);
  const notRun = (appPlatforms ?? []).filter((p) => !requested.includes(p)).map((p) => `${LABELS[p] ?? p} not run`);
  return `### prove (CI): ${[...parts, ...notRun].join(" · ") || "nothing checked"}`;
}

function testedLine(meta) {
  const sha = meta.sha ? `\`${meta.sha.slice(0, 7)}\`` : "unknown commit";
  const bits = [`Tested ${sha}`];
  if (Number.isFinite(meta.minutes)) bits.push(`${meta.minutes} min`);
  if (meta.run_url) bits.push(`[run](${meta.run_url})`);
  if (meta.level) bits.push(meta.level);
  if (meta.model) bits.push(modelName(meta.model));
  return bits.join(" · ");
}

function compactBlock(meta, results, review) {
  const lines = results.map((r) => `- ${oneLine(r.verdict.line) || `${label(r)}: ${r.verdict.verdict}`}`);
  if (review.verdict) lines.push(`- Code review: ${review.verdict}`);
  return [COMPACT_START, testedLine(meta), "", ...lines, COMPACT_END].join("\n");
}

function reviewSection(review) {
  if (!review.text) return "";
  const title = `**Code review (pr-reviewer): ${review.verdict ?? "no verdict"}**`;
  let text = review.text.trim();
  if (text.length > 12000) text = `${text.slice(0, 12000)}\n\n(cut; the full review is in the run's prove-review artifact)`;
  return `${title}\n\n<details><summary>Findings</summary>\n\n${text}\n\n</details>\n`;
}

export function earlierRuns(previous) {
  if (!previous || !previous.includes(MARKER)) return [];
  const runs = [];
  const heading = /^### prove \(CI\): (.*)$/m.exec(previous);
  const start = previous.indexOf(COMPACT_START);
  const end = previous.indexOf(COMPACT_END);
  if (heading && start !== -1 && end > start) {
    const body = previous.slice(start + COMPACT_START.length, end).trim();
    runs.push(`**${heading[1].trim()}**\n${body}`);
  }
  const earlier = previous.indexOf(EARLIER);
  if (earlier !== -1) {
    const pattern = new RegExp(`${RUN_START}\\n([\\s\\S]*?)\\n${RUN_END}`, "g");
    for (const match of previous.slice(earlier).matchAll(pattern)) runs.push(match[1].trim());
  }
  return runs.slice(0, MAX_EARLIER);
}

function earlierSection(runs) {
  if (!runs.length) return "";
  const items = runs.map((r) => `${RUN_START}\n${r}\n${RUN_END}`).join("\n\n");
  return `${EARLIER}\n<details><summary>Earlier runs (${runs.length})</summary>\n\n${items}\n\n</details>\n`;
}

export function render({ meta, results, review = {}, previous = "" }) {
  const attachments = [];
  const requested = results.map((r) => r.platform);
  const sections = [
    MARKER,
    headline(results, requested, meta.app_platforms),
    compactBlock(meta, results, review),
    "",
    ...results.map((r) => platformSection(r, attachments)),
    reviewSection(review),
    earlierSection(earlierRuns(previous)),
    `<sub>Posted by prove-action. Screenshots, recordings and report.md for each platform are in the run's artifacts.</sub>`,
  ];
  let body = sections.filter((s) => s !== "").join("\n\n").replace(/\n{3,}/g, "\n\n");
  if (body.length > MAX_BODY) body = `${body.slice(0, MAX_BODY)}\n\n(cut to fit GitHub's comment limit)`;
  const overall = overallState(results.map((r) => r.verdict.verdict));
  const description = oneLine(results.map((r) => `${label(r)} ${r.verdict.verdict.toLowerCase()}`).join(", ")).slice(0, 140);
  return { body, attachments, state: overall.state, verdict: overall.verdict, description };
}

function readOptional(path) {
  if (!path) return "";
  try {
    return readFileSync(path, "utf8");
  } catch {
    return "";
  }
}

function main() {
  const { values } = parseArgs({
    options: {
      root: { type: "string" },
      prefix: { type: "string", default: "" },
      meta: { type: "string" },
      review: { type: "string" },
      previous: { type: "string" },
      out: { type: "string" },
    },
  });
  const meta = JSON.parse(readFileSync(values.meta, "utf8"));
  const platforms = parsePlatforms(meta.platforms);
  const results = loadResults({ root: values.root, platforms, needs: meta.needs ?? {}, prefix: values.prefix });
  if (!meta.app_platforms) {
    meta.app_platforms = results.flatMap((r) => r.verdict.ci?.app_platforms ?? []).filter((p, i, all) => all.indexOf(p) === i);
  }
  const reviewText = readOptional(values.review);
  const review = { text: reviewText, verdict: reviewVerdict(reviewText) };
  const rendered = render({ meta, results, review, previous: readOptional(values.previous) });
  mkdirSync(values.out, { recursive: true });
  for (const a of rendered.attachments) copyFileSync(a.source, join(values.out, a.name));
  writeFileSync(join(values.out, "comment.md"), rendered.body);
  writeFileSync(
    join(values.out, "result.json"),
    JSON.stringify({ state: rendered.state, verdict: rendered.verdict, description: rendered.description, attachments: rendered.attachments.map((a) => a.name) }, null, 2),
  );
}

if (import.meta.url === `file://${process.argv[1]}`) main();
