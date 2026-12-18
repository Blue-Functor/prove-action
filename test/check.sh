#!/usr/bin/env bash
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
failures=0
err=$(mktemp)
pass() { printf 'ok    %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }

for script in "$here"/scripts/*.sh; do
  if bash -n "$script" 2>"$err"; then pass "syntax $(basename "$script")"; else fail "syntax $(basename "$script"): $(cat "$err")"; fi
done

for yaml in "$here/.github/workflows/prove.yml" "$here/actions/prepare/action.yml" "$here/examples/expo-app/prove.yml"; do
  if ruby -ryaml -rdate -e 'YAML.safe_load(File.read(ARGV[0]), permitted_classes: [Date, Time], aliases: true)' "$yaml" 2>"$err"; then
    pass "yaml $(basename "$(dirname "$yaml")")/$(basename "$yaml")"
  else
    fail "yaml $yaml: $(cat "$err")"
  fi
done

ruby -ryaml -rjson -e '
  wf = YAML.safe_load(File.read(ARGV[0]), aliases: true)
  jobs = wf["jobs"]
  problems = []
  jobs.each do |name, job|
    steps = job["steps"] || []
    first = steps[0] || {}
    problems << "#{name}: first step is not the self lookup" unless first["id"] == "self"
    problems << "#{name}: no id-token permission" unless job.dig("permissions", "id-token") == "write"
    uses = steps.map { |s| s["uses"] }.compact
    uses.each { |u| problems << "#{name}: #{u} is not pinned to a commit" if u.include?("@") && u !~ /@[0-9a-f]{40}$/ }
  end
  %w[android ios web].each do |p|
    names = jobs[p]["steps"].map { |s| s["run"].to_s }
    problems << "#{p}: no finalize step" unless names.any? { |r| r.include?("finalize.sh #{p}") }
  end
  problems << "post: needs all jobs" unless jobs["post"]["needs"].sort == %w[android ios review web]
  problems << "post: bot token outside post" if jobs.reject { |n, _| n == "post" }.to_s.include?("PROVE_BOT_TOKEN")
  problems << "EXPO_TOKEN outside dev client steps" if jobs.values.flat_map { |j| j["steps"] }.reject { |s| s["name"] == "Get the dev client" }.to_s.include?("EXPO_TOKEN")
  if problems.empty? then puts "ok    workflow shape" else problems.each { |p| puts "FAIL  workflow: #{p}" }; exit 1 end
' "$here/.github/workflows/prove.yml" || failures=$((failures + 1))

caller_perms=$(ruby -ryaml -rjson -e 'puts YAML.safe_load(File.read(ARGV[0]))["permissions"].to_json' "$here/examples/expo-app/prove.yml")
needed=$(ruby -ryaml -rjson -e '
  wf = YAML.safe_load(File.read(ARGV[0]), aliases: true)
  rank = { "read" => 1, "write" => 2 }
  out = {}
  wf["jobs"].each_value { |j| (j["permissions"] || {}).each { |k, v| out[k] = v if rank[v].to_i > rank[out[k]].to_i } }
  puts out.to_json' "$here/.github/workflows/prove.yml")
if jq -e -n --argjson have "$caller_perms" --argjson need "$needed" '
  {read: 1, write: 2} as $r | [$need | to_entries[] | select(($r[$have[.key] // ""] // 0) < $r[.value])] | length == 0' >/dev/null; then
  pass "example caller grants what the jobs ask for"
else
  fail "example caller permissions: has $caller_perms, jobs need $needed"
fi

recipes=("$@")
for recipe in "${recipes[@]}"; do
  if out=$(ruby "$here/scripts/recipe-to-json.rb" "$recipe" 2>&1) && jq -e '.apps | length > 0' <<<"$out" >/dev/null; then
    pass "recipe $recipe ($(jq -r '.apps | keys | join(", ")' <<<"$out"))"
  else
    fail "recipe $recipe: $out"
  fi
done

if [[ ${#recipes[@]} -gt 0 ]]; then
  work=$(mktemp -d)
  mkdir -p "$work/repo/.claude/prove" "$work/root"
  cp "${recipes[0]}" "$work/repo/.claude/prove/recipe.yml"
  printf '{"packageManager":"yarn@4.5.0"}' > "$work/repo/package.json"
  : > "$work/repo/yarn.lock"
  echo 22 > "$work/repo/.nvmrc"
  export PROVE_ROOT="$work/root" PROVE_REPO_DIR="$work/repo" GITHUB_OUTPUT="$work/output" GITHUB_ENV="$work/env"
  : > "$GITHUB_OUTPUT"; : > "$GITHUB_ENV"
  if PROVE_PLATFORM=android bash "$here/scripts/recipe.sh" 2>"$work/err" &&
     grep -q 'yarn' "$GITHUB_OUTPUT" && grep -q 'repo/.nvmrc' "$GITHUB_OUTPUT" && grep -q true "$GITHUB_OUTPUT" && [[ -s "$work/root/app.json" ]]; then
    pass "recipe.sh picks app '$(grep -A1 '^app<<' "$GITHUB_OUTPUT" | tail -1)' and finds yarn, .nvmrc, corepack"
  else
    fail "recipe.sh: $(cat "$work/err")"
  fi
  first_secret=$(jq -r '.secrets // {} | to_entries[0] | .value // empty' "$work/root/app.json")
  first_env=$(jq -r '.secrets // {} | to_entries[0] | .key // empty' "$work/root/app.json")
  if [[ -n "$first_secret" ]]; then
    : > "$GITHUB_ENV"
    if PROVE_ALL_SECRETS="{\"$first_secret\":\"s3cret\",\"other\":\"x\"}" PROVE_ENV_OVERRIDES=$'EXPO_PUBLIC_API_BASE_URL=https://api.dev.example.com\n\nA_B=c=d' \
       bash "$here/scripts/export-env.sh" 2>"$work/err" &&
       grep -q "^$first_env<<" "$GITHUB_ENV" && grep -q '^s3cret$' "$GITHUB_ENV" && grep -q '^c=d$' "$GITHUB_ENV" &&
       ! grep -q '^other<<' "$GITHUB_ENV" && grep -qx EXPO_PUBLIC_API_BASE_URL "$work/root/env-overrides.txt"; then
      pass "export-env.sh exports only the recipe's secrets, and the overrides"
    else
      fail "export-env.sh: $(cat "$work/err")"
    fi
    if PROVE_ALL_SECRETS='{}' PROVE_ENV_OVERRIDES='1BAD=x' bash "$here/scripts/export-env.sh" 2>"$work/err"; then
      fail "export-env.sh accepted a bad variable name"
    else
      pass "export-env.sh refuses a bad variable name"
    fi
  fi

  mkdir -p "$work/bin" "$work/plugin/.claude-plugin"
  echo '{"name":"prove"}' > "$work/plugin/.claude-plugin/plugin.json"
  cat > "$work/bin/claude" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == --help ]]; then echo "--plugin-dir --setting-sources --max-turns --model"; exit 0; fi
printf '%s\n' "$@" > "$PROVE_ROOT/stub-args.txt"
printf '{"type":"system"}\n{"type":"result","result":"PR #7: x\\nVerdict: READY","total_cost_usd":1.25,"num_turns":12,"duration_ms":60000}\n'
STUB
  chmod +x "$work/bin/claude"
  printf '%s\n' '{"number":7,"title":"Add {{pr}} braces","body":"Body with {{level}} in it","sha":"abcdef1234567","head":"feat/x","base":"next"}' > "$work/root/pr.json"
  echo "Android 36 emulator, serial emulator-5554" > "$work/root/device-android.txt"
  echo "Android 36" > "$work/root/label-android.txt"
  export PATH="$work/bin:$PATH" PROVE_PLUGIN_DIR="$work/plugin" GITHUB_REPOSITORY=o/r PROVE_LEVEL=standard PROVE_MINUTES=35 PROVE_CLAUDE_CODE_VERSION=latest
  bash "$here/scripts/claude-flags.sh"
  claude --help > "$work/root/claude-help.txt"
  if bash "$here/scripts/run-prove.sh" android 2>"$err" && ! grep -q '{{' <(grep -v 'Add {{pr}} braces\|Body with {{level}}' "$work/root/prompt-android.md") &&
     grep -q 'Add {{pr}} braces' "$work/root/prompt-android.md" && grep -q -- '--plugin-dir' "$work/root/stub-args.txt" &&
     grep -q 'About 30 minutes\|about 30 minutes' "$work/root/prompt-android.md" && grep -q "Proof folder" "$work/root/prompt-android.md"; then
    pass "run-prove.sh fills the prompt and calls claude with the plugin"
  else
    fail "run-prove.sh: $(cat "$err")"
  fi
  if bash "$here/scripts/finalize.sh" android 2>"$err" &&
     jq -e '.verdict == "COULD NOT VERIFY" and (.line | startswith("Android 36: could not verify")) and .ci.cost_usd == 1.25 and .ci.turns == 12' "$work/root/out/android/verdict.json" >/dev/null; then
    pass "finalize.sh writes COULD NOT VERIFY when the agent left no verdict, with cost and turns"
  else
    fail "finalize.sh: $(cat "$err") $(cat "$work/root/out/android/verdict.json" 2>/dev/null)"
  fi
  echo '{"platform":"android","verdict":"PASS","line":"Android 36: passed."}' > "$work/root/out/android/verdict.json"
  if bash "$here/scripts/finalize.sh" android 2>"$err" && jq -e '.verdict == "PASS" and .ci.label == "Android 36"' "$work/root/out/android/verdict.json" >/dev/null; then
    pass "finalize.sh keeps the agent's verdict and adds the CI facts"
  else
    fail "finalize.sh kept: $(cat "$err")"
  fi
  rm -f "$work/root/transcript-android.jsonl"
  echo '{"platform":"android","verdict":"PASS","line":"Android 36: smoke run passed."}' > "$work/root/out/android/verdict.json"
  if bash "$here/scripts/finalize.sh" android 2>"$err" && jq -e '.verdict == "PASS" and .ci.cost_usd == null' "$work/root/out/android/verdict.json" >/dev/null; then
    pass "finalize.sh works without a Claude transcript (smoke runs)"
  else
    fail "finalize.sh without a transcript: $(cat "$err")"
  fi
  if bash "$here/scripts/review.sh" 2>"$err" && grep -q 'Verdict: READY' "$work/root/out/review/review.md" && jq -e '.cost_usd == 1.25' "$work/root/out/review/meta.json" >/dev/null; then
    pass "review.sh falls back to the agent's last message for review.md"
  else
    fail "review.sh: $(cat "$err")"
  fi
  rm -rf "$work"
fi

if [[ $failures -gt 0 ]]; then echo "$failures failed"; exit 1; fi
echo "all passed"
