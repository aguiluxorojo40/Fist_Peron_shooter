# Tests

Run the suite headless (from the project root):

```sh
godot --headless --editor --path . --import   # first run / after asset changes
tools/ci/run_tests.sh 136                      # runs res://tests/test_runner.tscn
```

- The suite runs as a **scene**, not with `--script`: autoloads such as `LogService` are not
  resolvable in script mode, so dependent scripts fail to compile and their tests were silently skipped.
- `tools/ci/run_tests.sh 136<min>` fails on a non-zero exit, on any `SCRIPT ERROR`/parse error, on a missing
  summary line, or when fewer than `<min>` assertions ran. Raise `<min>` in `.github/workflows/ci.yml`
  and here whenever assertions are added.
