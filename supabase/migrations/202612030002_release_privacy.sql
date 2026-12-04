begin;
create or replace function registry.public_data(campaign_slug text) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce((select jsonb_build_object('campaign',jsonb_build_object('id',c.id,'title',c.title,'description',c.description,'slug',c.slug,'gift_deadline',c.gift_deadline,'dropoff_instructions',c.dropoff_instructions),'families',coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'public_number',f.public_number,'public_bio',f.public_bio) order by f.public_number) from registry.families f where f.campaign_id=c.id and f.published),'[]'::jsonb),'recipients',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'family_id',r.family_id,'public_label',r.public_label,'age',case when r.dob is not null then extract(year from age(current_date,r.dob))::integer else r.age end,'age_group',case when r.dob is not null then case when extract(year from age(current_date,r.dob))<18 then 'child' else 'adult' end else r.age_group end,'gender',r.gender,'public_bio',r.public_bio,'interests',r.interests,'public_sizes',r.public_sizes,'survey',jsonb_strip_nulls(jsonb_build_object('clothing_size',r.survey->>'clothing_size','shoe_size',r.survey->>'shoe_size','favorite_color',r.survey->>'favorite_color','interests',r.survey->>'interests','hobbies',r.survey->>'hobbies','favorite_characters',r.survey->>'favorite_characters','wish_1',r.survey->>'wish_1','wish_2',r.survey->>'wish_2','wish_3',r.survey->>'wish_3','anything_else',r.survey->>'anything_else')))) from registry.recipients r join registry.families f on f.id=r.family_id where f.campaign_id=c.id and f.published and r.published),'[]'::jsonb),'gifts',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'family_id',g.family_id,'recipient_id',g.recipient_id,'title',g.title,'description',g.description,'retailer',g.retailer,'product_url',g.product_url,'image_url',g.image_url,'estimated_price_cents',g.estimated_price_cents,'quantity',g.quantity,'priority',g.priority,'kind',g.kind,'substitutions',g.substitutions,'remaining',g.quantity-coalesce((select sum(i.quantity) from registry.claim_items i where i.gift_id=g.id and i.status<>'released'),0))) from registry.gifts g join registry.families f on f.id=g.family_id left join registry.recipients r on r.id=g.recipient_id where f.campaign_id=c.id and f.published and g.published and not g.supplemental and (g.recipient_id is null or r.published)),'[]'::jsonb)) from registry.campaigns c where (c.slug=campaign_slug or c.id::text=campaign_slug) and c.status='published'),'null'::jsonb);
$$;




-- Public identifiers used in printed materials must remain resolvable.
create function registry.freeze_campaign_slug() returns trigger language plpgsql set search_path='' as $$begin if old.slug is distinct from new.slug and (old.status<>'draft' or exists(select 1 from registry.families where campaign_id=old.id and published)) then raise exception 'Published campaign links cannot be renamed';end if;return new;end$$;
create trigger freeze_campaign_slug before update of slug on registry.campaigns for each row execute function registry.freeze_campaign_slug();
revoke all on function registry.freeze_campaign_slug() from public,anon,authenticated;
create function registry.admin_check() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from registry.staff where user_id=auth.uid() and role='admin')$$;
create function public.registry_admin_check() returns boolean language sql stable security invoker set search_path='' as $$select registry.admin_check()$$;
revoke all on function registry.admin_check(),public.registry_admin_check() from public,anon,authenticated;
grant execute on function registry.admin_check(),public.registry_admin_check() to authenticated;
-- Record only metadata; never copy private names, dates, donor contacts or raw payloads into audit history.
create table registry.record_history(id uuid primary key default gen_random_uuid(),actor uuid,record_type text not null,record_id uuid not null,operation text not null,occurred_at timestamptz not null default now());
alter table registry.record_history enable row level security;
revoke all on registry.record_history from public,anon,authenticated;
create function registry.record_change() returns trigger language plpgsql set search_path='' as $$begin insert into registry.record_history(actor,record_type,record_id,operation) values(auth.uid(),tg_table_name,case when tg_op='DELETE' then old.id else new.id end,tg_op);return null;end$$;
revoke all on function registry.record_change() from public,anon,authenticated;
create trigger history_campaign after insert or update or delete on registry.campaigns for each row execute function registry.record_change();
create trigger history_family after insert or update or delete on registry.families for each row execute function registry.record_change();
create trigger history_recipient after insert or update or delete on registry.recipients for each row execute function registry.record_change();
create trigger history_gift after insert or update or delete on registry.gifts for each row execute function registry.record_change();
-- Validate public text on publication. Heuristic only; staff must also review.
create function registry.public_text_guard() returns trigger language plpgsql set search_path='' as $$
declare candidate text;
begin
if not new.published then return new;end if;
if tg_table_name='families' then candidate:=new.public_bio;
elsif tg_table_name='recipients' then candidate:=concat_ws(' ',new.public_label,new.public_bio,new.public_sizes,array_to_string(new.interests,' '),(select string_agg(value,' ') from jsonb_each_text(new.survey) where key in ('clothing_size','shoe_size','favorite_color','interests','hobbies','favorite_characters','wish_1','wish_2','wish_3','anything_else')));
else candidate:=concat_ws(' ',new.title,new.description,new.substitutions,new.retailer);end if;
if candidate ~* '[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}' or candidate ~ '(^|[^0-9])([+]?1[ .-]?)?\(?[0-9]{3}\)?[ .-][0-9]{3}[ .-][0-9]{4}([^0-9]|$)' then raise exception 'Public text appears to contain contact information; remove it before publishing';end if;
return new;end$$;
revoke all on function registry.public_text_guard() from public,anon,authenticated;
create trigger family_public_text before insert or update on registry.families for each row execute function registry.public_text_guard();
create trigger recipient_public_text before insert or update on registry.recipients for each row execute function registry.public_text_guard();
create trigger gift_public_text before insert or update on registry.gifts for each row execute function registry.public_text_guard();
-- Keep the short print biography separate from the public narrative.
alter table registry.families add column ornament_bio text not null default '' check(length(ornament_bio)<=350);
alter table registry.recipients add column ornament_bio text not null default '' check(length(ornament_bio)<=350);
create function registry.save_ornament_bio(kind text,rid uuid,body text) returns void language plpgsql security definer set search_path='' as $$begin
perform registry.require_admin();
if length(coalesce(body,''))>350 then raise exception 'Ornament biography is too long';end if;
if coalesce(body,'') ~* '[A-Z0-9._%+-]+@[A-Z0-9.-]+[.][A-Z]{2,}' or coalesce(body,'') ~ '(^|[^0-9])([+]?1[ .-]?)?[(]?[0-9]{3}[)]?[ .-][0-9]{3}[ .-][0-9]{4}([^0-9]|$)' then raise exception 'Remove contact information from the ornament biography';end if;
if kind='family' then update registry.families set ornament_bio=coalesce(body,'') where id=rid;
elsif kind='recipient' then update registry.recipients set ornament_bio=coalesce(body,'') where id=rid;
else raise exception 'Invalid biography type';end if;end$$;
revoke all on function registry.save_ornament_bio(text,uuid,text) from public,anon,authenticated;
grant execute on function registry.save_ornament_bio(text,uuid,text) to authenticated;
create or replace function public.registry_admin_save(kind text,payload jsonb) returns uuid language plpgsql security invoker set search_path='' as $$declare rid uuid;begin rid:=registry.admin_save(kind,payload);if kind='recipient' then if payload ? 'survey' then perform registry.save_survey(rid,payload->'survey');end if;if payload ? 'dob' then perform registry.save_dob(rid,nullif(payload->>'dob','')::date);end if;elsif kind='campaign' and payload ? 'dropoff_instructions' then perform registry.save_dropoff(rid,payload->>'dropoff_instructions');end if;if kind in ('family','recipient') and payload ? 'ornament_bio' then perform registry.save_ornament_bio(kind,rid,payload->>'ornament_bio');end if;return rid;end$$;
commit;