const fs=require('fs'),path=require('path'),crypto=require('crypto');const root=path.resolve(__dirname,'..');
const digest=data=>crypto.createHash('sha256').update(data).digest('hex');
function collect(){
 const metadata=JSON.parse(fs.readFileSync(path.join(root,'release/version.json')));
 const {version,build}=metadata;if(!/^\d+\.\d+(?:\.\d+)?$/.test(version)||!Number.isInteger(build)||build<100||metadata.channel!=='stable')throw Error('Неверная версия стабильного выпуска');
 const code=fs.readFileSync(path.join(root,'moonloader/flin_nova.luac'));if(code.subarray(0,4).toString('hex')!=='1b4c4a02'||!(code[4]&2))throw Error('Нужен LuaJIT 2.1 bytecode без debug-info');
 if(digest(code)!==metadata.script_sha256||code.length!==metadata.script_bytes)throw Error('Байткод не совпадает с release/version.json');
 if(fs.existsSync(path.join(root,'moonloader/flin-rp-player-helper.lua')))throw Error('В поставке остался прежний исходник');
 const changes=fs.readFileSync(path.join(root,'CHANGELOG.md'),'utf8').split(/^## /m).slice(1).find(s=>s.startsWith(version+'\n'));if(!changes)throw Error('Нет CHANGELOG текущего выпуска');
 const notes=changes.slice(changes.indexOf('\n')+1).trim();if(Buffer.byteLength(notes)>4000)throw Error('Слишком длинный CHANGELOG');
 const paths=['flin_nova.luac'];const allowed=new Set(['.ttf','.png','.svg','.txt','.json','.bin']);
 function walk(dir){for(const e of fs.readdirSync(path.join(root,'moonloader',dir),{withFileTypes:true})){const p=dir+'/'+e.name;if(e.isSymbolicLink())throw Error('Недопустимая ссылка');if(e.isDirectory())walk(p);else if(allowed.has(path.extname(p)))paths.push(p);else throw Error('Недопустимый ресурс '+p);}}
 walk('resource/flin_nova');if(paths.length>32)throw Error('Слишком много файлов');
 const files=paths.sort().map(p=>{if(!/^[A-Za-z0-9_./-]+$/.test(p)||p.includes('..'))throw Error('Недопустимый путь');const data=fs.readFileSync(path.join(root,'moonloader',p));if(!data.length||data.length>8388608)throw Error('Недопустимый размер');return{path:p,bytes:data.length,sha256:digest(data)};});
 return{schema:1,version,build,notes,files};
}
function prepare(){const manifest=collect();let same=false;const indexPath=path.join(root,'update.json');
 if(fs.existsSync(indexPath)){const previous=JSON.parse(fs.readFileSync(indexPath));if(previous.build>manifest.build)throw Error('Нельзя уменьшать APP_BUILD');if(previous.build===manifest.build){if(JSON.stringify(JSON.parse(fs.readFileSync(path.join(root,'release/manifest.json'))))!==JSON.stringify(manifest))throw Error('Увеличьте версию перед изменением файлов');same=true;}}
 fs.mkdirSync(path.join(root,'release'),{recursive:true});fs.writeFileSync(path.join(root,'release/manifest.json'),JSON.stringify(manifest,null,2)+'\n');
 const values={version:manifest.version,build:manifest.build,tag:'v'+manifest.version,skip:same?'true':'false'};if(process.env.GITHUB_OUTPUT)fs.appendFileSync(process.env.GITHUB_OUTPUT,Object.entries(values).map(([k,v])=>`${k}=${v}\n`).join(''));console.log(JSON.stringify(values));return manifest;}
function index(revision){if(!/^[a-f0-9]{40}$/.test(revision))throw Error('Нужен SHA коммита');const raw=fs.readFileSync(path.join(root,'release/manifest.json')),m=JSON.parse(raw);fs.writeFileSync(path.join(root,'update.json'),JSON.stringify({schema:1,version:m.version,build:m.build,channel:'stable',revision,manifest_sha256:digest(raw)},null,2)+'\n');}
if(require.main===module){try{if(process.argv[2]==='--index')index(process.argv[3]);else prepare();}catch(e){console.error(e.message);process.exitCode=1;}}
module.exports={collect,prepare,index};
