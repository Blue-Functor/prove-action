import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  earlierRuns,
  headline,
  loadResults,
  modelName,
  normalizeVerdict,
  overallState,
  parsePlatforms,
  render,
  reviewVerdict,
} from "../scripts/render-comment.mjs";
import { fill } from "../scripts/fill.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const fixtures = join(here, "fixtures");
const root = join(fixtures, "out");
const previous = readFileSync(join(fixtures, "previous.md"), "utf8");
const reviewText = readFileSync(join(root, "prove-review", "review.md"), "utf8");
const meta = {
  sha: "3f2a1c0d9e8f7a6b",
  run_url: "https://github.com/o/r/actions/runs/1",
  level: "standard",
  model: "claude-sonnet-5-5",
  minutes: 13,
  app_platforms: ["ios", "android"],
};

function renderFixture({ platforms = ["android", "ios"], needs = {}, prev = previous } = {}) {
  const results = loadResults({ root, platforms, needs, prefix: "prove-" });
  return render({ meta, results, review: { text: reviewText, verdict: reviewVerdict(reviewText) }, previous: prev });
}

test("parses the platforms input in any form", () => {
  assert.deepEqual(parsePlatforms("android"), ["android"]);
  assert.deepEqual(parsePlatforms("Android, ios"), ["android", "ios"]);
  assert.deepEqual(parsePlatforms(" ios  web ios"), ["ios", "web"]);
  assert.deepEqual(parsePlatforms(""), []);
});

test("normalizes verdict words", () => {
  assert.equal(normalizeVerdict("pass"), "PASS");
  assert.equal(normalizeVerdict("Passed"), "PASS");
  assert.equal(normalizeVerdict("could_not_verify"), "COULD NOT VERIFY");
  assert.equal(normalizeVerdict("not-needed"), "NOT NEEDED");
  assert.equal(normalizeVerdict("maybe"), "COULD NOT VERIFY");
  assert.equal(normalizeVerdict(undefined), "COULD NOT VERIFY");
});

test("the worst verdict sets the commit status", () => {
  assert.deepEqual(overallState(["PASS", "FAIL"]), { state: "failure", verdict: "FAIL" });
  assert.deepEqual(overallState(["PASS", "COULD NOT VERIFY"]), { state: "error", verdict: "COULD NOT VERIFY" });
  assert.deepEqual(overallState(["PASS", "NOT NEEDED"]), { state: "success", verdict: "PASS" });
  assert.deepEqual(overallState(["NOT NEEDED"]), { state: "success", verdict: "NOT NEEDED" });
  assert.deepEqual(overallState([]), { state: "error", verdict: "COULD NOT VERIFY" });
});

test("names models", () => {
  assert.equal(modelName("claude-sonnet-5-5"), "Sonnet 5.5");
  assert.equal(modelName("claude-opus-5-5"), "Opus 5.5");
  assert.equal(modelName("custom"), "custom");
});

test("reads the review verdict", () => {
  assert.equal(reviewVerdict(reviewText), "SMALL FIXES");
  assert.equal(reviewVerdict("- **Verdict:** READY"), "READY");
  assert.equal(reviewVerdict("no verdict here"), null);
});

test("headline groups platforms by verdict and names the ones not run", () => {
  const results = loadResults({ root, platforms: ["android"], prefix: "prove-" });
  assert.equal(headline(results, ["android"], ["ios", "android"]), "### prove (CI): PASS on Android 36 · iOS not run");
  const both = loadResults({ root, platforms: ["android", "ios"], prefix: "prove-" });
  assert.equal(headline(both, ["android", "ios"], ["ios", "android"]), "### prove (CI): FAIL on iOS 26.2 · PASS on Android 36");
});

test("renders a comment with screenshots, a video and the review", () => {
  const out = renderFixture();
  const body = out.body;
  assert.ok(body.startsWith("<!-- prove-ci -->"));
  assert.match(body, /### prove \(CI\): FAIL on iOS 26\.2 · PASS on Android 36/);
  assert.match(body, /Tested `3f2a1c0` · 13 min · \[run\]\(https:\/\/github\.com\/o\/r\/actions\/runs\/1\) · standard · Sonnet 5\.5/);
  assert.match(body, /\| 1\. Signed in \| 2\. Created, picked "Central Park" \| 3\. Pin on the map \|/);
  assert.match(body, /!\[Signed in\]\(\.\/android-01-signed-in\.png\)/);
  assert.match(body, /!\[Created, picked "Central Park"\]\(\.\/android-02-created-event\.png\)/);
  assert.match(body, /\n\nCreating the event\n\n!\[Creating the event\]\(\.\/android-04-create-flow\.mp4\)\n\n/);
  assert.match(body, /\*\*Judge:\*\* 3 pass, 0 fail, 0 unclear\. The pin is at Central Park/);
  assert.match(body, /\*\*Not attached:\*\* 99-missing\.png \(missing\)/);
  assert.match(body, /Create an event, pick "Central Park" \\\| search/);
  assert.match(body, /\*\*Code review \(pr-reviewer\): SMALL FIXES\*\*/);
  assert.match(body, /#### iOS 26\.2: FAIL/);
  assert.match(body, /\| 1\. map \|\n\| --- \|\n\| !\[map\]\(\.\/ios-01-map\.png\) \|/);
  assert.equal(out.state, "failure");
  assert.equal(out.verdict, "FAIL");
  assert.equal(out.description, "Android 36 pass, iOS 26.2 fail");
  assert.deepEqual(
    out.attachments.map((a) => a.name),
    ["android-01-signed-in.png", "android-02-created-event.png", "android-03-pin-on-map.png", "android-04-create-flow.mp4", "ios-01-map.png"],
  );
  assert.ok(!body.includes("\u2014"), "no em dashes");
});

test("every attachment the body references is attached, and nothing else", () => {
  const out = renderFixture();
  const referenced = [...out.body.matchAll(/\]\(\.\/([^)]+)\)/g)].map((m) => m[1]).sort();
  assert.deepEqual(referenced, out.attachments.map((a) => a.name).sort());
});

test("a video stands alone in its paragraph so GitHub shows a player", () => {
  const out = renderFixture();
  for (const paragraph of out.body.split(/\n{2,}/)) {
    if (paragraph.includes(".mp4)")) assert.match(paragraph.trim(), /^!\[[^\]]*\]\(\.\/[^)]+\.mp4\)$/);
  }
});

test("keeps the previous run and at most three earlier ones", () => {
  const runs = earlierRuns(previous);
  assert.equal(runs.length, 3);
  assert.match(runs[0], /^\*\*FAIL on Android · iOS not run\*\*\nTested `aaaaaaa`/);
  assert.match(runs[2], /Tested `ccccccc`/);
  const body = renderFixture().body;
  assert.match(body, /<summary>Earlier runs \(3\)<\/summary>/);
  assert.ok(body.includes("Tested `aaaaaaa`"));
  assert.ok(!body.includes("Tested `ddddddd`"));
  assert.ok(!body.includes("old body"));
});

test("a re-render of its own output keeps a stable shape", () => {
  const first = renderFixture({ prev: "" });
  assert.ok(!first.body.includes("Earlier runs"));
  const second = renderFixture({ prev: first.body });
  assert.match(second.body, /Earlier runs \(1\)/);
  assert.equal(second.body.split("<!-- prove-ci:compact -->").length, 2);
  const runs = earlierRuns(second.body);
  assert.equal(runs.length, 2);
  assert.match(runs[0], /^\*\*FAIL on iOS 26\.2 · PASS on Android 36\*\*/);
});

test("ignores a previous comment that isn't ours", () => {
  assert.deepEqual(earlierRuns("Some other comment"), []);
});

test("a platform whose job died gets COULD NOT VERIFY with the reason", () => {
  const out = renderFixture({ platforms: ["android", "web"], needs: { web: { result: "cancelled" } } });
  assert.match(out.body, /could not verify on Web/);
  assert.match(out.body, /The job was cancelled before it wrote a verdict/);
  assert.equal(out.state, "error");
});

test("the command line writes the comment, the files and the result", () => {
  const out = mkdtempSync(join(tmpdir(), "prove-render-"));
  const metaFile = join(out, "meta.json");
  execFileSync("node", ["-e", `require("fs").writeFileSync(${JSON.stringify(metaFile)}, JSON.stringify(${JSON.stringify({ ...meta, app_platforms: undefined, platforms: "android" })}))`]);
  execFileSync("node", [
    join(here, "..", "scripts", "render-comment.mjs"),
    "--root", root, "--prefix", "prove-", "--meta", metaFile,
    "--review", join(root, "prove-review", "review.md"), "--previous", join(out, "none.md"), "--out", join(out, "comment"),
  ]);
  const result = JSON.parse(readFileSync(join(out, "comment", "result.json"), "utf8"));
  assert.equal(result.state, "success");
  for (const name of result.attachments) assert.ok(existsSync(join(out, "comment", name)), name);
  const body = readFileSync(join(out, "comment", "comment.md"), "utf8");
  assert.match(body, /### prove \(CI\): PASS on Android 36 · iOS not run/);
});

test("fills the prompt templates and refuses missing values", () => {
  assert.equal(fill("PR #{{pr}}: {{title}}", { pr: 5, title: "a {{b}} c" }), "PR #5: a {{b}} c");
  assert.throws(() => fill("{{nope}}", {}), /no value for nope/);
  for (const name of ["ci-prove.md", "review.md"]) {
    const template = readFileSync(join(here, "..", "prompts", name), "utf8");
    const keys = [...new Set([...template.matchAll(/\{\{(\w+)\}\}/g)].map((m) => m[1]))];
    assert.ok(keys.length > 3, name);
    assert.ok(!template.includes("\u2014"), `${name}: no em dashes`);
  }
});
