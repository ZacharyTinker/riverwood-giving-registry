'use client';
import {useState,useEffect} from 'react';
import {rpc} from '../lib/api';
import {Brand} from '../branding';
import GivingPrint from './giving-print';
import InternalPrint from './internal-print';
import Fulfillment from './fulfillment';
type R=Record<string,any>;
const statuses=['claimed','purchased','received','prepared','distributed','released'];
const delivered=['received','prepared','distributed'];
export default function Operations({token,data,campaign,refresh,view}:{token:string,data:R,campaign:string,refresh:()=>Promise<void>,view:string}){
const [messages,M]=useState<R[]>([]),[family,F]=useState(''),[error,E]=useState(''),[busy,B]=useState(false),[mode,P]=useState('guide');
const families:R[]=data.families.filter((f:R)=>f.campaign_id===campaign),people:R[]=data.recipients,gifts:R[]=data.gifts,claims:R[]=data.claims.filter((c:R)=>c.campaign_id===campaign),items:R[]=data.claim_items.filter((i:R)=>claims.some(c=>c.id===i.claim_id));
const current=data.campaigns.find((c:R)=>c.id===campaign),selected=families.find(f=>f.id===family),fg=gifts.filter(g=>g.family_id===family);
async function load(){try{M(await rpc('messages',{},token))}catch(e){E((e as Error).message)}}useEffect(()=>{void load()},[token]);
async function act(fn:()=>Promise<any>){B(true);E('');try{await fn();await refresh();await load()}catch(e){E((e as Error).message)}finally{B(false)}}
function print(m:string){P(m);document.body.classList.add('internal-print-active');setTimeout(()=>{try{window.print()}finally{document.body.classList.remove('internal-print-active')}},100)}
const approved=messages.filter(m=>m.campaign_id===campaign&&['approved','included','delivered'].includes(m.status)&&(m.audience==='all'||m.family_id===family));
function rows(pid:string|null){return items.filter(i=>delivered.includes(i.status)&&fg.some(g=>g.id===i.gift_id&&(g.recipient_id||null)===pid)).map(i=>{const g=fg.find(g=>g.id===i.gift_id)!;return <li key={i.id}>{i.actual_title||g.title}{i.quantity>1?' × '+i.quantity:''}</li>})}
return <>{error&&<p role="alert" className="notice">{error}</p>}{view==='fulfillment'&&<Fulfillment token={token} data={data} campaign={campaign} refresh={refresh}/>}{view==='encouragement'&&<section><h2>Words of Encouragement</h2>{messages.filter(m=>m.campaign_id===campaign).map(m=><div className="record" key={m.id}><p>{m.message}</p><small>{m.author} · {m.audience} · {m.status}</small><form onSubmit={e=>{e.preventDefault();const f=new FormData(e.currentTarget);void act(()=>rpc('moderate',{mid:m.id,new_status:f.get('status'),target_family:f.get('family')||null},token))}}><select name="status" defaultValue={m.status}>{['pending','approved','included','delivered','rejected'].map(s=><option key={s}>{s}</option>)}</select><select name="family" defaultValue={m.family_id||''}><option value="">Keep audience</option>{families.map(f=><option key={f.id} value={f.id}>Family {f.public_number}</option>)}</select><button disabled={busy}>Save message</button></form></div>)}<a href={'/encouragement?campaign='+encodeURIComponent(current?.slug||'christmas-2026')}>Open submission form</a></section>}{view==='print'&&<GivingPrint data={data} campaign={campaign}/>}{view==='print'&&<InternalPrint data={data} campaign={campaign} messages={messages}/>}</>}
