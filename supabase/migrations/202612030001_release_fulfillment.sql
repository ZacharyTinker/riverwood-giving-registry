begin;
-- Protected checkout deliberately fails closed until the server credentials are configured.
revoke execute on function public.registry_claim_cart(text,jsonb,jsonb),registry.claim_cart(text,jsonb,jsonb),public.registry_donor_checkout(text,jsonb,jsonb,text,jsonb),registry.donor_checkout(text,jsonb,jsonb,text,jsonb) from public,anon,authenticated;
grant usage on schema registry to service_role;
grant execute on function public.registry_donor_checkout(text,jsonb,jsonb,text,jsonb),registry.donor_checkout(text,jsonb,jsonb,text,jsonb) to service_role;
alter table registry.gifts add column if not exists supplemental boolean not null default false;
update registry.gifts set supplemental=true where kind='open' and not published and description='Donor-proposed custom gift';
create function registry.mark_supplemental() returns trigger language plpgsql set search_path='' as $$begin if new.kind='open' and not new.published and new.description='Donor-proposed custom gift' then new.supplemental:=true;end if;if new.supplemental and new.published then raise exception 'Supplemental commitments cannot become public requests';end if;return new;end$$;
create trigger mark_supplemental before insert or update on registry.gifts for each row execute function registry.mark_supplemental();
revoke all on function registry.mark_supplemental() from public,anon,authenticated;
create table registry.fulfillment_history(id uuid primary key default gen_random_uuid(),item_id uuid not null references registry.claim_items(id),actor uuid,previous_status text not null,next_status text not null,quantity integer not null check(quantity>0),created_at timestamptz not null default now());
alter table registry.fulfillment_history enable row level security;
revoke all on registry.fulfillment_history from public,anon,authenticated;
create function registry.advance_item(item_id uuid,new_status text,units integer,replacement text) returns uuid language plpgsql security definer set search_path='' as $$
declare old_item registry.claim_items%rowtype; result_id uuid;
begin
perform registry.require_admin();
-- Lock gift first to match the allocation lock order.
perform 1 from registry.gifts where id=(select gift_id from registry.claim_items where id=item_id) for update;
select * into old_item from registry.claim_items where id=item_id for update;
if not found then raise exception 'Commitment not found';end if;
if units is null or units<1 or units>old_item.quantity then raise exception 'Invalid quantity';end if;
if not ((old_item.status='claimed' and new_status in ('purchased','received','released')) or (old_item.status='purchased' and new_status in ('received','released')) or (old_item.status='received' and new_status='prepared') or (old_item.status='prepared' and new_status='distributed')) then raise exception 'Invalid fulfillment transition';end if;
if length(coalesce(replacement,''))>250 then raise exception 'Replacement title too long';end if;
if units=old_item.quantity then update registry.claim_items set status=new_status,actual_title=coalesce(nullif(trim(replacement),''),old_item.actual_title) where id=item_id returning id into result_id;
else
update registry.claim_items set quantity=old_item.quantity-units where id=item_id;
insert into registry.claim_items(claim_id,gift_id,quantity,status,actual_title) values(old_item.claim_id,old_item.gift_id,units,new_status,coalesce(nullif(trim(replacement),''),old_item.actual_title)) returning id into result_id;
end if;
insert into registry.fulfillment_history(item_id,actor,previous_status,next_status,quantity) values(result_id,auth.uid(),old_item.status,new_status,units);
return result_id;
end$$;
create function public.registry_advance_item(item_id uuid,new_status text,units integer,replacement text) returns uuid language sql security invoker set search_path='' as $$select registry.advance_item(item_id,new_status,units,replacement)$$;
revoke all on function registry.advance_item(uuid,text,integer,text),public.registry_advance_item(uuid,text,integer,text) from public,anon,authenticated;
grant execute on function registry.advance_item(uuid,text,integer,text),public.registry_advance_item(uuid,text,integer,text) to authenticated;
-- Disable the legacy path, which allowed status reversals.
revoke execute on function public.registry_fulfill(uuid,text,text),registry.fulfill(uuid,text,text) from public,anon,authenticated;
create function registry.audit_donor_release() returns trigger language plpgsql set search_path='' as $$begin if old.status='claimed' and new.status='released' and auth.uid() is null then insert into registry.fulfillment_history(item_id,actor,previous_status,next_status,quantity) values(new.id,null,old.status,new.status,new.quantity);end if;return new;end$$;
create trigger audit_donor_release after update of status on registry.claim_items for each row execute function registry.audit_donor_release();
revoke all on function registry.audit_donor_release() from public,anon,authenticated;
create or replace function registry.donor_release(secret text,item_id uuid) returns boolean language plpgsql security definer set search_path='' as $$declare cid uuid;gid uuid;begin
if secret is null or secret !~ '^[0-9a-f]{64} return false;end if;
select id into cid from registry.claims where management_token_hash=encode(pg_catalog.sha256(convert_to(secret,'UTF8')),'hex');
if cid is null then return false;end if;
select gift_id into gid from registry.claim_items where id=item_id and claim_id=cid and status='claimed';
if gid is null then return false;end if;
perform 1 from registry.gifts where id=gid for update;
update registry.claim_items set status='released' where id=item_id and claim_id=cid and status='claimed';return found;
end$$;
commit;
 then return false;end if;
select id into cid from registry.claims where management_token_hash=encode(pg_catalog.sha256(convert_to(secret,'UTF8')),'hex');
if cid is null then return false;end if;
select gift_id into gid from registry.claim_items where id=item_id and claim_id=cid and status='claimed';
if gid is null then return false;end if;
perform 1 from registry.gifts where id=gid for update;
update registry.claim_items set status='released' where id=item_id and claim_id=cid and status='claimed';return found;
end$$;
commit;
