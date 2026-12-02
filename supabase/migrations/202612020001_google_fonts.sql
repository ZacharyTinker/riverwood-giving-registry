create or replace function registry.brand_save(settings jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare k text; v text; clean jsonb:='{}';
begin
perform registry.require_admin();
if jsonb_typeof(settings) is distinct from 'object' or length(settings::text)>5000000 then raise exception 'Invalid branding settings';end if;
foreach k in array array['primary','accent','sidebar','background','surface','text'] loop
v:=settings->>k;if v is not null then if v !~ '^#[0-9a-fA-F]{6}$' then raise exception 'Invalid color';end if;clean:=clean||jsonb_build_object(k,v);end if;end loop;
foreach k in array array['name','tagline','mark'] loop
v:=settings->>k;if v is not null then if length(v)>150 then raise exception 'Brand text too long';end if;clean:=clean||jsonb_build_object(k,v);end if;end loop;
foreach k in array array['logo','favicon'] loop
v:=settings->>k;if v is not null then if v<>'' and (v !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$' or length(v)>2200000) then raise exception 'Use a PNG, JPEG or WebP image';end if;clean:=clean||jsonb_build_object(k,v);end if;end loop;
v:=settings->>'font';if v is not null then if (v not in ('system','arial','georgia','verdana','trebuchet') and v !~ '^google:[A-Za-z0-9][A-Za-z0-9 -]{0,79}$') then raise exception 'Invalid font';end if;clean:=clean||jsonb_build_object('font',v);end if;
v:=settings->>'heading_font';if v is not null then if (v not in ('system','arial','georgia','verdana','trebuchet') and v !~ '^google:[A-Za-z0-9][A-Za-z0-9 -]{0,79}$') then raise exception 'Invalid heading font';end if;clean:=clean||jsonb_build_object('heading_font',v);end if;
v:=settings->>'radius';if v is not null then if v not in ('4','8','12','18','24') then raise exception 'Invalid corner radius';end if;clean:=clean||jsonb_build_object('radius',v);end if;
v:=settings->>'icons';if v is not null then if v not in ('outline','filled','none') then raise exception 'Invalid icon style';end if;clean:=clean||jsonb_build_object('icons',v);end if;
update registry.brand_settings set theme=clean where id=true;return clean;end$$;
