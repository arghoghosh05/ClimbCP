export function shouldContinueFullPage(length: number, requestedLength: number): boolean {
  return length === requestedLength;
}

export function shouldContinueIncremental(items: Array<{ id: number }>, lastExternalId: number): boolean {
  return items.length > 0 && items.some((item) => item.id > lastExternalId);
}
