begin;
alter table registry.recipients add column hidden_survey_fields text[] not null default '{}';
create function registry.visible_survey(survey_data jsonb,hidden_fields text[]) returns jsonb language sql immutable set search_path='' as $$
select coalesce(jsonb_object_agg(e.key,e.value),'{}'::jsonb) from jsonb_each_text(survey_data) e
where e.key=any(array['clothing_size','shoe_size','favorite_color','interests','hobbies','favorite_characters','wish_1','wish_2','wish_3','anything_else'])
and not(e.key=any(coalesce(hidden_fields,'{}'::text[]))) and e.value is not null
$$;
revoke all on function registry.visible_survey(jsonb,text[]) from public,anon,authenticated;
create or replace function registry.public_data(campaign_slug text) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce((select jsonb_build_object('campaign',jsonb_build_object('id',c.id,'title',c.title,'description',c.description,'slug',c.slug,'gift_deadline',c.gift_deadline,'dropoff_instructions',c.dropoff_instructions),'families',coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'public_number',f.public_number,'public_bio',f.public_bio) order by f.public_number) from registry.families f where f.campaign_id=c.id and f.published),'[]'::jsonb),'recipients',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'family_id',r.family_id,'public_label',r.public_label,'age',case when r.dob is not null then extract(year from age(current_date,r.dob))::integer else r.age end,'age_group',case when r.dob is not null then case when extract(year from age(current_date,r.dob))<18 then 'child' else 'adult' end else r.age_group end,'gender',r.gender,'public_bio',r.public_bio,'interests',case when r.survey='{}'::jsonb and cardinality(r.hidden_survey_fields)=0 then r.interests else '{}'::text[] end,'public_sizes',case when r.survey='{}'::jsonb and cardinality(r.hidden_survey_fields)=0 then r.public_sizes else null end,'survey',registry.visible_survey(r.survey,r.hidden_survey_fields))) from registry.recipients r join registry.families f on f.id=r.family_id where f.campaign_id=c.id and f.published and r.published),'[]'::jsonb),'gifts',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'family_id',g.family_id,'recipient_id',g.recipient_id,'title',g.title,'description',g.description,'retailer',g.retailer,'product_url',g.product_url,'image_url',g.image_url,'estimated_price_cents',g.estimated_price_cents,'quantity',g.quantity,'priority',g.priority,'kind',g.kind,'substitutions',g.substitutions,'remaining',g.quantity-coalesce((select sum(i.quantity) from registry.claim_items i where i.gift_id=g.id and i.status<>'released'),0))) from registry.gifts g join registry.families f on f.id=g.family_id left join registry.recipients r on r.id=g.recipient_id where f.campaign_id=c.id and f.published and g.published and not g.supplemental and (g.recipient_id is null or r.published)),'[]'::jsonb)) from registry.campaigns c where (c.slug=campaign_slug or c.id::text=campaign_slug) and c.status='published'),'null'::jsonb);
$$;
create or replace function registry.public_text_guard() returns trigger language plpgsql set search_path='' as $$
declare candidate text;
begin
if not new.published then return new;end if;
if tg_table_name='families' then candidate:=concat_ws(' ',new.public_bio,new.ornament_bio);
elsif tg_table_name='recipients' then candidate:=concat_ws(' ',new.public_label,new.public_bio,new.ornament_bio,case when new.survey='{}'::jsonb and cardinality(new.hidden_survey_fields)=0 then new.public_sizes end,case when new.survey='{}'::jsonb and cardinality(new.hidden_survey_fields)=0 then array_to_string(new.interests,' ') end,(select string_agg(value,' ') from jsonb_each_text(registry.visible_survey(new.survey,new.hidden_survey_fields))));
else candidate:=concat_ws(' ',new.title,new.description,new.substitutions,new.retailer);end if;
if candidate ~* '[A-Z0-9._%+-]+@[A-Z0-9.-]+[.][A-Z]{2,}' or candidate ~ '(^|[^0-9])([+]?1[ .-]?)?[(]?[0-9]{3}[)]?[ .-][0-9]{3}[ .-][0-9]{4}([^0-9]|$)' then raise exception 'Public text appears to contain contact information; remove it before publishing';end if;
return new;end$$;
create function registry.save_survey_visibility(rid uuid,hidden_fields jsonb) returns void language plpgsql security definer set search_path='' as $$
declare fields text[];
begin
perform registry.require_admin();
if jsonb_typeof(hidden_fields) is distinct from 'array' or jsonb_array_length(hidden_fields)>10 then raise exception 'Invalid survey visibility';end if;
select coalesce(array_agg(distinct value),'{}'::text[]) into fields from jsonb_array_elements_text(hidden_fields);
if exists(select 1 from unnest(fields) x where x is null or not(x=any(array['clothing_size','shoe_size','favorite_color','interests','hobbies','favorite_characters','wish_1','wish_2','wish_3','anything_else']))) then raise exception 'Invalid survey field';end if;
update registry.recipients set hidden_survey_fields=fields where id=rid;
if not found then raise exception 'Recipient not found';end if;
end$$;
create function registry.set_recipient_publication(rid uuid,visible boolean) returns void language plpgsql security definer set search_path='' as $$begin perform registry.require_admin();update registry.recipients set published=visible where id=rid;if not found then raise exception 'Recipient not found';end if;end$$;
revoke all on function registry.save_survey_visibility(uuid,jsonb),registry.set_recipient_publication(uuid,boolean) from public,anon,authenticated;
grant execute on function registry.save_survey_visibility(uuid,jsonb),registry.set_recipient_publication(uuid,boolean) to authenticated;
-- Save recipient changes atomically as a draft, then validate the final public projection.
create or replace function public.registry_admin_save(kind text,payload jsonb) returns uuid language plpgsql security invoker set search_path='' as $$
declare rid uuid;
begin
if kind='recipient' then
rid:=registry.admin_save(kind,payload||jsonb_build_object('published',false));
if payload ? 'hidden_survey_fields' then perform registry.save_survey_visibility(rid,payload->'hidden_survey_fields');end if;
if payload ? 'survey' then perform registry.save_survey(rid,payload->'survey');end if;
if payload ? 'dob' then perform registry.save_dob(rid,nullif(payload->>'dob','')::date);end if;
if payload ? 'ornament_bio' then perform registry.save_ornament_bio(kind,rid,payload->>'ornament_bio');end if;
if coalesce((payload->>'published')::boolean,false) then perform registry.set_recipient_publication(rid,true);end if;
else
rid:=registry.admin_save(kind,payload);
if kind='campaign' and payload ? 'dropoff_instructions' then perform registry.save_dropoff(rid,payload->>'dropoff_instructions');end if;
if kind='family' and payload ? 'ornament_bio' then perform registry.save_ornament_bio(kind,rid,payload->>'ornament_bio');end if;
end if;
return rid;end$$;
commit;
