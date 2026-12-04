import {NextRequest,NextResponse} from 'next/server';
const reply=(body:unknown,status=200)=>NextResponse.json(body,{status,headers:{'Cache-Control':'no-store'}});
export async function POST(req:NextRequest){
 if(req.headers.get('origin')!==req.nextUrl.origin)return reply({message:'Invalid origin'},403);
 const url=process.env.NEXT_PUBLIC_SUPABASE_URL,key=process.env.SUPABASE_SERVER_KEY,turnstile=process.env.TURNSTILE_SECRET_KEY;
 if(!url||!key||!turnstile)return reply({message:'Online submissions are temporarily unavailable.'},503);
 try{const raw=await req.text();if(raw.length>6000)return reply({message:'Message too large'},413);const b=JSON.parse(raw);
 if(typeof b.campaign_slug!=='string'||b.campaign_slug.length>100||!['family','any','all'].includes(b.target_audience)||typeof b.sender!=='string'||!b.sender.trim()||b.sender.length>150||typeof b.body!=='string'||!b.body.trim()||b.body.length>500||typeof b.botToken!=='string'||b.botToken.length>2048)return reply({message:'Invalid message'},400);
 const verified=await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify',{method:'POST',body:new URLSearchParams({secret:turnstile,response:b.botToken}),signal:AbortSignal.timeout(10000),cache:'no-store'});const v=await verified.json();
 if(!v.success||v.hostname!==req.nextUrl.hostname||v.action!=='encouragement')return reply({message:'Verification failed. Please try again.'},403);
 const response=await fetch(url+'/rest/v1/rpc/registry_encourage',{method:'POST',headers:{apikey:key,...(key.startsWith('sb_secret_')?{}:{Authorization:'Bearer '+key}),'Content-Type':'application/json'},body:JSON.stringify({campaign_slug:b.campaign_slug,target_family:b.target_audience==='family'?b.target_family:null,target_audience:b.target_audience,sender:b.sender,body:b.body,hide_author:b.hide_author===true}),cache:'no-store',signal:AbortSignal.timeout(15000)});
 if(!response.ok)return reply({message:'Unable to submit the message. Please check the campaign and try again.'},409);
 return reply({ok:true});
 }catch{return reply({message:'Unable to submit message. Please try again.'},503)}
}
