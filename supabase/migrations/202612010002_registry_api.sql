begin;
-- Private implementation functions. Public wrappers are invoker-only.
create function registry.admin_data() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from registry.staff where user_id=auth.uid() and role='admin') then raise exception 'Administrator access required' using errcode='42501'; end if;
 return jsonb_build_object('campaigns',coalesce((select jsonb_agg(to_jsonb(c) order by created_at desc) from registry.campaigns c),'[]'::jsonb),'families',coalesce((select jsonb_agg(to_jsonb(f) order by public_number) from registry.families f),'[]'::jsonb),'recipients',coalesce((select jsonb_agg(to_jsonb(r) order by public_label) from registry.recipients r),'[]'::jsonb),'gifts',coalesce((select jsonb_agg(to_jsonb(g) order by title) from registry.gifts g),'[]'::jsonb),'claims',coalesce((select jsonb_agg(to_jsonb(c)-'management_token_hash') from registry.claims c),'[]'::jsonb),'claim_items',coalesce((select jsonb_agg(to_jsonb(i)) from registry.claim_items i),'[]'::jsonb));
end $$;
create function registry.admin_save(kind text, payload jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare rid uuid:=coalesce(nullif(payload->>'id','')::uuid,gen_random_uuid()); fid uuid;
begin
 if not exists(select 1 from registry.staff where user_id=auth.uid() and role='admin') then raise exception 'Administrator access required' using errcode='42501'; end if;
 case kind
 when 'campaign' then
 insert into registry.campaigns(id,slug,title,description,status,gift_deadline) values(rid,payload->>'slug',payload->>'title',coalesce(payload->>'description',''),coalesce(payload->>'status','draft'),nullif(payload->>'gift_deadline','')::timestamptz)
 on conflict(id) do update set slug=excluded.slug,title=excluded.title,description=excluded.description,status=excluded.status,gift_deadline=excluded.gift_deadline;
 when 'family' then
 perform pg_advisory_xact_lock(hashtextextended(payload->>'campaign_id',0));
 insert into registry.families(id,campaign_id,public_number,private_name,private_contact,private_notes,public_bio,published)
 values(rid,(payload->>'campaign_id')::uuid,coalesce(nullif(payload->>'public_number','')::integer,(select coalesce(max(public_number),0)+1 from registry.families where campaign_id=(payload->>'campaign_id')::uuid)),payload->>'private_name',payload->>'private_contact',payload->>'private_notes',coalesce(payload->>'public_bio',''),coalesce((payload->>'published')::boolean,false))
 on conflict(id) do update set private_name=excluded.private_name,private_contact=excluded.private_contact,private_notes=excluded.private_notes,public_bio=excluded.public_bio,published=excluded.published;
 when 'recipient' then
 fid:=(payload->>'family_id')::uuid;
 perform pg_advisory_xact_lock(hashtextextended(fid::text,0));
 insert into registry.recipients(id,family_id,public_label,private_name,age,age_group,gender,public_bio,interests,public_sizes,private_notes,published)
 values(rid,fid,coalesce(nullif(payload->>'public_label',''),case when payload->>'age_group'='child' then 'Child ' else 'Adult ' end||(select count(*)+1 from registry.recipients where family_id=fid and age_group=payload->>'age_group')),payload->>'private_name',nullif(payload->>'age','')::integer,payload->>'age_group',nullif(payload->>'gender',''),coalesce(payload->>'public_bio',''),array(select trim(v) from unnest(string_to_array(coalesce(payload->>'interests',''),',')) v where trim(v)<>''),payload->>'public_sizes',payload->>'private_notes',coalesce((payload->>'published')::boolean,false))
 on conflict(id) do update set private_name=excluded.private_name,public_label=excluded.public_label,age=excluded.age,age_group=excluded.age_group,gender=excluded.gender,public_bio=excluded.public_bio,interests=excluded.interests,public_sizes=excluded.public_sizes,private_notes=excluded.private_notes,published=excluded.published;
 when 'gift' then
 insert into registry.gifts(id,family_id,recipient_id,title,description,retailer,product_url,image_url,estimated_price_cents,quantity,priority,kind,substitutions,published)
 values(rid,(payload->>'family_id')::uuid,nullif(payload->>'recipient_id','')::uuid,payload->>'title',coalesce(payload->>'description',''),payload->>'retailer',payload->>'product_url',payload->>'image_url',nullif(payload->>'estimated_price_cents','')::integer,coalesce((payload->>'quantity')::integer,1),coalesce(payload->>'priority','normal'),coalesce(payload->>'kind','product'),payload->>'substitutions',coalesce((payload->>'published')::boolean,false))
 on conflict(id) do update set recipient_id=excluded.recipient_id,title=excluded.title,description=excluded.description,retailer=excluded.retailer,product_url=excluded.product_url,image_url=excluded.image_url,estimated_price_cents=excluded.estimated_price_cents,quantity=excluded.quantity,priority=excluded.priority,kind=excluded.kind,substitutions=excluded.substitutions,published=excluded.published;
 else raise exception 'Unknown record type'; end case;
 return rid;
end $$;
create function registry.public_data(campaign_slug text) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce((select jsonb_build_object('campaign',jsonb_build_object('id',c.id,'title',c.title,'description',c.description,'slug',c.slug,'gift_deadline',c.gift_deadline),'families',coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'public_number',f.public_number,'public_bio',f.public_bio) order by f.public_number) from registry.families f where f.campaign_id=c.id and f.published),'[]'::jsonb),'recipients',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'family_id',r.family_id,'public_label',r.public_label,'age',r.age,'age_group',r.age_group,'gender',r.gender,'public_bio',r.public_bio,'interests',r.interests,'public_sizes',r.public_sizes)) from registry.recipients r join registry.families f on f.id=r.family_id where f.campaign_id=c.id and f.published and r.published),'[]'::jsonb),'gifts',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'family_id',g.family_id,'recipient_id',g.recipient_id,'title',g.title,'description',g.description,'retailer',g.retailer,'product_url',g.product_url,'image_url',g.image_url,'estimated_price_cents',g.estimated_price_cents,'quantity',g.quantity,'priority',g.priority,'kind',g.kind,'substitutions',g.substitutions,'remaining',g.quantity-coalesce((select sum(i.quantity) from registry.claim_items i where i.gift_id=g.id and i.status<>'released'),0))) from registry.gifts g join registry.families f on f.id=g.family_id left join registry.recipients r on r.id=g.recipient_id where f.campaign_id=c.id and f.published and g.published and (g.recipient_id is null or r.published)),'[]'::jsonb)) from registry.campaigns c where c.slug=campaign_slug and c.status='published'),'null'::jsonb);
$$;
-- One transaction per cart; all gift rows locked in deterministic order.
create function registry.claim_cart(campaign_slug text, donor jsonb, items jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare cid uuid; claimid uuid; item record; n integer;
begin
 if length(trim(coalesce(donor->>'name',''))) not between 1 and 150 or length(coalesce(donor->>'email','')) not between 3 and 254 or position('@' in donor->>'email')=0 or length(coalesce(donor->>'phone',''))>40 then raise exception 'Valid donor details required'; end if;
 if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) not between 1 and 200 then raise exception 'Invalid cart'; end if;
 select id into cid from registry.campaigns where slug=campaign_slug and status='published' and (gift_deadline is null or gift_deadline>now()) for share;
 if cid is null then raise exception 'Campaign is not accepting claims'; end if;
 insert into registry.claims(campaign_id,donor_name,donor_email,donor_phone) values(cid,trim(donor->>'name'),trim(donor->>'email'),donor->>'phone') returning id into claimid;
 for item in select (x->>'id')::uuid as gid,sum((x->>'quantity')::integer) as qty from jsonb_array_elements(items) x group by 1 order by 1 loop
 if item.qty is null or item.qty not between 1 and 1000 then raise exception 'Invalid quantity'; end if;
 select g.quantity into n from registry.gifts g join registry.families f on f.id=g.family_id left join registry.recipients r on r.id=g.recipient_id where g.id=item.gid and f.campaign_id=cid and f.published and g.published and (g.recipient_id is null or r.published) for update of g;
 if not found then raise exception 'Gift unavailable'; end if;
 insert into registry.claim_items(claim_id,gift_id,quantity) values(claimid,item.gid,item.qty);
 end loop;
 return claimid;
end $$;
create function public.registry_admin_data() returns jsonb language sql security invoker set search_path='' as $$ select registry.admin_data(); $$;
create function public.registry_admin_save(kind text,payload jsonb) returns uuid language sql security invoker set search_path='' as $$ select registry.admin_save(kind,payload); $$;
create function public.registry_public_data(campaign_slug text) returns jsonb language sql security invoker set search_path='' as $$ select registry.public_data(campaign_slug); $$;
create function public.registry_claim_cart(campaign_slug text,donor jsonb,items jsonb) returns uuid language sql security invoker set search_path='' as $$ select registry.claim_cart(campaign_slug,donor,items); $$;
revoke all on function registry.admin_data(),registry.admin_save(text,jsonb),registry.public_data(text),registry.claim_cart(text,jsonb,jsonb),public.registry_admin_data(),public.registry_admin_save(text,jsonb),public.registry_public_data(text),public.registry_claim_cart(text,jsonb,jsonb) from public,anon,authenticated;
grant usage on schema registry to anon,authenticated;
grant execute on function registry.admin_data(),registry.admin_save(text,jsonb),public.registry_admin_data(),public.registry_admin_save(text,jsonb) to authenticated;
grant execute on function registry.public_data(text),registry.claim_cart(text,jsonb,jsonb),public.registry_public_data(text),public.registry_claim_cart(text,jsonb,jsonb) to anon,authenticated;
insert into registry.campaigns(slug,title,description) values('christmas-2026','Christmas Night at Riverwood','Share the joy of Christmas with a family in our community.') on conflict(slug) do nothing;
commit;