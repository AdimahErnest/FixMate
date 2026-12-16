insert into storage.buckets (
  id,
  name,
  public,
  file_size_limit,
  allowed_mime_types
)
values (
  'profile-images',
  'profile-images',
  true,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Public can view profile images"
  on storage.objects;
create policy "Public can view profile images"
  on storage.objects
  for select
  to public
  using (bucket_id = 'profile-images');

drop policy if exists "Users can upload their profile image"
  on storage.objects;
create policy "Users can upload their profile image"
  on storage.objects
  for insert
  to authenticated
  with check (
    bucket_id = 'profile-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "Users can update their profile image"
  on storage.objects;
create policy "Users can update their profile image"
  on storage.objects
  for update
  to authenticated
  using (
    bucket_id = 'profile-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'profile-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "Users can delete their profile image"
  on storage.objects;
create policy "Users can delete their profile image"
  on storage.objects
  for delete
  to authenticated
  using (
    bucket_id = 'profile-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create or replace function public.get_public_business_profile_images(
  p_provider_ids uuid[],
  p_role text
)
returns table (provider_id uuid, profile_image_url text)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.profile_image_url
  from public.profiles p
  where p.id = any(coalesce(p_provider_ids, '{}'::uuid[]))
    and p.role = p_role
    and p.role in ('Technician', 'Supplier')
    and p.profile_image_url is not null
    and exists (
      select 1
      from public.active_business_profiles active
      where active.provider_id = p.id
        and active.role = p.role
    );
$$;

revoke all on function public.get_public_business_profile_images(uuid[], text)
  from public, anon, authenticated;
grant execute on function public.get_public_business_profile_images(uuid[], text)
  to anon, authenticated;
