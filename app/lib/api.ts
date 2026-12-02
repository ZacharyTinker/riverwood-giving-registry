const url=process.env.NEXT_PUBLIC_SUPABASE_URL;
const key=process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
async function request(path:string,body:unknown,token?:string){if(!url||!key)throw new Error('Database is not configured');const res=await fetch(url+path,{method:'POST',headers:{apikey:key,'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body),cache:'no-store'});const raw=await res.text();const data=raw?JSON.parse(raw):null;if(!res.ok)throw new Error(data?.message||data?.msg||data?.error_description||'Request failed');return data;}
export const rpc=(name:string,body:unknown={},token?:string)=>request('/rest/v1/rpc/registry_'+name,body,token);
export const login=(email:string,password:string)=>request('/auth/v1/token?grant_type=password',{email,password});
