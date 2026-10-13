- Ruby and `PARALLEL_WORKERS=1` are already set in your environment. Run
  `bin/rails test` directly.
- Run one test file, or one test by line (`bin/rails test path:LINE`), per
  command. Don't run whole directories or the full suite. Full CI runs on the
  PR.
- Run `bin/rubocop` only on the files you changed.
- Never add `Co-Authored-By` lines or any mention of AI to commit messages.
  The harness rejects such commits.
- Every change to `app/` or `lib/` needs a test that covers it, added or
  updated in the same branch. The harness runs the matching
  `test/<same path>_test.rb`, and the controller test for a view. With no
  matching test, it hands the issue back.
- Read CLAUDE.md, and the notes it points to for the area you're changing,
  before you change it. If you change the reasoning they record, update them.
  Notes under `.claude/` go through `.agent-loop-staged/dot-claude/...`,
  because you can't edit `.claude/` directly.
- You can't change `Gemfile`, `Gemfile.lock`, credentials, `bin/` or
  `.github/`. If the task needs any of them, stop with `BLOCKED:`.
- You can't run migrations. If the task needs a schema change, stop with
  `BLOCKED:`.
