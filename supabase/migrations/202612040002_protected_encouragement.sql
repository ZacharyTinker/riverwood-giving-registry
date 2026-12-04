begin;
revoke execute on function public.registry_encourage(text,uuid,text,text,text,boolean),registry.encourage(text,uuid,text,text,text,boolean) from public,anon,authenticated;
grant execute on function public.registry_encourage(text,uuid,text,text,text,boolean),registry.encourage(text,uuid,text,text,text,boolean) to service_role;
commit;
