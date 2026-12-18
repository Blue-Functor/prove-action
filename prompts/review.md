Review pull request #{{pr}} ({{title}}) in {{repo}}, branch {{head}} into {{base}}. You run in a GitHub Actions job, nobody is watching, and you must not ask questions.

1. Start the `prove:pr-reviewer` agent with the repo path {{repo_dir}} and the PR number {{pr}}. Pass nothing else.
2. Write its report, unchanged, to `{{out}}/review.md`.
3. Write `{{out}}/notes.md` for the people who will check this PR on devices next. Under 300 words, plain language:
   - What the change does, from the diff, in one or two sentences.
   - The screens, flows and states it touches, as specific as the diff lets you be (screen names, routes, components).
   - Edge cases worth checking on a device, from what the code does (empty, error, long text, permissions, offline).
   - Platforms where it can't show at all, if the code makes that clear (for example only an `.ios.tsx` file changed).
   - The `[must]` findings from the review that a device check could confirm or rule out.

Don't edit, commit, push or comment anywhere. Your last message is one line: the review's verdict.
