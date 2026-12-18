# prove-action

Runs `/prove` on a pull request in GitHub Actions and posts the proof on the PR: screenshots, recordings, a verdict per platform and a code review. The runners are the sandbox. Nothing runs on our own servers.

This repo is only the plumbing (boot devices, fetch dev clients, record, post). The `/prove` skill, the pr-reviewer and the judge live in the private `Blue-Functor/prove` plugin, which each run checks out with a read-only deploy key. Each client repo keeps its own `.claude/prove/recipe.yml` and `guide.md`, the same files a local `/prove` run uses.

## A run

Someone with write access starts it by hand, from the Actions tab or with:

```
gh workflow run prove.yml -f pr=123 -f level=standard -f platforms=android,ios -f notes="the new delete button"
```

Then, in parallel:

| Job | Runner | What it does |
| --- | --- | --- |
| review | ubuntu-latest | The pr-reviewer reads the diff and writes review.md, plus notes for the device jobs |
| android | ubuntu-latest | Emulator from a cached snapshot, dev client from EAS by fingerprint, then `/prove` |
| ios | macos-26 | Simulator, dev client from EAS by fingerprint, then `/prove` |
| web | ubuntu-latest | Playwright Chromium, then `/prove` |
| post | ubuntu-latest | One comment on the PR, edited on every run, plus a `prove` commit status |

Each device job waits up to 5 minutes for the review notes before it starts `/prove`, and runs without them if they're late. Every platform job ends with a `verdict.json`, even when setup failed, so the comment always says what happened.

Only PRs whose branch is in the same repo are checked. PRs from forks are refused.

## What a client repo needs

1. `.claude/prove/recipe.yml` and `guide.md` on the PR's branch (written by a local `/prove` run).
2. `.github/workflows/prove.yml` on the default branch: see [examples/expo-app/prove.yml](examples/expo-app/prove.yml), with the app's dev back end in `env`. `workflow_dispatch` only lists workflows that are on the default branch.
3. Repository variables for the Anthropic federation rule: `PROVE_ANTHROPIC_ORGANIZATION_ID`, `PROVE_ANTHROPIC_SERVICE_ACCOUNT_ID`, `PROVE_ANTHROPIC_FEDERATION_RULE_ID`, and `PROVE_ANTHROPIC_WORKSPACE_ID`. These are ids, not secrets.
4. Secrets:
   - `PROVE_PLUGIN_KEY`: the private half of a read-only deploy key on `Blue-Functor/prove`, one key per client.
   - `PROVE_BOT_TOKEN`: a fine-grained PAT of the client's bot user. The bot needs the **Write** role on the repo: GitHub refuses file uploads to anyone below Write. Only the post job sees this token.
   - `EXPO_TOKEN` if the recipe's `dev_client` uses `eas_profile`. Only the dev client step sees it.
   - Every secret the recipe's `secrets` map names, under the name on the right.

There is no Anthropic API key anywhere. The jobs sign in to Anthropic with the run's GitHub OIDC token (Workload Identity Federation). The token lasts about 5 minutes, so a background loop writes a fresh one to `ANTHROPIC_IDENTITY_TOKEN_FILE` every 4 minutes. If `ANTHROPIC_API_KEY` is set in the environment, it wins, so don't set it.

The federation rule matches the subject `repo:<owner>/<repo>:*` with the claims `repository_owner` and `event_name: workflow_dispatch`. A dispatched run's subject is `repo:<owner>/<repo>:ref:refs/heads/<branch>`.

## Inputs

| Input | Default | |
| --- | --- | --- |
| `pr` | | PR number |
| `level` | `standard` | `quick`, `standard` or `thorough`, as in `/prove` |
| `platforms` | `android` | any of `android`, `ios`, `web` |
| `notes` | | what to check, in words |
| `app` | first app that ships on the platform | the recipe's app name |
| `env` | | `NAME=value` lines that win over the recipe's `env`, such as the back end CI uses |
| `model` | `claude-sonnet-5-5` | for the agent and its subagents |
| `plugin_repo`, `plugin_ref` | `Blue-Functor/prove`, `v1` | where the plugin comes from |
| `eas_cli_version` | `28.5.0` | |
| `build_on_miss` | `true` | start an EAS build when no dev client matches the fingerprint |
| `android_runner`, `android_image` | `ubuntu-latest`, `google_apis` | |
| `ios_runner`, `xcode` | `macos-26`, runner default | |
| `prove_minutes`, `job_minutes` | `35`, `75` | time for the `/prove` step, and for each job |
| `keep_transcript` | `false` | add Claude's transcript to the artifact |
| `smoke` | `false` | test the plumbing without Claude: each device job takes screenshots and a short recording instead of running `/prove`, and the review is skipped. Needs no Anthropic setup and no plugin key |

## What the agent may do in CI

The agent runs `/prove` with the instructions in [prompts/ci-prove.md](prompts/ci-prove.md), which change the skill for CI:

- The device is booted for it. No locks, no `machine.json`.
- The recipe's `services` are not started. The app uses the back end the `env` input points at, and the guide's data rules apply to it.
- It never fixes code, commits, pushes or posts. A wrong app is a FAIL with the screenshot that shows it.
- It never edits `.claude/prove/`. What the guide should learn goes in report.md under "Suggested for guide.md".

## Dev clients

When the recipe's `dev_client` has an `eas_profile`, the job computes the native fingerprint with `eas fingerprint:generate` and looks for a finished build of that profile with that fingerprint. It downloads one if it exists. If not, and `build_on_miss` is on, it starts an EAS build and waits. Any later run with the same fingerprint, on any branch, reuses it. With `build` and `output` instead, the agent builds on the runner as the recipe says.

## Artifacts

Each platform's proof folder (screenshots, recordings, report.md, logs, verdict.json) is kept as the `prove-<platform>` artifact for 14 days, and the review as `prove-review`.

## Tests

```
node --test test/
bash test/check.sh
```

`test/check.sh` parses every recipe it is given, checks shell syntax, and renders the comment from fixtures.
