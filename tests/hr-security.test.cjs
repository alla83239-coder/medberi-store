const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const schema = fs.readFileSync(path.join(root, 'MedBeri/supabase-hr.sql'), 'utf8');
const storage = fs.readFileSync(path.join(root, 'MedBeri/supabase-hr-storage.sql'), 'utf8');
const page = fs.readFileSync(path.join(root, 'MedBeri/warehouse-prototype/hr.html'), 'utf8');
const warehousePage = fs.readFileSync(path.join(root, 'MedBeri/warehouse-prototype/index.html'), 'utf8');

test('HR identity data is separated and RLS protected', () => {
  for (const table of ['hr_employee_private', 'hr_employee_documents', 'hr_family_members']) {
    assert.ok(schema.includes('alter table public.' + table + ' enable row level security'));
  }
  assert.ok(schema.includes("role in ('owner','hr_admin','hr_manager','payroll','hr_viewer')"));
  assert.ok(schema.includes('create policy hr_private_read'));
  assert.ok(schema.includes('create policy hr_documents_read'));
  assert.ok(schema.includes('create policy hr_family_read'));
  assert.ok(schema.includes('using (public.hr_can_manage() or public.hr_can_payroll())'));
  assert.ok(schema.includes('revoke all on function public.hr_write_change_audit() from public, anon, authenticated;'));
  assert.ok(schema.includes('revoke delete on public.hr_employees, public.hr_employment_terms from authenticated;'));
  assert.ok(!schema.includes('create policy hr_employees_delete'));
  assert.ok(schema.includes('set search_path = pg_catalog, public, pg_temp'));
  assert.ok(!schema.includes('returns boolean language sql stable security definer'));
});

test('HR audit is append-only for clients and excludes personal values', () => {
  assert.ok(schema.includes('create trigger hr_audit_immutable before update or delete'));
  assert.ok(schema.includes('revoke insert,update,delete on public.hr_audit_log from authenticated'));
  assert.ok(schema.includes("'changed_fields'"));
  assert.ok(!schema.includes("jsonb_build_object('old'"));
  assert.ok(!schema.includes("jsonb_build_object('new'"));
});

test('employee document storage is private and access-controlled', () => {
  assert.ok(storage.includes("'hr-employee-documents',\n  'hr-employee-documents',\n  false"));
  assert.ok(storage.includes('public.hr_can_view_sensitive()'));
  assert.ok(storage.includes('hr_employee_documents d'));
  assert.ok(page.includes('name="file"'));
  assert.ok(page.includes('createSignedUrl(d.data.storage_object_key,60)'));
});

test('warehouse and HR share one Supabase sign-in session', () => {
  assert.ok(warehousePage.includes('Единый вход МёдБери'));
  assert.ok(warehousePage.includes("sb.auth.getSession()"));
  assert.ok(warehousePage.includes("href=\"./hr.html\""));
  assert.ok(page.includes('Единый вход МёдБери'));
  assert.ok(page.includes("sb.auth.getSession()"));
  assert.ok(page.includes('href=\"./index.html\"'));
  assert.ok(!warehousePage.includes("await sb.auth.signOut();setStatus('Нет доступа')"));
  assert.ok(!page.includes("await sb.auth.signOut();status('Нет доступа')"));
});

test('unified demo entrance gates both warehouse and HR local prototype', () => {
  const demo = fs.readFileSync(path.join(root, 'MedBeri/warehouse-prototype/demo.html'), 'utf8');
  assert.ok(demo.includes('id="demo-login-screen"'));
  assert.ok(demo.includes('id="demo-app" hidden'));
  assert.ok(demo.includes('DEMO_LOGIN="demo"'));
  assert.ok(demo.includes('DEMO_PASSWORD="MedberiDemo2026!"'));
  assert.ok(demo.includes('sessionStorage.setItem("mb-demo-auth-v1","ok")'));
  assert.ok(demo.includes('sessionStorage.removeItem("mb-demo-auth-v1")'));
  assert.ok(demo.includes('switchModule(\'warehouse\')'));
  assert.ok(demo.includes('switchModule(\'hr\')'));
  assert.ok(demo.includes('localStorage.setItem("mb-warehouse-prototype-v2"'));
});
