import gleam/option
import temporary
import unitest/internal/discovery
import unitest/internal/outcome.{type Outcome}
import unitest/internal/test_failure.{type TestFailure}

pub fn with_temp_dir(next: fn(String) -> a) -> a {
  let assert Ok(result) = temporary.create(temporary.directory(), next)
  result
}

pub fn with_temp_file(next: fn(String) -> a) -> a {
  let assert Ok(result) = temporary.create(temporary.file(), next)
  result
}

pub fn test_case(module: String, name: String) -> discovery.Test {
  discovery.Test(
    module:,
    name:,
    tags: [],
    file_path: "test/" <> module <> ".gleam",
    line_span: discovery.LineSpan(1, 10),
  )
}

pub fn make_failure(
  file: String,
  line: Int,
  kind: test_failure.FailureKind,
) -> Outcome {
  outcome.Failed(test_failure.TestFailure(
    location: test_failure.location(file, line),
    kind:,
  ))
}

pub fn generic_failure(message: String) -> TestFailure {
  test_failure.TestFailure(
    location: option.None,
    kind: test_failure.Generic(message:),
  )
}
