export type CustomGift={id:string;family_id:string;recipient_id:string;title:string;quantity:number};
export type Cart={items:Record<string,number>;custom:CustomGift[];key:string};
export const emptyCart=():Cart=>({items:{},custom:[],key:''});
export const newKey=()=>Array.from(crypto.getRandomValues(new Uint8Array(32)),b=>b.toString(16).padStart(2,'0')).join('');
export const cartStorage=(slug:string)=>'riverwood-cart-v1:'+slug;
export function restoreCart(raw:string|null):Cart{try{const v=JSON.parse(raw||'null');if(!v||typeof v!=='object')return emptyCart();const items:Record<string,number>={};for(const [id,q] of Object.entries(v.items||{})){if(/^[0-9a-f-]{36}$/i.test(id)&&typeof q==='number'&&Number.isInteger(q)&&q>0&&q<=1000)items[id]=q}const custom=Array.isArray(v.custom)?v.custom.filter((x:CustomGift)=>x&&typeof x.id==='string'&&typeof x.title==='string'&&x.title.trim()&&x.title.length<=150&&typeof x.family_id==='string'&&typeof x.recipient_id==='string'&&Number.isInteger(x.quantity)&&x.quantity>=1&&x.quantity<=20).slice(0,20):[];return {items,custom,key:typeof v.key==='string'&&/^[a-f0-9]{64}$/.test(v.key)?v.key:''}}catch{return emptyCart()}}
export function money(cents:number){return new Intl.NumberFormat('en-US',{style:'currency',currency:'USD'}).format(cents/100)}
