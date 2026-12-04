begin;
create table registry.import_refs(
 campaign_id uuid not null references registry.campaigns(id),
 source_name text not null,
 family_key text not null,
 member_key text not null default '',
 family_id uuid not null references registry.families(id),
 recipient_id uuid references registry.recipients(id),
 created_at timestamptz not null default now(),
 primary key(campaign_id,source_name,family_key,member_key),
 check((member_key='' and recipient_id is null) or (member_key<>'' and recipient_id is not null))
);
alter table registry.import_refs enable row level security;
revoke all on registry.import_refs from public,anon,authenticated;
create function registry.import_rows(target_campaign uuid,source_name text,records jsonb,create_wishes boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare row_data jsonb; fid uuid; rid uuid; fkey text; mkey text; source_key text:=lower(trim(source_name)); pname text; fname text; group_name text; label_text text; gender_text text; birth date; years integer; survey_data jsonb; wish text; slot text; n integer; created_families integer:=0; created_people integer:=0; skipped integer:=0; created_gifts integer:=0; idx integer:=0;
begin
perform registry.require_admin();
if source_key is null or length(source_key) not between 1 and 120 then raise exception 'Source name must contain 1–120 characters';end if;
if jsonb_typeof(records) is distinct from 'array' or jsonb_array_length(records) not between 1 and 250 or octet_length(records::text)>1000000 then raise exception 'Import must contain 1–250 rows and less than 1 MB of mapped data';end if;
if not exists(select 1 from registry.campaigns c where c.id=target_campaign and c.status<>'archived') then raise exception 'Choose a non-archived campaign';end if;
perform pg_advisory_xact_lock(hashtextextended(target_campaign::text,0));
for row_data in select value from jsonb_array_elements(records) loop
idx:=idx+1;
begin
fkey:=trim(coalesce(row_data->>'family_key',''));mkey:=trim(coalesce(row_data->>'member_key',''));fname:=trim(coalesce(row_data->>'family_name',''));pname:=trim(coalesce(row_data->>'recipient_name',''));
if length(fkey) not between 1 and 200 or length(mkey)>200 or length(fname)>200 or length(pname)>200 then raise exception 'Invalid household or member identifier/name';end if;
if pname<>'' and mkey='' then raise exception 'Recipient needs a stable member identifier';end if;
fid:=null;rid:=null;
select ir.family_id into fid from registry.import_refs ir where ir.campaign_id=target_campaign and ir.source_name=source_key and ir.family_key=fkey and ir.member_key='';
if nullif(row_data->>'existing_family_id','') is not null then
 if fid is not null and fid<>(row_data->>'existing_family_id')::uuid then raise exception 'Household key is already linked to another family';end if;
 fid:=(row_data->>'existing_family_id')::uuid;
 if not exists(select 1 from registry.families f where f.id=fid and f.campaign_id=target_campaign) then raise exception 'Existing family belongs to another campaign';end if;
end if;
if fid is null then
 if fname='' then raise exception 'Household name required for new family';end if;
 if exists(select 1 from registry.families f where f.campaign_id=target_campaign and lower(trim(f.private_name))=lower(fname)) then raise exception 'Possible existing household: select the existing family explicitly';end if;
 fid:=registry.admin_save('family',jsonb_build_object('campaign_id',target_campaign,'private_name',fname,'private_contact',left(coalesce(row_data->>'family_contact',''),1000),'private_notes',left(coalesce(row_data->>'family_notes',''),4000),'published',false));
 created_families:=created_families+1;
end if;
insert into registry.import_refs(campaign_id,source_name,family_key,member_key,family_id) values(target_campaign,source_key,fkey,'',fid) on conflict do nothing;
if pname='' then continue;end if;
select ir.recipient_id into rid from registry.import_refs ir where ir.campaign_id=target_campaign and ir.source_name=source_key and ir.family_key=fkey and ir.member_key=mkey;
if rid is not null then skipped:=skipped+1;continue;end if;
if nullif(row_data->>'existing_recipient_id','') is not null then
 rid:=(row_data->>'existing_recipient_id')::uuid;
 if not exists(select 1 from registry.recipients r where r.id=rid and r.family_id=fid) then raise exception 'Existing recipient belongs to another family';end if;
 insert into registry.import_refs(campaign_id,source_name,family_key,member_key,family_id,recipient_id) values(target_campaign,source_key,fkey,mkey,fid,rid);
 skipped:=skipped+1;continue;
end if;
if exists(select 1 from registry.recipients r where r.family_id=fid and lower(trim(r.private_name))=lower(pname)) then raise exception 'Possible existing recipient: select the existing recipient explicitly';end if;
birth:=nullif(row_data->>'dob','')::date;years:=null;
if birth is not null then
 years:=extract(year from age(current_date,birth))::integer;
 if birth>current_date or years>120 then raise exception 'Date of birth out of range';end if;
elsif nullif(row_data->>'age','') is not null then
 years:=(row_data->>'age')::integer;
 if years<0 or years>120 then raise exception 'Age out of range';end if;
end if;
group_name:=case when years is not null then case when years<18 then 'child' else 'adult' end else lower(trim(coalesce(row_data->>'age_group',''))) end;
if group_name not in ('child','adult') then raise exception 'Provide date of birth, age or age group';end if;
gender_text:=lower(trim(coalesce(row_data->>'gender','')));
gender_text:=case when gender_text in ('male','m','boy','man') then case when group_name='child' then 'boy' else 'man' end when gender_text in ('female','f','girl','woman') then case when group_name='child' then 'girl' else 'woman' end when gender_text='' then '' else 'other' end;
n:=1;
loop label_text:=initcap(group_name)||' '||n;exit when not exists(select 1 from registry.recipients r where r.family_id=fid and r.public_label=label_text);n:=n+1;end loop;
survey_data:=coalesce(row_data->'survey','{}'::jsonb);
if jsonb_typeof(survey_data)<>'object' or length(survey_data::text)>16000 then raise exception 'Invalid or oversized survey';end if;
select coalesce(jsonb_object_agg(e.key,e.value),'{}'::jsonb) into survey_data from jsonb_each_text(survey_data) e where e.key=any(array['clothing_size','shoe_size','favorite_color','interests','hobbies','favorite_characters','wish_1','wish_2','wish_3','anything_else']);
rid:=public.registry_admin_save('recipient',jsonb_build_object('family_id',fid,'private_name',pname,'public_label',label_text,'age',years,'dob',birth,'age_group',group_name,'gender',gender_text,'private_notes',left(coalesce(row_data->>'recipient_notes',''),4000),'survey',survey_data,'hidden_survey_fields',jsonb_build_array('anything_else'),'published',false));
insert into registry.import_refs(campaign_id,source_name,family_key,member_key,family_id,recipient_id) values(target_campaign,source_key,fkey,mkey,fid,rid);
created_people:=created_people+1;
if create_wishes then
 foreach slot in array array['wish_1','wish_2','wish_3'] loop
 wish:=trim(coalesce(survey_data->>slot,''));
 if wish<>'' then
 if length(wish)>150 then raise exception 'A gift wish is longer than 150 characters; shorten it or import wishes as survey answers only';end if;
 perform registry.admin_save('gift',jsonb_build_object('family_id',fid,'recipient_id',rid,'title',wish,'description','Imported gift wish — review before publishing','quantity',1,'kind','general','priority','normal','published',false));
 created_gifts:=created_gifts+1;
 end if;
 end loop;
end if;
exception when others then raise exception 'Import row %: %',idx,sqlerrm;end;
end loop;
return jsonb_build_object('families',created_families,'recipients',created_people,'gifts',created_gifts,'skipped_recipients',skipped);
end$$;
create function public.registry_import_rows(target_campaign uuid,source_name text,records jsonb,create_wishes boolean default false) returns jsonb language sql security invoker set search_path='' as $$select registry.import_rows(target_campaign,source_name,records,create_wishes)$$;
revoke all on function registry.import_rows(uuid,text,jsonb,boolean),public.registry_import_rows(uuid,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function registry.import_rows(uuid,text,jsonb,boolean),public.registry_import_rows(uuid,text,jsonb,boolean) to authenticated;
commit;