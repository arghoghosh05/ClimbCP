import { AdapterRegistry } from './adapters/registry.js';
import { createCodeforcesAdapter } from './adapters/codeforces.js';

export * from './adapters/types.js';
export * from './adapters/registry.js';
export * from './adapters/codeforces.js';

export function createDefaultRegistry(acquireSlot: Parameters<typeof createCodeforcesAdapter>[0]): AdapterRegistry {
  const registry = new AdapterRegistry();
  registry.register(createCodeforcesAdapter(acquireSlot));
  return registry;
}
