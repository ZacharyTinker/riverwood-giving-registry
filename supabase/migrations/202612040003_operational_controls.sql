begin;
alter table registry.fulfillment_history add column if not exists reason text;
create function registry.correct_item(item_id uuid,expected_status text,reason_text text) returns void language plpgsql security definer set search_path='' as $$
declare i registry.claim_items%rowtype; target text;
begin
perform registry.require_admin();
if length(trim(coalesce(reason_text,''))) not between 5 and 500 then raise exception 'Enter a correction reason (5–500 characters)';end if;
perform 1 from registry.gifts where id=(select gift_id from registry.claim_items where id=item_id) for update;
select * into i from registry.claim_items where id=item_id for update;
if not found or i.status is distinct from expected_status then raise exception 'Commitment changed; refresh first';end if;
target:=case i.status when 'distributed' then 'prepared' when 'prepared' then 'received' when 'received' then 'purchased' when 'purchased' then 'claimed' else null end;
if target is null then raise exception 'This status cannot be corrected';end if;
update registry.claim_items set status=target where id=item_id;
insert into registry.fulfillment_history(item_id,actor,previous_status,next_status,quantity,reason) values(item_id,auth.uid(),i.status,target,i.quantity,trim(reason_text));
end$$;
create function public.registry_correct_item(item_id uuid,expected_status text,reason_text text) returns void language sql security invoker set search_path='' as $$select registry.correct_item(item_id,expected_status,reason_text)$$;
create function registry.bulk_publication(target_campaign uuid,record_kind text,record_ids uuid[],visible boolean,reviewed boolean) returns integer language plpgsql security definer set search_path='' as $$
declare n integer; expected integer;
begin
perform registry.require_admin();
expected:=cardinality(record_ids);
if expected is null or expected not between 1 and 250 or visible is null or (visible and reviewed is distinct from true) then raise exception 'Select 1–250 records and confirm publication review';end if;
if not exists(select 1 from registry.campaigns where id=target_campaign and status<>'archived') then raise exception 'Campaign unavailable';end if;
if record_kind='family' then update registry.families set published=visible where campaign_id=target_campaign and id=any(record_ids);
elsif record_kind='recipient' then update registry.recipients r set published=visible where r.id=any(record_ids) and exists(select 1 from registry.families f where f.id=r.family_id and f.campaign_id=target_campaign);
elsif record_kind='gift' then update registry.gifts g set published=visible where g.id=any(record_ids) and not g.supplemental and exists(select 1 from registry.families f where f.id=g.family_id and f.campaign_id=target_campaign);
else raise exception 'Invalid record type';end if;
get diagnostics n=row_count;
if n<>expected then raise exception 'Some records are unavailable; refresh the list';end if;
return n;
end$$;
create function public.registry_bulk_publication(target_campaign uuid,record_kind text,record_ids uuid[],visible boolean,reviewed boolean) returns integer language sql security invoker set search_path='' as $$select registry.bulk_publication(target_campaign,record_kind,record_ids,visible,reviewed)$$;
create function registry.history_data(target_campaign uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin perform registry.require_admin();
return coalesce((select jsonb_agg(to_jsonb(h) order by h.created_at desc) from (select h.id,h.item_id,h.previous_status,h.next_status,h.quantity,h.created_at,h.reason,h.actor,g.title,f.public_number from registry.fulfillment_history h join registry.claim_items i on i.id=h.item_id join registry.gifts g on g.id=i.gift_id join registry.families f on f.id=g.family_id where f.campaign_id=target_campaign order by h.created_at desc limit 500) h),'[]'::jsonb);
end$$;
create function public.registry_history_data(target_campaign uuid) returns jsonb language sql security invoker set search_path='' as $$select registry.history_data(target_campaign)$$;
revoke all on function registry.correct_item(uuid,text,text),public.registry_correct_item(uuid,text,text),registry.bulk_publication(uuid,text,uuid[],boolean,boolean),public.registry_bulk_publication(uuid,text,uuid[],boolean,boolean),registry.history_data(uuid),public.registry_history_data(uuid) from public,anon,authenticated;
grant execute on function registry.correct_item(uuid,text,text),public.registry_correct_item(uuid,text,text),registry.bulk_publication(uuid,text,uuid[],boolean,boolean),public.registry_bulk_publication(uuid,text,uuid[],boolean,boolean),registry.history_data(uuid),public.registry_history_data(uuid) to authenticated;
commit;
