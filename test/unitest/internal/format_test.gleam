import birdie
import gleam/int
import gleam/list
import gleam/string
import gleam/time/duration
import unitest/internal/format

pub fn ansi_helpers_wrap_sgr_codes_test() {
  assert format.red("x") == "\u{001b}[31mx\u{001b}[39m"
  assert format.green("x") == "\u{001b}[32mx\u{001b}[39m"
  assert format.yellow("x") == "\u{001b}[33mx\u{001b}[39m"
  assert format.cyan("x") == "\u{001b}[36mx\u{001b}[39m"
  assert format.dim("x") == "\u{001b}[2mx\u{001b}[22m"
}

pub fn format_duration_edge_cases_test() {
  [
    0, 1, 500, 999, 1000, 1050, 1500, 45_000, 59_999, 60_000, 90_000, 300_000,
    3_599_000, 3_600_000, 3_723_000, 90_000_000,
  ]
  |> list.map(fn(ms) {
    int.to_string(ms) <> " ms -> " <> format.duration(duration.milliseconds(ms))
  })
  |> string.join("\n")
  |> birdie.snap("format_duration across edge cases")
}

pub fn format_duration_negative_clamps_test() {
  assert format.duration(duration.milliseconds(-1)) == "< 1ms"
  assert format.duration(duration.milliseconds(-5)) == "< 1ms"
}

pub fn join_present_skips_empty_parts_test() {
  assert format.join_present(["a", "", "b"], ", ") == "a, b"
  assert format.join_present(["", ""], ", ") == ""
}

pub fn maybe_color_applies_only_when_enabled_test() {
  let bracket = fn(text) { "<" <> text <> ">" }
  assert format.maybe_color("x", True, bracket) == "<x>"
  assert format.maybe_color("x", False, bracket) == "x"
}
