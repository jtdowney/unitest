# unitest

[![Package Version](https://img.shields.io/hexpm/v/unitest)](https://hex.pm/packages/unitest)
[![Hex Docs](https://img.shields.io/badge/hex-docs-ffaff3)](https://hexdocs.pm/unitest/)

A Gleam test runner with random ordering, tagging, and CLI filtering. It is a drop-in replacement for gleeunit if you're already using asserts.

## Installation

1. Swap gleeunit for unitest:

   ```sh
   gleam remove gleeunit
   gleam add unitest --dev
   gleam clean
   ```

2. Open `test/project_test.gleam` and replace `import gleeunit` with `import unitest` and `gleeunit.main()` with `unitest.main()`.

## Quick Start

Create `test/yourapp_test.gleam`:

```gleam
import unitest

pub fn main() {
  unitest.main()
}

pub fn addition_test() {
  assert 1 + 1 == 2
}
```

Run with `gleam test`.

## Features

- Random test ordering with reproducible seeds
- Test tagging for categorization and filtering
- Runtime guards for conditional test execution (platform, version checks)
- CLI filtering by file path, line number, test name, or tag
- Parallel test execution with configurable worker count
- Per-test timeouts on both Erlang and JavaScript
- Streaming dot (default) or `--trace` output, `--slowest <n>` timing summary, and JSON / JUnit XML reports

## Why you may not want to use unitest

- It pulls in more dependencies than gleeunit (for discovery, CLI parsing, and seeded shuffling) and requires `node:worker_threads` (Node, Bun, or Deno 2+) on JavaScript.

## Future Work?

- Wildcard filtering
- Smarter tag discovery

## CLI Usage

```bash
gleam test                                    # Random order
gleam test -- --seed 123                      # Reproducible order
gleam test -- --trace                         # Print each test as it finishes (or -v)
gleam test -- --slowest 5                     # Print the 5 slowest tests in the summary
gleam test -- test/my_mod_test.gleam          # All tests in file
gleam test -- test/my_mod_test.gleam:42       # Test at line 42
gleam test -- --test my_mod_test.add_test     # Specific test by name (repeatable; or -t)
gleam test -- --tag slow                      # Tests with tag
gleam test -- test/foo_test.gleam --tag slow  # Combine file + tag
gleam test -- --workers 4                     # Parallel with 4 workers (or -j)
gleam test -- --workers auto                  # Parallel with one worker per CPU core
gleam test -- --timeout 30000                 # Per-test timeout in milliseconds (0 disables)
gleam test -- --json-report report.json       # Write JSON report alongside output
gleam test -- --junit-report junit.xml        # Write JUnit XML report alongside output
gleam test -- --no-color                      # Disable colored output
```

The `test/` prefix can be omitted from file paths: `my_mod_test.gleam` will match `test/my_mod_test.gleam`. Absolute paths and Windows-style separators (`C:\proj\test\my_mod_test.gleam:42`) also work.

> [!NOTE]
> On JavaScript, unitest runs tests in `node:worker_threads` workers so synchronous hangs time out as they do on Erlang. Workers are reused across tests, so leaked timers or unhandled rejections after a test returns can crash a later test in the same worker.

## Parallel Execution

Tests run sequentially (`1` worker) by default. Set a different worker count in code with `unitest.workers(count)`, or use one worker per available CPU core with `unitest.auto_workers`:

```gleam
import unitest

pub fn main() {
  unitest.defaults()
  |> unitest.workers(4)
  |> unitest.run
}
```

Or auto-detect the CPU core count:

```gleam
import unitest

pub fn main() {
  unitest.defaults()
  |> unitest.auto_workers
  |> unitest.run
}
```

The `--workers <n>` and `--workers auto` CLI flags override this setting.

## Timeouts

Each test has a 60-second timeout by default.

```gleam
import gleam/time/duration
import unitest

pub fn main() {
  unitest.defaults()
  |> unitest.timeout(duration.seconds(30))
  |> unitest.run
}
```

The `--timeout <ms>` CLI flag overrides this setting.

## Tagging Tests

Mark tests for selective execution:

```gleam
import unitest

pub fn slow_test() {
  use <- unitest.tag("slow")
  // slow test code
}

pub fn integration_db_test() {
  use <- unitest.tags(["integration", "database"])
  // integration test code
}
```

## Error Results (Opt-In)

Tests can return `Result(a, e)` instead of `Nil`. With `unitest.check_results(True)`, returning `Error(reason)` fails the test:

```gleam
import unitest

pub fn main() {
  unitest.defaults()
  |> unitest.check_results(True)
  |> unitest.run
}

pub fn validation_test() -> Result(Nil, String) {
  case validate_config() {
    Ok(_) -> Ok(Nil)
    Error(msg) -> Error(msg)
  }
}
```

This is useful for tests that naturally work with `Result` types, avoiding the need for `let assert Ok(_) = ...` patterns.

## Runtime Guards

Skip tests at runtime based on conditions that can't be checked at compile time:

```gleam
import unitest

pub fn otp27_feature_test() {
  use <- unitest.guard(otp_version() >= 27)
  // test runs only if OTP >= 27
}

pub fn requires_database_test() {
  use <- unitest.guard(envoy.get("DATABASE_URL") |> result.is_ok)
  // test runs only if DATABASE_URL is set
}
```

Guards and tags can be combined:

```gleam
pub fn slow_integration_test() {
  use <- unitest.tag("slow")
  use <- unitest.guard(envoy.get("CI") |> result.is_ok)
  // slow test that only runs in CI
}
```

Skipped tests show as `S` in the output.

## Ignoring Tags by Default

Skip certain tags unless explicitly requested:

```gleam
import unitest

pub fn main() {
  unitest.defaults()
  |> unitest.ignored_tags(["slow"])
  |> unitest.run
}
```

Tests tagged "slow" will show as `S` (skipped).
Override with `gleam test -- --tag slow`.
