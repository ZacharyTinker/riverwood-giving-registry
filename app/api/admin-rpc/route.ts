import {NextRequest,NextResponse} from 'next/server';
const allowed=new Set(['admin_data','admin_save','messages','moderate','brand_save','advance_item','import_rows','correct_item','bulk_publication','history_data']);
const reply=(body:unknown,status=200)=>NextResponse.json(body,{status,headers:{'Cache-Control':'no-store'}});
export async function POST(req:NextRequest){
 if(req.headers.get('origin')!==req.nextUrl.origin)return reply({message:'Invalid origin'},403);
 const access=req.cookies.get('rw_access')?.value;
 if(!access)return reply({message:'Your session has expired. Restore the session or sign in again.'},401);
 const url=process.env.NEXT_PUBLIC_SUPABASE_URL,key=process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
 if(!url||!key)return reply({message:'Database unavailable'},503);
 try{
 const raw=await req.text();if(raw.length>3500000)return reply({message:'Request too large'},413);
 const {name,body}=JSON.parse(raw);if(!allowed.has(name)||!body||typeof body!=='object'||Array.isArray(body))return reply({message:'Invalid administrative operation'},400);
 const headers={apikey:key,Authorization:'Bearer '+access,'Content-Type':'application/json'};
 const check=await fetch(url+'/rest/v1/rpc/registry_admin_check',{method:'POST',headers,body:'{}',cache:'no-store',signal:AbortSignal.timeout(10000)});
 if(!check.ok)return reply({message:'Sign in again to continue.'},check.status===401?401:503);
 if((await check.json())!==true)return reply({message:'Administrator access required'},403);
 const result=await fetch(url+'/rest/v1/rpc/registry_'+name,{method:'POST',headers,body:JSON.stringify(body),cache:'no-store',signal:AbortSignal.timeout(30000)});
 const data=await result.text();if(!result.ok){let message='Operation failed';try{message=JSON.parse(data).message||message}catch{}return reply({message},result.status===401?401:result.status===403?403:400);}
 return reply(data?JSON.parse(data):null);
 }catch{return reply({message:'Administrative operation temporarily unavailable'},503);}
}
