export type Sheet={name:string;headers:string[];rows:string[][]};
export const surveyKeys=['clothing_size','shoe_size','favorite_color','interests','hobbies','favorite_characters','wish_1','wish_2','wish_3','anything_else'] as const;
export const fields=[
 ['family_key','Household / entry ID',['entry id','entry number','entry #','household id','family id','family key','parent id']],
 ['family_name','Private household name',['family name','household name','parent name','guardian name','head of household','family']],
 ['family_contact','Private contact',['contact','email','email address','phone','phone number','parent email']],
 ['family_notes','Private family notes',['family notes','household notes']],
 ['member_key','Recipient / repeating row ID',['member id','recipient id','person id','row id','item id','member key']],
 ['recipient_name','Private recipient name',['recipient name','child name','member name','full name','name','first and last name']],
 ['dob','Date of birth',['date of birth','dob','birthday','birth date']],
 ['age','Age',['age','current age']],
 ['age_group','Age group',['age group','adult or child','child or adult']],
 ['gender','Gender',['gender','sex']],
 ['recipient_notes','Private recipient notes',['recipient notes','member notes']],
 ['clothing_size','Clothing size',['clothing size','shirt size','clothes size']],
 ['shoe_size','Shoe size',['shoe size','shoes']],
 ['favorite_color','Favorite color',['favorite color','favourite color','favorite colour']],
 ['interests','Interests',['interests','likes']],
 ['hobbies','Hobbies',['hobbies','activities']],
 ['favorite_characters','Favorite characters',['favorite characters','favorite character','characters']],
 ['wish_1','First gift wish',['wish 1','first wish','gift 1','gift wish 1','first gift']],
 ['wish_2','Second gift wish',['wish 2','second wish','gift 2','gift wish 2','second gift']],
 ['wish_3','Third gift wish',['wish 3','third wish','gift 3','gift wish 3','third gift']],
 ['anything_else','Additional information (private by default)',['anything else','additional information','other information','additional comments']]
] as const;
export type Mapping=Record<string,string>;
export type ImportRow={family_key:string;family_name:string;family_contact:string;family_notes:string;member_key:string;recipient_name:string;dob:string;age:string;age_group:string;gender:string;recipient_notes:string;survey:Record<string,string>;existing_family_id?:string;existing_recipient_id?:string};
export const normalize=(s:string)=>s.trim().toLowerCase().replace(/[^a-z0-9]+/g,' ').trim();
export function parseCsv(text:string):string[][]{
 text=text.replace(/^\uFEFF/,'');const head=text.split(/\r?\n/)[0];const delimiter=!head.includes(',')&&head.includes('\t')?'\t':!head.includes(',')&&head.includes(';')?';':',';
 const rows:string[][]=[];let row:string[]=[],cell='',quoted=false;
 for(let i=0;i<text.length;i++){const c=text[i];if(quoted){if(c==='"'){if(text[i+1]==='"'){cell+='"';i++;}else quoted=false;}else cell+=c;continue;}if(c==='"'&&cell===''){quoted=true;continue;}if(c===delimiter){row.push(cell);cell='';continue;}if(c==='\r'||c==='\n'){if(c==='\r'&&text[i+1]==='\n')i++;row.push(cell);if(row.some(v=>v.trim()))rows.push(row);row=[];cell='';continue;}cell+=c;}
 if(quoted)throw Error('Unclosed quoted field in CSV');row.push(cell);if(row.some(v=>v.trim()))rows.push(row);return rows;
}
export function makeSheet(name:string,values:unknown[][]):Sheet{
 const str=(v:unknown)=>v instanceof Date? v.toISOString().slice(0,10):String(v??'').trim();
 const rows=values.map(row=>row.map(str)).filter(row=>row.some(Boolean));if(!rows.length)return {name,headers:[],rows:[]};
 const counts:Record<string,number>={};const headers=rows[0].map((v,i)=>{const h=v||'Column '+(i+1);counts[h]=(counts[h]||0)+1;return counts[h]>1?h+' ('+counts[h]+')':h;});
 if(headers.length>250||rows.length>5001)throw Error('Worksheet exceeds 250 columns or 5,000 rows. Split the export first.');
 return {name,headers,rows:rows.slice(1)};
}
export function suggest(headers:string[]):Mapping{
 const result:Mapping={};for(const [key,,aliases] of fields){const exact=headers.findIndex(h=>[key,...aliases].some(a=>normalize(a)===normalize(h)));if(exact>=0)result[key]='r:'+exact;}return result;
}
export function parseBirth(value:string):string{
 if(!value)return '';let y:number,m:number,d:number;let match=value.match(/^(\d{4})-(\d{1,2})-(\d{1,2})(?:T.*)?$/);
 if(match){y=+match[1];m=+match[2];d=+match[3];}else{match=value.match(/^(\d{1,2})[\/-](\d{1,2})[\/-](\d{4})$/);if(!match)throw Error('DOB must be YYYY-MM-DD or US MM/DD/YYYY');m=+match[1];d=+match[2];y=+match[3];}
 const date=new Date(Date.UTC(y,m-1,d));if(date.getUTCFullYear()!==y||date.getUTCMonth()!==m-1||date.getUTCDate()!==d)throw Error('Invalid calendar date');const today=new Date();const age=today.getFullYear()-y-((today.getMonth()+1<m||today.getMonth()+1===m&&today.getDate()<d)?1:0);if(age<0||age>120)throw Error('DOB outside valid age range');return [y,String(m).padStart(2,'0'),String(d).padStart(2,'0')].join('-');
}
export function buildRows(sheet:Sheet,parent:Sheet|undefined,childJoin:string,parentJoin:string,mapping:Mapping){
 const parents=new Map<string,string[]>();const errors:string[]=[];if(parent){if(childJoin===''||parentJoin==='')return {records:[] as ImportRow[],errors:['Select both household join columns.']};for(const row of parent.rows){const k=row[Number(parentJoin)]?.trim();if(!k)continue;if(parents.has(k))errors.push('Parent sheet has duplicate join ID: '+k);else parents.set(k,row);}}
 const records:ImportRow[]=[];const seen=new Set<string>();
 for(let index=0;index<sheet.rows.length;index++){const row=sheet.rows[index];try{
 const pr=parent?parents.get(row[Number(childJoin)]?.trim()):undefined;if(parent&&!pr)throw Error('Household ID has no matching parent row');
 const get=(key:string)=>{const [type,col]=(mapping[key]||'').split(':');return ((type==='p'?pr:type==='r'?row:undefined)?.[Number(col)]||'').trim()};
 const family_key=get('family_key'),family_name=get('family_name'),recipient_name=get('recipient_name');if(!family_key)throw Error('Missing household ID');if(!family_name)throw Error('Missing household name');
 const dob=parseBirth(get('dob')),age=get('age'),age_group=normalize(get('age_group'));if(age&&!/^\d{1,3}$/.test(age)||age&&Number(age)>120)throw Error('Age must be a whole number from 0 to 120');if(recipient_name&&!dob&&!age&&!['child','adult'].includes(age_group))throw Error('Provide DOB, age or child/adult category');
 const member_key=recipient_name?(get('member_key')||[normalize(recipient_name),dob||''].join('|')):'';const identity=JSON.stringify([family_key,member_key]);if(seen.has(identity))throw Error('Duplicate household/member key; choose a unique repeating row ID');seen.add(identity);
 const survey:Record<string,string>={};for(const k of surveyKeys){const v=get(k);if(v)survey[k]=v;}
 records.push({family_key,family_name,family_contact:get('family_contact'),family_notes:get('family_notes'),member_key,recipient_name,dob,age,age_group,gender:get('gender'),recipient_notes:get('recipient_notes'),survey});
 }catch(e){errors.push('Row '+(index+2)+': '+(e as Error).message);}}
 return {records,errors};
}
