export function nonexistentFunction() {
  const obj = {};
  obj.thisMethodDoesNotExist();
}

export function crash() {
  throw new Error("simulated crash");
}
