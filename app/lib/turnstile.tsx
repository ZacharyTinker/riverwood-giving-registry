'use client';
import {useEffect,useRef} from 'react';
type Api={render:(el:HTMLElement,options:Record<string,unknown>)=>string;remove:(id:string)=>void};
export const turnstileSiteKey=process.env.NEXT_PUBLIC_TURNSTILE_SITE_KEY||'';
export default function Turnstile({action,onToken,reset=0}:{action:string;onToken:(token:string)=>void;reset?:number}){
 const target=useRef<HTMLDivElement>(null),callback=useRef(onToken);callback.current=onToken;
 useEffect(()=>{if(!turnstileSiteKey||!target.current)return;let active=true,id:string|undefined;const w=window as unknown as {turnstile?:Api};
 callback.current('');
 const render=()=>{if(active&&target.current&&w.turnstile&&!id){try{id=w.turnstile.render(target.current,{sitekey:turnstileSiteKey,action,callback:(t:string)=>callback.current(t),'expired-callback':()=>callback.current(''),'error-callback':()=>callback.current('')})}catch{callback.current('')}}};
 let script=document.querySelector<HTMLScriptElement>('script[data-rw-turnstile]');if(!script){script=document.createElement('script');script.src='https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';script.async=true;script.dataset.rwTurnstile='1';document.head.append(script)}
 script.addEventListener('load',render);render();return()=>{active=false;script?.removeEventListener('load',render);if(id)w.turnstile?.remove(id)};
 },[action,reset]);
 return turnstileSiteKey?<div ref={target} aria-label="Bot protection"/>:<p className="notice">Online submissions are temporarily unavailable. Contact Riverwood for assistance.</p>
}
