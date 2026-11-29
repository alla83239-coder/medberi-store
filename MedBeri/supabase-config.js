// Public browser configuration for the MedBeri Supabase project.
// The publishable key is intended for client-side use. Protect all tables with RLS.
window.MEDBERI_SUPABASE_URL = "https://myasyolkvsiskbpjfkjl.supabase.co";
window.MEDBERI_SUPABASE_PUBLISHABLE_KEY = "sb_publishable_nqw-KD7Osx065qZGzusVBw_V5iTr6ov";
window.medberiSupabase = window.supabase
  ? window.supabase.createClient(
      window.MEDBERI_SUPABASE_URL,
      window.MEDBERI_SUPABASE_PUBLISHABLE_KEY
    )
  : null;
