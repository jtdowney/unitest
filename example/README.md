# Unitest Demo

This project demonstrates the features of unitest.

## Running Tests

```bash
# Run all tests (with random ordering)
gleam test

# Run with a specific seed for reproducible ordering
gleam test -- --seed 12345

# Run only tests in a specific file
gleam test -- demo_test.gleam

# Run a single test
gleam test -- --test tagged_test.fibonacci_small_test

# Run only tests with a specific tag
gleam test -- --tag slow
gleam test -- --tag integration
```
