import { createClient } from '@supabase/supabase-js';
import { createCodeforcesAdapter } from '../src/adapters/codeforces.js';
import { mapCodeforcesCatalogRows } from '../src/sync/catalog.js';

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
const contests = await adapter.fetchContests();
const { problems: rows, contests: contestRows } = mapCodeforcesCatalogRows(
  catalog,
  contests,
);

if (rows.length === 0) throw new Error('Problem catalog is empty');
if (contests.length === 0) throw new Error('Contest catalog is empty');
const { error: contestError } = await supabase
  .from('contests')
  .upsert(contestRows, { onConflict: 'platform,contest_id' });
if (contestError) throw contestError;

const { error } = await supabase
  .from('problems')
  .upsert(rows, { onConflict: 'platform,problem_key', count: 'exact' });
if (error) throw error;
