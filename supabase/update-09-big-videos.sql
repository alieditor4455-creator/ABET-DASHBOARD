-- ABET Content OS update 9: files up to 500 MB, and small preview copies of videos for review. Keeps all data; safe to run again.
begin;
-- Videos up to 500 MB, plus a small preview copy the team watches during review (saves bandwidth).
-- The 500 MB limit also needs Supabase Pro and Storage → Settings → "Upload file size limit" ≥ 500 MB.
update storage.buckets set file_size_limit = 524288000 where id = 'content';

alter table public.assets add column if not exists preview_path text;
alter table public.assets add column if not exists preview_size_bytes bigint;

-- files[] items may carry "preview_path": a smaller copy uploaded for the same request.
create or replace function public.complete_video_job(p_job uuid, p_files jsonb, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare j public.production_jobs; it public.content_items; f jsonb; obj record; pv_name text; pv_size bigint; first_asset uuid; a uuid; n int := 0;
begin
  select * into j from public.production_jobs where id = p_job for update;
  if j.id is null or j.kind <> 'video' or j.status <> 'running' or j.claimed_by is distinct from auth.uid() then
    raise exception 'You haven’t claimed this request (or it already finished).';
  end if;
  if jsonb_typeof(p_files) <> 'array' or jsonb_array_length(p_files) = 0 then raise exception 'Send at least one uploaded file.'; end if;
  select * into it from public.content_items where id = j.item_id;
  for f in select * from jsonb_array_elements(p_files) loop
    if (f->>'path') not like 'jobs/' || j.id || '/%' then raise exception 'File % was not uploaded for this request.', f->>'path'; end if;
    select o.name, coalesce((o.metadata->>'size')::bigint, 0) as size into obj from storage.objects o where o.bucket_id = 'content' and o.name = f->>'path';
    if obj.name is null then raise exception 'File % is not in storage yet. Upload it first.', f->>'path'; end if;
    pv_name := null; pv_size := null;
    if coalesce(f->>'preview_path', '') <> '' then
      if (f->>'preview_path') not like 'jobs/' || j.id || '/%' then raise exception 'Preview % was not uploaded for this request.', f->>'preview_path'; end if;
      select o.name, coalesce((o.metadata->>'size')::bigint, 0) into pv_name, pv_size from storage.objects o where o.bucket_id = 'content' and o.name = f->>'preview_path';
      if pv_name is null then raise exception 'Preview % is not in storage yet. Upload it first.', f->>'preview_path'; end if;
    end if;
    insert into public.assets (item_id, name, kind, storage_path, size_bytes, preview_path, preview_size_bytes, created_by)
    values (j.item_id, left(coalesce(f->>'name', it.title), 200),
            case when f->>'kind' in ('Video', 'Graphic', 'PDF') then f->>'kind' else 'Video' end, obj.name, obj.size, pv_name, pv_size, auth.uid())
    on conflict (storage_path) do update set size_bytes = excluded.size_bytes, preview_path = excluded.preview_path, preview_size_bytes = excluded.preview_size_bytes
    returning id into a;
    first_asset := coalesce(first_asset, a); n := n + 1;
  end loop;
  update public.production_jobs
     set status = 'succeeded', progress = 100, stage = 'Ready for review', result_asset_id = first_asset,
         steps = steps || jsonb_build_array(jsonb_build_object('name', format('%s file%s saved to the Asset Library', n, case when n = 1 then '' else 's' end), 'status', 'done', 'at', now(), 'detail', p_note))
   where id = j.id;
  if it.status in ('draft', 'in_production') then update public.content_items set status = 'in_review' where id = it.id; end if;
  insert into public.activity (item_id, actor_id, via, message) values (it.id, auth.uid(), 'claude', format('made the %s for “%s”', coalesce(j.request->>'output', 'video'), it.title));
  return jsonb_build_object('ok', true, 'assets', n, 'item_id', it.id);
end $$;

commit;
