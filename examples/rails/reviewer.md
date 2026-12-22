- Every change to `app/` or `lib/` needs a test in `test/` that fails without
  it. A change with no such test is `must_fix`.
- Check new queries for N+1s in loops over associations, and for missing
  indexes on new `where` columns. Both are `should_fix` unless the issue is
  about performance.
- A controller action that changes data must check authorization the way its
  neighbours do. A missing check is `must_fix`.
- Don't flag rubocop style: verify.sh already ran rubocop on the changed files.
