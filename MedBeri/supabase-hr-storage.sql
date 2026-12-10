-- Private Supabase Storage for employee document scans.
-- Run after supabase-hr.sql. Upload flow: insert hr_employee_documents metadata
-- with storage_object_key first, then upload object to this exact key.
begin;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'hr-employee-documents',
  'hr-employee-documents',
  false,
  15728640,
  array['application/pdf','image/jpeg','image/png','image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists hr_storage_documents_read on storage.objects;
create policy hr_storage_documents_read
on storage.objects for select to authenticated
using (
  bucket_id = 'hr-employee-documents'
  and public.hr_can_view_sensitive()
  and exists (
    select 1
    from public.hr_employee_documents d
    where d.storage_object_key = name
      and split_part(name, '/', 1) = d.employee_id::text
  )
);

drop policy if exists hr_storage_documents_insert on storage.objects;
create policy hr_storage_documents_insert
on storage.objects for insert to authenticated
with check (
  bucket_id = 'hr-employee-documents'
  and public.hr_can_view_sensitive()
  and exists (
    select 1
    from public.hr_employee_documents d
    where d.storage_object_key = name
      and split_part(name, '/', 1) = d.employee_id::text
  )
);

commit;
