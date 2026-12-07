import type { PlatformAdapter, PlatformId } from './types.js';

export class AdapterRegistry {
  private readonly adapters = new Map<PlatformId, PlatformAdapter>();

  register(adapter: PlatformAdapter): void {
    this.adapters.set(adapter.id, adapter);
  }

  get(id: PlatformId): PlatformAdapter {
    const adapter = this.adapters.get(id);
    if (!adapter) throw new Error(`Unknown platform adapter: ${id}`);
    return adapter;
  }
}
