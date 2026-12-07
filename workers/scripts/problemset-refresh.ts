import { createClient } from '@supabase/supabase-js';
import { createCodeforcesAdapter } from '../src/adapters/codeforces.js';

const url = process.env.SUPABASE_URL;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !serviceRoleKey) throw new Error('Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY');

const supabase = createClient(url, serviceRoleKey, { auth: { persistSession: false } });
const acquireSlot = async (_host: 'codeforces', maxWaitMs: number) => {
  const { data, error } = await supabase.rpc('acquire_slot', {
    host: 'codeforces',
    max_wait_ms: maxWaitMs,
  });
  if (error) throw error;
  return data ? new Date(data) : null;
};

const adapter = createCodeforcesAdapter(acquireSlot);
const catalog = await adapter.fetchProblemCatalog();
const rows = catalog.map((problem) => ({
  platform: 'codeforces',
  problem_key: problem.problemKey,
  contest_id: problem.contestId ?? null,
  idx: problem.idx ?? null,
  name: problem.name,
  contest_name: null,
  rating: problem.rating ?? null,
  tags: problem.tags,
  solved_count: problem.solvedCount,
  is_special: problem.isSpecial,
  canonical_key: problem.canonicalKey,
  fetched_at: new Date().toISOString(),
}));

if (rows.length === 0) throw new Error('Problem catalog is empty');
const { error } = await supabase
  .from('problems')
  .upsert(rows, { onConflict: 'platform,problem_key', count: 'exact' });
if (error) throw error;
