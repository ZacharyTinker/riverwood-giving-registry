begin;
alter table registry.campaigns add column dropoff_instructions text not null default '' check(length(dropoff_instructions)<=4000);
create or replace function registry.public_data(campaign_slug text) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce((select jsonb_build_object('campaign',jsonb_build_object('id',c.id,'title',c.title,'description',c.description,'slug',c.slug,'gift_deadline',c.gift_deadline,'dropoff_instructions',c.dropoff_instructions),'families',coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'public_number',f.public_number,'public_bio',f.public_bio) order by f.public_number) from registry.families f where f.campaign_id=c.id and f.published),'[]'::jsonb),'recipients',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'family_id',r.family_id,'public_label',r.public_label,'age',case when r.dob is not null then extract(year from age(current_date,r.dob))::integer else r.age end,'age_group',r.age_group,'gender',r.gender,'public_bio',r.public_bio,'interests',r.interests,'public_sizes',r.public_sizes,'survey',jsonb_strip_nulls(jsonb_build_object('clothing_size',r.survey->>'clothing_size','shoe_size',r.survey->>'shoe_size','favorite_color',r.survey->>'favorite_color','interests',r.survey->>'interests','hobbies',r.survey->>'hobbies','favorite_characters',r.survey->>'favorite_characters','wish_1',r.survey->>'wish_1','wish_2',r.survey->>'wish_2','wish_3',r.survey->>'wish_3','anything_else',r.survey->>'anything_else')))) from registry.recipients r join registry.families f on f.id=r.family_id where f.campaign_id=c.id and f.published and r.published),'[]'::jsonb),'gifts',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'family_id',g.family_id,'recipient_id',g.recipient_id,'title',g.title,'description',g.description,'retailer',g.retailer,'product_url',g.product_url,'image_url',g.image_url,'estimated_price_cents',g.estimated_price_cents,'quantity',g.quantity,'priority',g.priority,'kind',g.kind,'substitutions',g.substitutions,'remaining',g.quantity-coalesce((select sum(i.quantity) from registry.claim_items i where i.gift_id=g.id and i.status<>'released'),0))) from registry.gifts g join registry.families f on f.id=g.family_id left join registry.recipients r on r.id=g.recipient_id where f.campaign_id=c.id and f.published and g.published and (g.recipient_id is null or r.published)),'[]'::jsonb)) from registry.campaigns c where c.slug=campaign_slug and c.status='published'),'null'::jsonb);
$$;



create function registry.save_dropoff(cid uuid,instructions text) returns void language plpgsql security definer set search_path='' as $$begin perform registry.require_admin();update registry.campaigns set dropoff_instructions=coalesce(instructions,'') where id=cid;end$$;
create or replace function public.registry_admin_save(kind text,payload jsonb) returns uuid language plpgsql security invoker set search_path='' as $$declare rid uuid;begin rid:=registry.admin_save(kind,payload);if kind='recipient' then if payload ? 'survey' then perform registry.save_survey(rid,payload->'survey');end if;if payload ? 'dob' then perform registry.save_dob(rid,nullif(payload->>'dob','')::date);end if;elsif kind='campaign' and payload ? 'dropoff_instructions' then perform registry.save_dropoff(rid,payload->>'dropoff_instructions');end if;return rid;end$$;
create function registry.donor_checkout(campaign_slug text,donor jsonb,items jsonb,secret text,custom_items jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare cid uuid;claimid uuid; existing uuid; entry jsonb; fid uuid; pid uuid; gid uuid; qty integer; hashed text;
begin
if secret is null or secret !~ '^[0-9a-f]{64}$' then raise exception 'Invalid checkout key';end if;
hashed:=encode(pg_catalog.sha256(convert_to(secret,'UTF8')),'hex');
perform pg_advisory_xact_lock(hashtextextended(hashed,0));
select id into existing from registry.claims where management_token_hash=hashed;
if existing is not null then return existing;end if;
if jsonb_typeof(items) is distinct from 'array' or jsonb_typeof(custom_items) is distinct from 'array' or jsonb_array_length(items)>200 or jsonb_array_length(custom_items)>20 or jsonb_array_length(items)+jsonb_array_length(custom_items)=0 then raise exception 'Invalid cart';end if;
select id into cid from registry.campaigns where slug=campaign_slug and status='published' and (gift_deadline is null or gift_deadline>now()) for share;
if cid is null then raise exception 'Campaign is not accepting claims';end if;
if jsonb_array_length(items)>0 then claimid:=registry.claim_cart(campaign_slug,donor,items);
else
if length(trim(coalesce(donor->>'name',''))) not between 1 and 150 or length(coalesce(donor->>'email','')) not between 3 and 254 or position('@' in coalesce(donor->>'email',''))=0 or length(coalesce(donor->>'phone',''))>40 then raise exception 'Valid donor details required';end if;
insert into registry.claims(campaign_id,donor_name,donor_email,donor_phone) values(cid,trim(donor->>'name'),trim(donor->>'email'),donor->>'phone') returning id into claimid;
end if;
update registry.claims set management_token_hash=hashed where id=claimid;
for entry in select value from jsonb_array_elements(custom_items) loop
fid:=(entry->>'family_id')::uuid;pid:=nullif(entry->>'recipient_id','')::uuid;qty:=(entry->>'quantity')::integer;
if qty is null or qty not between 1 and 20 or length(trim(coalesce(entry->>'title',''))) not between 1 and 150 then raise exception 'Invalid custom gift';end if;
if not exists(select 1 from registry.families f where f.id=fid and f.campaign_id=cid and f.published) or (pid is not null and not exists(select 1 from registry.recipients r where r.id=pid and r.family_id=fid and r.published)) then raise exception 'Recipient unavailable';end if;
insert into registry.gifts(family_id,recipient_id,title,quantity,kind,published,description) values(fid,pid,trim(entry->>'title'),qty,'open',false,'Donor-proposed custom gift') returning id into gid;
insert into registry.claim_items(claim_id,gift_id,quantity) values(claimid,gid,qty);
end loop;
return claimid;
end$$;
create function registry.donor_data(secret text) returns jsonb language plpgsql security definer set search_path='' as $$declare cid uuid;begin
if secret is null or secret !~ '^[0-9a-f]{64}$' then return null;end if;
select id into cid from registry.claims where management_token_hash=encode(pg_catalog.sha256(convert_to(secret,'UTF8')),'hex');
if cid is null then return null;end if;
return (select jsonb_build_object('reference',cl.id,'campaign',c.title,'slug',c.slug,'dropoff_instructions',c.dropoff_instructions,'items',coalesce((select jsonb_agg(jsonb_build_object('id',i.id,'title',g.title,'quantity',i.quantity,'status',i.status,'family','Family '||f.public_number,'recipient',r.public_label,'product_url',g.product_url,'custom',g.kind='open' and not g.published)) from registry.claim_items i join registry.gifts g on g.id=i.gift_id join registry.families f on f.id=g.family_id left join registry.recipients r on r.id=g.recipient_id where i.claim_id=cl.id),'[]'::jsonb)) from registry.claims cl join registry.campaigns c on c.id=cl.campaign_id where cl.id=cid);
end$$;
create function registry.donor_release(secret text,item_id uuid) returns boolean language plpgsql security definer set search_path='' as $$declare cid uuid;begin
if secret is null or secret !~ '^[0-9a-f]{64}$' then return false;end if;
select id into cid from registry.claims where management_token_hash=encode(pg_catalog.sha256(convert_to(secret,'UTF8')),'hex');
if cid is null then return false;end if;
update registry.claim_items set status='released' where id=item_id and claim_id=cid and status='claimed';return found;
end$$;
create function public.registry_donor_checkout(campaign_slug text,donor jsonb,items jsonb,secret text,custom_items jsonb) returns uuid language sql security invoker set search_path='' as $$select registry.donor_checkout(campaign_slug,donor,items,secret,custom_items)$$;
create function public.registry_donor_data(secret text) returns jsonb language sql security invoker set search_path='' as $$select registry.donor_data(secret)$$;
create function public.registry_donor_release(secret text,item_id uuid) returns boolean language sql security invoker set search_path='' as $$select registry.donor_release(secret,item_id)$$;
revoke all on function registry.save_dropoff(uuid,text),registry.donor_checkout(text,jsonb,jsonb,text,jsonb),registry.donor_data(text),registry.donor_release(text,uuid),public.registry_donor_checkout(text,jsonb,jsonb,text,jsonb),public.registry_donor_data(text),public.registry_donor_release(text,uuid) from public,anon,authenticated;
grant execute on function registry.save_dropoff(uuid,text) to authenticated;
grant execute on function registry.donor_checkout(text,jsonb,jsonb,text,jsonb),registry.donor_data(text),registry.donor_release(text,uuid),public.registry_donor_checkout(text,jsonb,jsonb,text,jsonb),public.registry_donor_data(text),public.registry_donor_release(text,uuid) to anon,authenticated;
commit;