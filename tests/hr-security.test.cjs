const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const schema = fs.readFileSync(path.join(root, 'MedBeri/supabase-hr.sql'), 'utf8');
const storage = fs.readFileSync(path.join(root, 'MedBeri/supabase-hr-storage.sql'), 'utf8');
const page = fs.readFileSync(path.join(root, 'MedBeri/warehouse-prototype/hr.html'), 'utf8');

test('HR identity data is separated and RLS protected', () => {
  for (const table of ['hr_employee_private', 'hr_employee_documents', 'hr_family_members']) {
    assert.match(schema, new RegExp('alter table public\\.' + table + ' enable row level security'));
    assert.match(schema, new RegExp('create policy hr_' + (table === 'hr_employee_private' ? 'private' : table === 'hr_employee_documents' ? 'documents' : 'family') + '_read'));
  }
  assert.ok(schema.includes("role in ('owner','hr_admin','hr_manager','payroll','hr_viewer')"));
});

test('HR audit is append-only for clients and excludes personal values', () => {
  assert.match(schema, /create trigger hr_audit_immutable before update or delete/);
  assert.match(schema, /revoke insert,update,delete on public\\.hr_audit_log from authenticated/);
  assert.match(schema, /changed_fields/);
  assert.doesNotMatch(schema, /jsonb_build_object\\('old'|jsonb_build_object\\('new'/);
});

test('employee document storage is private and access-controlled', () => {
  assert.ok(storage.includes("'hr-employee-documents',\n  'hr-employee-documents',\n  false"));
  assert.match(storage, /public\\.hr_can_view_sensitive\\(\\)/);
  assert.match(storage, /hr_employee_documents d/);
  assert.match(page, /name="file"/);
  assert.match(page, /createSignedUrl\\([^,]+,60\\)/);
});
