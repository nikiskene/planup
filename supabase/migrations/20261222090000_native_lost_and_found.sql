-- Apply manually. Atomic recovery avoids duplicate copies after an uncertain network response.
begin;
alter table public.offline_lost_and_found add column if not exists recovered_entity_id uuid;
create or replace function public.wrxs_resolve_offline_conflict(p_workspace uuid,p_conflict uuid,p_recover boolean)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  item public.offline_lost_and_found%rowtype;
  source jsonb;
  payload jsonb;
  copy_id uuid;
  category uuid;
  linked_task uuid;
  chosen_priority text;
  decision text := case when p_recover then 'kept_local' else 'kept_server' end;
begin
  if auth.uid() is null or not public.wrxs_can(p_workspace,'write') then raise exception 'workspace_write_required'; end if;
  select * into item from public.offline_lost_and_found where id=p_conflict and workspace_id=p_workspace for update;
  if not found then raise exception 'conflict_unavailable'; end if;
  if item.status <> 'unresolved' then
    if item.status=decision then return jsonb_build_object('status',item.status,'recovered_entity_id',item.recovered_entity_id); end if;
    raise exception 'conflict_resolved_elsewhere';
  end if;
  if p_recover then
    source := coalesce(item.local_record,item.base_record);
    if source is null or jsonb_typeof(source)<>'object' then raise exception 'no_local_snapshot'; end if;
    if source->>'category_id' ~* '^[a-f0-9-]{36}$' then
      select id into category from public.categories where id=(source->>'category_id')::uuid and workspace_id=p_workspace;
    end if;
    copy_id := gen_random_uuid();
    if item.entity_table='tasks' then
      if not public.wrxs_can(p_workspace,'create_tasks') then raise exception 'task_creation_required'; end if;
      if coalesce(btrim(source->>'title'),'')='' then raise exception 'snapshot_missing_title'; end if;
      chosen_priority := case when source->>'priority' in ('P0','P1','P2') then source->>'priority' else 'P2' end;
      if chosen_priority='P0' and not exists(select 1 from public.workspace_members where workspace_id=p_workspace and user_id=auth.uid() and can_set_priority_p0) then chosen_priority:='P1'; end if;
      payload := jsonb_build_object('id',copy_id,'workspace_id',p_workspace,'created_by',auth.uid(),
        'title',source->>'title','description',source->>'description','next_step',source->>'next_step',
        'status',case when source->>'status' in('inbox','next','waiting','scheduled','done') then source->>'status' else 'inbox' end,
        'priority',chosen_priority,'due_at',source->>'due_at','waiting_for',source->>'waiting_for',
        'energy_level',case when source->>'energy_level' in('low','medium','high') then source->>'energy_level' else null end,
        'time_estimate_min',source->'time_estimate_min','category_id',category);
      insert into public.tasks(id,workspace_id,created_by,title,description,next_step,status,priority,due_at,waiting_for,energy_level,time_estimate_min,category_id)
        select t.id,t.workspace_id,t.created_by,t.title,t.description,t.next_step,t.status,t.priority,t.due_at,t.waiting_for,t.energy_level,t.time_estimate_min,t.category_id
        from jsonb_populate_record(null::public.tasks,payload) t;
    elsif item.entity_table='notes' then
      if coalesce(btrim(source->>'body'),'')='' then raise exception 'snapshot_missing_body'; end if;
      if source->>'task_id' ~* '^[a-f0-9-]{36}$' then
        select id into linked_task from public.tasks where id=(source->>'task_id')::uuid and workspace_id=p_workspace;
      end if;
      insert into public.notes(id,workspace_id,created_by,headline,body,category_id,task_id)
        values(copy_id,p_workspace,auth.uid(),source->>'headline',source->>'body',category,linked_task);
    else raise exception 'unsupported_record_type';
    end if;
  end if;
  update public.offline_lost_and_found set status=decision,resolved_at=clock_timestamp(),resolved_by=auth.uid(),recovered_entity_id=copy_id
    where id=item.id and workspace_id=p_workspace;
  return jsonb_build_object('status',decision,'recovered_entity_id',copy_id);
end $$;
revoke all on function public.wrxs_resolve_offline_conflict(uuid,uuid,boolean) from public,anon;
grant execute on function public.wrxs_resolve_offline_conflict(uuid,uuid,boolean) to authenticated;
commit;
