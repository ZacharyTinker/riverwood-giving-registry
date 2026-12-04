const url=process.env.NEXT_PUBLIC_SUPABASE_URL;
const key=process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
async function request(path:string,body:unknown,token?:string){if(!url||!key)throw new Error('Database is not configured');const res=await fetch(url+path,{method:'POST',headers:{apikey:key,'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body),cache:'no-store'});const raw=await res.text();const data=raw?JSON.parse(raw):null;if(!res.ok)throw new Error(data?.message||data?.msg||data?.error_description||'Request failed');return data;}
export const rpc=async(name:string,body:unknown={},token?:string)=>{
 if(!token)return request('/rest/v1/rpc/registry_'+name,body);
 const call=()=>fetch('/api/admin-rpc',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name,body}),cache:'no-store'});
 let r=await call();if(r.status===401){const renewed=await restoreSession();if(renewed)r=await call();}
 const data=await r.json();if(!r.ok)throw new Error(data?.message||'Administrative request failed');return data;
};
let restoring:Promise<boolean>|null=null;
function restoreSession(){if(!restoring)restoring=fetch('/api/session',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({action:'restore'}),cache:'no-store'}).then(r=>r.ok).catch(()=>false).finally(()=>{restoring=null});return restoring;}

export const login=(email:string,password:string)=>request('/auth/v1/token?grant_type=password',{email,password});
