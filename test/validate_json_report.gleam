import argv
import gleam/dynamic/decode
import gleam/int
import gleam/io
import gleam/json
import gleam/list
import simplifile

type TestEntry {
  TestEntry(module: String, function: String, duration_ms: Int, outcome: String)
}

type JsonReport {
  JsonReport(seed: Int, runtime_ms: Int, tests: List(TestEntry))
}

pub fn main() -> Nil {
  let assert [json_path] = argv.load().arguments
    as "Usage: gleam run -m validate_json_report -- <report.json>"

  let assert Ok(json_body) = simplifile.read(json_path)
  let assert Ok(report) = json.parse(json_body, json_report_decoder())

  let count = list.length(report.tests)
  assert count > 0

  assert report.runtime_ms >= 0
  assert list.all(report.tests, fn(entry) {
    entry.module != ""
    && entry.function != ""
    && entry.duration_ms >= 0
    && entry.outcome == "passed"
  })

  io.println(
    "Validated " <> int.to_string(count) <> " passed tests in " <> json_path,
  )
}

fn json_report_decoder() -> decode.Decoder(JsonReport) {
  let entry_decoder = {
    use module <- decode.field("module", decode.string)
    use function <- decode.field("function", decode.string)
    use duration_ms <- decode.field("duration_ms", decode.int)
    use outcome <- decode.field("outcome", decode.string)
    decode.success(TestEntry(module:, function:, duration_ms:, outcome:))
  }
  use seed <- decode.field("seed", decode.int)
  use runtime_ms <- decode.field("runtime_ms", decode.int)
  use tests <- decode.field("tests", decode.list(entry_decoder))
  decode.success(JsonReport(seed:, runtime_ms:, tests:))
}
