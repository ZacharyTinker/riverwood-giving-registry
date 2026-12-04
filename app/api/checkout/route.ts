import {NextRequest,NextResponse} from 'next/server';
const reply=(body:unknown,status=200)=>NextResponse.json(body,{status,headers:{'Cache-Control':'no-store'}});
export async function POST(req:NextRequest){
if(req.headers.get('origin')!==req.nextUrl.origin)return reply({message:'Invalid request origin'},403);
const url=process.env.NEXT_PUBLIC_SUPABASE_URL,key=process.env.SUPABASE_SERVER_KEY,turnstile=process.env.TURNSTILE_SECRET_KEY;
if(!url||!key||!turnstile)return reply({message:'Checkout is temporarily unavailable. Contact Riverwood.'},503);
try{const raw=await req.text();if(raw.length>50000)return reply({message:'Cart is too large'},413);const b=JSON.parse(raw);
if(typeof b.campaign_slug!=='string'||b.campaign_slug.length>100||typeof b.secret!=='string'||!/^[a-f0-9]{64}$/.test(b.secret)||!Array.isArray(b.items)||b.items.length>200||!Array.isArray(b.custom_items)||b.custom_items.length>20||!b.donor||typeof b.donor.name!=='string'||typeof b.donor.email!=='string'||typeof b.botToken!=='string')return reply({message:'Invalid checkout information'},400);
const verification=await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify',{method:'POST',body:new URLSearchParams({secret:turnstile,response:b.botToken}),signal:AbortSignal.timeout(10000),cache:'no-store'});const v=await verification.json();if(!v.success||v.hostname!==req.nextUrl.hostname)return reply({message:'Verification failed. Please retry.'},403);
const response=await fetch(url+'/rest/v1/rpc/registry_donor_checkout',{method:'POST',headers:{apikey:key,...(key.startsWith('sb_secret_')?{}:{Authorization:'Bearer '+key}),'Content-Type':'application/json'},body:JSON.stringify({campaign_slug:b.campaign_slug,donor:b.donor,items:b.items,secret:b.secret,custom_items:b.custom_items}),cache:'no-store',signal:AbortSignal.timeout(15000)});if(!response.ok)return reply({message:'Unable to confirm gifts. Availability may have changed; review your cart and try again.'},409);
return reply({reference:await response.json()});
}catch{return reply({message:'Unable to confirm checkout. Retry using the same cart to avoid duplicate commitments.'},503)}
}
