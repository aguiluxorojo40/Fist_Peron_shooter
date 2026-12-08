# Tests

Run the suite headless (from the project root):

```sh
godot --headless --editor --path . --import   # first run / after asset changes
tools/ci/run_tests.sh                          # runs res://tests/test_runner.tscn
```

- The suite runs as a **scene**, not with `--script`: autoloads such as `LogService` are not
  resolvable in script mode, so dependent scripts fail to compile and their tests were silently skipped.
- `tools/ci/run_tests.sh <min>` fails on a non-zero exit, on any `SCRIPT ERROR`/parse error, on a missing
  summary line, or when fewer than `<min>` assertions ran. The default floor lives in
  `tools/ci/min_assertions.txt` (single source for every workflow); raise it whenever assertions are added.
  `TEST_TIMEOUT` (seconds, default 180) bounds the run.
