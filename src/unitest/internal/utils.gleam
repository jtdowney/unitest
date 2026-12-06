import gleam/int
import gleam/list
import gleam/string
import gleam/time/duration.{type Duration}

pub fn format_duration(value: Duration) -> String {
  case duration.to_milliseconds(value) {
    n if n <= 0 -> "< 1ms"
    n if n < 1000 -> int.to_string(n) <> "ms"
    n if n < 60_000 -> {
      let seconds = n / 1000
      case n % 1000 / 100 {
        0 -> int.to_string(seconds) <> "s"
        tenths -> int.to_string(seconds) <> "." <> int.to_string(tenths) <> "s"
      }
    }
    n if n < 3_600_000 -> {
      let total_seconds = n / 1000
      int.to_string(total_seconds / 60)
      <> "m "
      <> int.to_string(total_seconds % 60)
      <> "s"
    }
    n -> {
      let total_minutes = n / 60_000
      int.to_string(total_minutes / 60)
      <> "h "
      <> int.to_string(total_minutes % 60)
      <> "m"
    }
  }
}

pub fn join_present(parts: List(String), separator: String) -> String {
  parts
  |> list.filter(fn(part) { part != "" })
  |> string.join(separator)
}

pub fn indented_lines(items: List(String)) -> String {
  items
  |> list.map(fn(item) { "  " <> item })
  |> string.join("\n")
}

pub fn maybe_color(
  text: String,
  use_color: Bool,
  color: fn(String) -> String,
) -> String {
  case use_color {
    True -> color(text)
    False -> text
  }
}

fn wrap_sgr(open: String, close: String, text: String) -> String {
  "\u{001b}[" <> open <> "m" <> text <> "\u{001b}[" <> close <> "m"
}

pub fn red(text: String) -> String {
  wrap_sgr("31", "39", text)
}

pub fn green(text: String) -> String {
  wrap_sgr("32", "39", text)
}

pub fn yellow(text: String) -> String {
  wrap_sgr("33", "39", text)
}

pub fn cyan(text: String) -> String {
  wrap_sgr("36", "39", text)
}

pub fn dim(text: String) -> String {
  wrap_sgr("2", "22", text)
}
