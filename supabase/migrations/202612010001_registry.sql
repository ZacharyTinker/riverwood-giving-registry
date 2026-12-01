-- Initial schema. Apply in Supabase SQL editor or via migration tooling.
-- No anonymous table access; public read/claim endpoints to be implemented separately.
begin;
create schema if not exists registry;
revoke all on schema registry from public, anon, authenticated;
create table registry.staff (
 user_id uuid primary key references auth.users(id) on delete cascade,
 role text not null check(role in ('admin','volunteer'))
);
create table registry.campaigns (
 id uuid primary key default gen_random_uuid(),
 slug text not null unique,
 title text not null,
 description text not null default '',
 status text not null default 'draft' check(status in ('draft','published','archived')),
 gift_deadline timestamptz,
 created_at timestamptz not null default now()
);
create table registry.families (
 id uuid primary key default gen_random_uuid(),
 campaign_id uuid not null references registry.campaigns(id),
 public_number integer not null check(public_number>0),
 private_name text not null,
 private_contact text,
 private_notes text,
 public_bio text not null default '',
 published boolean not null default false,
 unique(campaign_id,public_number)
);
create table registry.recipients (
 id uuid primary key default gen_random_uuid(),
 family_id uuid not null references registry.families(id),
 public_label text not null,
 private_name text not null,
 age integer check(age between 0 and 120),
 age_group text not null check(age_group in ('child','adult')),
 gender text,
 public_bio text not null default '',
 interests text[] not null default '{}',
 public_sizes text,
 private_notes text,
 published boolean not null default false,
 unique(family_id,public_label),
 unique(id,family_id)
);
create table registry.gifts (
 id uuid primary key default gen_random_uuid(),
 family_id uuid not null references registry.families(id),
 recipient_id uuid,
 title text not null,
 description text not null default '',
 retailer text,
 product_url text,
 image_url text,
 estimated_price_cents integer check(estimated_price_cents>=0),
 quantity integer not null default 1 check(quantity>0),
 priority text not null default 'normal' check(priority in ('essential','normal','optional')),
 kind text not null default 'product' check(kind in ('product','general','open')),
 substitutions text,
 published boolean not null default false,
 foreign key(recipient_id,family_id) references registry.recipients(id,family_id)
);
create table registry.claims (
 id uuid primary key default gen_random_uuid(),
 campaign_id uuid not null references registry.campaigns(id),
 donor_name text not null,
 donor_email text not null,
 donor_phone text,
 management_token_hash text unique,
 created_at timestamptz not null default now()
);
create table registry.claim_items (
 id uuid primary key default gen_random_uuid(),
 claim_id uuid not null references registry.claims(id),
 gift_id uuid not null references registry.gifts(id),
 quantity integer not null check(quantity>0),
 status text not null default 'claimed' check(status in ('claimed','purchased','received','prepared','distributed','released')),
 created_at timestamptz not null default now()
);
create index claim_items_gift_idx on registry.claim_items(gift_id);
create index families_campaign_idx on registry.families(campaign_id);
create index gifts_family_idx on registry.gifts(family_id);
-- Every allocation must serialize against its gift row, including updates.
create function registry.guard_claim() returns trigger language plpgsql set search_path='' as $$
declare capacity integer; allocated bigint; gift_campaign uuid; claim_campaign uuid;
begin
 if tg_op='UPDATE' and (new.gift_id<>old.gift_id or new.claim_id<>old.claim_id) then
   raise exception 'Claim associations cannot change';
 end if;
 select g.quantity,f.campaign_id into capacity,gift_campaign
 from registry.gifts g join registry.families f on f.id=g.family_id
 where g.id=new.gift_id for update of g;
 select campaign_id into claim_campaign from registry.claims where id=new.claim_id;
 if gift_campaign is distinct from claim_campaign then raise exception 'Campaign mismatch'; end if;
 if new.status<>'released' then
 select coalesce(sum(quantity),0) into allocated from registry.claim_items
 where gift_id=new.gift_id and status<>'released' and id<>new.id;
 if allocated+new.quantity>capacity then raise exception 'Gift no longer available'; end if;
 end if;
 return new;
end $$;
create trigger guard_claim before insert or update on registry.claim_items
for each row execute function registry.guard_claim();
create function registry.guard_capacity() returns trigger language plpgsql set search_path='' as $$
begin
 if new.quantity < (select coalesce(sum(quantity),0) from registry.claim_items where gift_id=old.id and status<>'released') then
 raise exception 'Quantity cannot fall below existing commitments';
 end if;
 return new;
end $$;
create trigger guard_capacity before update of quantity on registry.gifts for each row execute function registry.guard_capacity();
alter table registry.staff enable row level security;
alter table registry.campaigns enable row level security;
alter table registry.families enable row level security;
alter table registry.recipients enable row level security;
alter table registry.gifts enable row level security;
alter table registry.claims enable row level security;
alter table registry.claim_items enable row level security;
-- Intentionally deny by default until approved server-side access and public projections exist.
revoke all on all tables in schema registry from public, anon, authenticated;
revoke all on all functions in schema registry from public, anon, authenticated;
commit;
