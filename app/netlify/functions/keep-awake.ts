import { SUPABASE_ANON_KEY, SUPABASE_URL } from '../lib/common';

/**
 * Runs twice a day on Netlify's schedule and makes one tiny database read, so the
 * free Supabase project never counts as inactive (it pauses after ~7 idle days).
 * Reads nothing private: the public key only, and row security returns no rows.
 */
export default async () => {
  try {
    const r = await fetch(`${SUPABASE_URL}/rest/v1/styles?select=id&limit=1`, {
      headers: { apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${SUPABASE_ANON_KEY}` },
    });
    console.log('keep-awake', r.status);
  } catch (e) {
    console.error('keep-awake failed', e);
  }
  return new Response('ok');
};

export const config = { schedule: '17 3,15 * * *' };
