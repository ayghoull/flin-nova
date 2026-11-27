// Публикуются только Lua и ресурсы NOVA. Личные конфиги исключены.
const fs=require('fs'),path=require('path'),crypto=require('crypto');
const root=path.resolve(__dirname,'..');
const digest=data=>crypto.createHash('sha256').update(data).digest('hex');
function collect(){
 const source=fs.readFileSync(path.join(root,'moonloader/flin-rp-player-helper.lua'),'utf8');
 const version=source.match(/^local APP_VERSION='(\d+\.\d+ Beta)'/m)?.[1],build=Number(source.match(/^local APP_BUILD=(\d+)/m)?.[1]);
 if(!version||!Number.isInteger(build)||build<1||build>10000000||!source.includes(`script_version('${version}')`))throw Error('Версия и APP_BUILD должны совпадать с кодом');
 const changelog=fs.readFileSync(path.join(root,'CHANGELOG.md'),'utf8');const section=changelog.split(/^## /m).slice(1).find(s=>s.startsWith(version+'\n'));
 if(!section)throw Error('Добавьте изменения текущей версии в CHANGELOG.md');
 const notes=section.slice(section.indexOf('\n')+1).trim();if(Buffer.byteLength(notes)>4000)throw Error('Описание версии длиннее 4000 байт');
 const allowed=new Set(['.ttf','.png','.svg','.txt','.json','.bin']);const paths=['flin-rp-player-helper.lua'];
 function walk(dir){for(const e of fs.readdirSync(path.join(root,'moonloader',dir),{withFileTypes:true})){const relative=dir+'/'+e.name;if(e.isSymbolicLink())throw Error('Символические ссылки запрещены');if(e.isDirectory())walk(relative);else if(allowed.has(path.extname(e.name).toLowerCase()))paths.push(relative);else throw Error('Недопустимый ресурс '+relative);}}
 walk('resource/flin_nova');if(paths.length>32)throw Error('Слишком много файлов');
 const files=paths.sort().map(p=>{if(!/^[A-Za-z0-9_./-]+$/.test(p)||p.includes('..'))throw Error('Неподдерживаемый путь '+p);const data=fs.readFileSync(path.join(root,'moonloader',p));if(!data.length||data.length>8388608)throw Error('Недопустимый размер '+p);return{path:p,bytes:data.length,sha256:digest(data)};});
 if(files.reduce((n,f)=>n+f.bytes,0)>33554432)throw Error('Обновление слишком большое');
 return{schema:1,version,build,notes,files};
}
function emit(values){if(process.env.GITHUB_OUTPUT)fs.appendFileSync(process.env.GITHUB_OUTPUT,Object.entries(values).map(([k,v])=>`${k}=${v}\n`).join(''));console.log(JSON.stringify(values));}
function prepare(){
 const manifest=collect();let same=false;const indexPath=path.join(root,'update.json');
 if(fs.existsSync(indexPath)){
  const old=JSON.parse(fs.readFileSync(indexPath));if(old.build>manifest.build)throw Error('Нельзя уменьшать номер сборки');
  if(old.build===manifest.build){
   const previous=JSON.parse(fs.readFileSync(path.join(root,'release/manifest.json')));
   if(JSON.stringify(previous)!==JSON.stringify(manifest))throw Error('Перед изменением обновления увеличьте APP_BUILD и версию');same=true;
  }
 }
 fs.mkdirSync(path.join(root,'release'),{recursive:true});fs.writeFileSync(path.join(root,'release/manifest.json'),JSON.stringify(manifest,null,2)+'\n');
 emit({version:manifest.version,build:manifest.build,tag:'v'+manifest.version.replace(' Beta','-beta'),skip:same?'true':'false'});return manifest;
}
function index(revision){
 if(!/^[a-f0-9]{40}$/.test(revision))throw Error('Нужен полный SHA коммита');
 const raw=fs.readFileSync(path.join(root,'release/manifest.json'));const manifest=JSON.parse(raw);
 fs.writeFileSync(path.join(root,'update.json'),JSON.stringify({schema:1,version:manifest.version,build:manifest.build,channel:'beta',revision,manifest_sha256:digest(raw)},null,2)+'\n');
}
if(require.main===module){try{if(process.argv[2]==='--index')index(process.argv[3]);else prepare();}catch(e){console.error(e.message);process.exitCode=1;}}
module.exports={collect,prepare,index};
