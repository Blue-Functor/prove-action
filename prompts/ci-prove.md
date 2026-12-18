Run the prove skill (`prove:prove`) at level {{level}} for {{platform}} only.

You are running /prove inside a GitHub Actions job, on a throwaway runner, for pull request #{{pr}} in {{repo}}. Nobody is watching: never ask a question, never wait for a person. Follow the prove skill, with the changes below. Where they disagree with the skill, these win.

## The pull request

- #{{pr}}: {{title}}
- Branch {{head}} into {{base}}, head commit {{sha}}. The checkout at {{repo_dir}} is that commit, with full history, so `git diff origin/{{base}}...HEAD` works.
- Description:

{{body}}

What to check: {{instructions}}

## Code review notes

Another job reviewed the code of this PR. Use its notes to find what the change touches and which screens and edge cases matter. Don't review the code again, and don't run the pr-reviewer agent, even at thorough.

{{review}}

## What is already done for you

- Platform: {{platform}} only. Other jobs check the other platforms.
- Device: {{device}}
  It is yours for the whole job. Don't boot another one, don't take slot locks, don't read or write `~/.config/prove/machine.json`, and skip the cleanup steps for devices: the runner is thrown away after this job.
- Dev client: {{dev_client}}
  If none was installed, build or fetch it as the recipe's `dev_client` says. If the recipe pins a CPU architecture that the emulator doesn't run (an `arm64-v8a` build on an `x86_64` emulator), build for the emulator's architecture instead and say so in report.md.
- Dependencies are installed and Claude Code's tools are ready. Node, Ruby, CocoaPods, Java and the Android SDK are the runner's.
- Port for Metro or the dev server: {{port}}. Use it for `{port}` in the recipe.
- Secrets are already in the environment under the names the recipe's `secrets` lists. If the app reads them from the recipe's `env_file`, write that file from the environment. Never print a secret, and never put one in a file in the proof folder.
- These environment variables were set by the workflow and win over the recipe's `env`: {{overrides}}. Make sure the app gets them (in the env file and in the bundler's environment), not the recipe's value.

## Not on this runner

- Don't start the recipe's `services`. The app talks to the back end the overrides point at. That back end is shared: follow the guide's data rules to the letter, name everything you create as test data, delete it at the end unless the guide says to keep it, and list what you left behind.
- Don't fix the code. CI checks the PR as it is. If the app is wrong, that is a FAIL, with the screenshot that shows it and your best guess at the cause (file and line if you know it).
- Don't commit, push, comment on the PR, or post anywhere. A later job posts your result.
- Don't edit anything under `.claude/prove/`. What the next run should know (a trap, a quicker way to a screen, accounts you used and the state you left them in) goes in report.md under "Suggested for guide.md".

## Time

You have about {{minutes}} minutes. Plan for it. If setup eats most of it, stop and write the verdict with what you have: a COULD NOT VERIFY with a clear reason is worth more than a run cut off with nothing written.

## Proof folder

Use {{out}} as the proof folder, not `~/prove/...`. Screenshots, recordings, report.md and process logs go there as the skill says (logs in `logs/`).

- Screenshots: PNG.
- Recordings: H.264 video, under 30 seconds and under 10 MB each: `.mp4` on Android, `.mov` on iOS (simctl writes QuickTime whatever the name). On Android use `adb shell screenrecord --size 720x1600 --bit-rate 4000000`, and stop it by sending SIGINT to the screenrecord process on the device (`adb shell pkill -INT screenrecord`), never by killing adb, or the file is broken. On iOS use `xcrun simctl io <udid> recordVideo --codec h264 <name>.mov` and stop it with SIGINT.
- At standard and thorough, run the `prove:judge` agent as the skill says.

## Finish with verdict.json

The last thing you do is write `{{out}}/verdict.json`. Write it even when you couldn't check anything. A later job reads only this file and the files it names, so it must stand on its own:

```json
{
  "platform": "{{platform}}",
  "verdict": "PASS",
  "line": "Android 36: passed, 6 checks. Delete removes the tapped row and the count updates.",
  "summary": "Two or three sentences for the PR author: what you checked, what you saw, anything that surprised you.",
  "checks": [
    {"step": "Open Settings, tap Delete on the second row", "expected": "The second row is gone and the count reads 4", "saw": "Second row gone, count 4", "result": "pass", "screenshot": "02-tapped-delete.png"}
  ],
  "key_screenshots": [
    {"file": "02-tapped-delete.png", "caption": "After deleting the second row"}
  ],
  "recordings": [
    {"file": "03-swipe-to-delete.mp4", "caption": "Swipe to delete, with the row animating out"}
  ],
  "judge": {"ran": true, "pass": 5, "fail": 0, "unclear": 1, "note": "Unclear on the toast: it was gone by the screenshot; the recording shows it."},
  "not_checked": ["Dark mode: not part of standard"],
  "left_behind": ["TEST delete-row account +1 555 555 0142, 4 rows left"]
}
```

- `verdict`: one of `PASS`, `FAIL`, `COULD NOT VERIFY`, `NOT NEEDED`. NOT NEEDED means the change can't show on {{platform}} (for example it only touches the server or another platform's code); say why in `line`.
- `line`: the skill's one verdict line for this platform.
- `result` in checks: `pass`, `fail` or `unclear`.
- `key_screenshots`: the few that prove the verdict, at most 6, in order. File names are relative to the proof folder.
- `recordings`: at most 2.
- Every file you name must exist in the proof folder.
