import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require(process.env.WHARMONY_TYPESCRIPT_PATH||'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file=fileURLToPath(new URL('../entry/src/main/ets/services/ProfilePhotoService.ets',import.meta.url));
const compiled=ts.transpileModule(readFileSync(file,'utf8'),{fileName:file,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert(!compiled.diagnostics?.some(row=>row.category===ts.DiagnosticCategory.Error));
const plain=value=>JSON.parse(JSON.stringify(value));
function harness(options={}){
 const state={uris:['content://explicitly-selected/photo'],sourceSize:{width:4000,height:3000},size:1024,orientation:'Right-top',closed:0,sourceReleases:0,previewSourceReleases:0,pixelReleases:0,previewReleases:0,packerReleases:0,transforms:[],opened:[],decodeFailure:false,previewFailure:false,propertyFailure:false,packedSize:10,...options};
 let decoded={width:0,height:0};const pixels={
  getImageInfo:async()=>({size:{...decoded}}),
  flip:async(h,v)=>state.transforms.push(['flip',h,v]),
  rotate:async angle=>{state.transforms.push(['rotate',angle]);if(angle===90||angle===270)decoded={width:decoded.height,height:decoded.width};},
  crop:async region=>{state.transforms.push(['crop',plain(region)]);decoded={...region.size};},
  scale:async(x,y)=>{state.transforms.push(['scale',x,y]);decoded={width:Math.round(decoded.width*x),height:Math.round(decoded.height*y)};},
  release:async()=>state.pixelReleases++};
 const preview={release:async()=>state.previewReleases++};
 const exports={};vm.runInNewContext(compiled.outputText,{exports,require:name=>{
  if(name==='@kit.MediaLibraryKit')return{photoAccessHelper:{PhotoViewMIMETypes:{IMAGE_TYPE:'image'},PhotoViewPicker:class{async select(options){assert.equal(options.maxSelectNumber,1);return{photoUris:state.uris};}}}};
  if(name==='@kit.CoreFileKit')return{fileIo:{OpenMode:{READ_ONLY:1},open:async(uri,mode)=>{state.opened.push({uri,mode});return{fd:6};},stat:async()=>({size:state.size}),close:async()=>state.closed++}};
  if(name==='@kit.ImageKit')return{image:{PropertyKey:{ORIENTATION:'Orientation'},createImageSource:value=>typeof value==='number'?{
   getImageInfo:async()=>({size:state.sourceSize}),getImageProperty:async()=>{if(state.propertyFailure)throw Error('no metadata');return state.orientation;},
   createPixelMap:async options=>{assert(options.editable);state.decodeOptions=plain(options);if(state.decodeFailure)throw Error('fixture decode failed');decoded={...options.desiredSize};return pixels;},release:async()=>state.sourceReleases++
  }:{createPixelMap:async()=>{if(state.previewFailure)throw Error('fixture preview failed');return preview;},release:async()=>state.previewSourceReleases++},
  createImagePacker:()=>({packing:async(pixel,options)=>{assert.equal(pixel,pixels);assert.equal(options.format,'image/jpeg');state.finalSize={...decoded};return new ArrayBuffer(state.packedSize);},release:async()=>state.packerReleases++})}};
  throw Error(name);
 },ArrayBuffer},{filename:file});return{state,choose:current=>exports.chooseProfilePhoto({},current),parse:exports.photoOrientation};
}
test('explicit photo selection is oriented then center cropped to 640 square without a disk copy or upload',async()=>{
 const {state,choose}=harness();const candidate=await choose(()=>true);
 assert.deepEqual(state.opened,[{uri:'content://explicitly-selected/photo',mode:1}]);
 assert.deepEqual(state.decodeOptions.desiredSize,{width:1024,height:768});
 assert.deepEqual(state.transforms,[['rotate',90],['crop',{x:0,y:128,size:{width:768,height:768}}],['scale',640/768,640/768]]);
 assert.deepEqual(state.finalSize,{width:640,height:640});assert(candidate.preview);assert.equal(candidate.bytes.byteLength,10);
 assert.equal(state.closed,1);assert.equal(state.pixelReleases,1);assert.equal(state.sourceReleases,1);assert.equal(state.packerReleases,1);assert.equal(state.previewSourceReleases,1);assert.equal(state.previewReleases,0);
 await candidate.dispose();assert.equal(state.previewReleases,1);assert.equal(candidate.preview,null);assert.equal(candidate.bytes.byteLength,0);await candidate.dispose();assert.equal(state.previewReleases,1);
});
test('all EXIF orientations retain mirror and clockwise-rotation semantics before cropping',async()=>{
 const expected=[[],[['flip',true,false]],[['rotate',180]],[['flip',false,true]],[['flip',true,false],['rotate',270]],[['rotate',90]],[['flip',true,false],['rotate',90]],[['rotate',270]]];
 for(let index=0;index<8;index++){const {state,choose}=harness({orientation:String(index+1)});const candidate=await choose(()=>true);assert.deepEqual(state.transforms.filter(row=>row[0]==='flip'||row[0]==='rotate'),expected[index]);assert.deepEqual(state.finalSize,{width:640,height:640});await candidate.dispose();}
});
test('picker cancellation or stale selection never opens a private image',async()=>{
 for(const options of [{uris:[]},{}]){const {state,choose}=harness(options);assert.equal(await choose(()=>false),null);assert.deepEqual(state.opened,[]);assert.equal(state.closed,0);}
 const cancelled=harness({uris:[]});assert.equal(await cancelled.choose(()=>true),null);assert.deepEqual(cancelled.state.opened,[]);
});
test('oversized files and unsafe decoded dimensions fail before decoding and close the selected descriptor',async()=>{
 for(const options of [{size:0},{size:32*1024*1024+1},{sourceSize:{width:0,height:5}},{sourceSize:{width:10000,height:10000}}]){
  const {state,choose}=harness(options);await assert.rejects(choose(()=>true),/INVALID_PROFILE_PHOTO/);assert.equal(state.closed,1);assert.equal(state.decodeOptions,undefined);assert.equal(state.previewReleases,0);
 }
});
test('decode, preview and oversized-JPEG failures release every owned native object',async()=>{
 for(const options of [{decodeFailure:true},{previewFailure:true},{packedSize:1024*1024+1}]){
  const {state,choose}=harness(options);await assert.rejects(choose(()=>true));assert.equal(state.closed,1);assert.equal(state.sourceReleases,1);
  if(!options.decodeFailure){assert.equal(state.pixelReleases,1);assert.equal(state.packerReleases,1);}
  if(options.previewFailure)assert.equal(state.previewSourceReleases,1);
 }
});
test('a late preview for a page already left is disposed rather than returned',async()=>{
 const {state,choose}=harness();let checks=0;assert.equal(await choose(()=>++checks<4),null);
 assert.equal(state.previewReleases,1);assert.equal(state.pixelReleases,1);assert.equal(state.closed,1);assert.equal(state.packerReleases,1);
});
test('known numeric or SDK text metadata is accepted; unknown orientation fails explicitly and missing metadata keeps decoded pixels',async()=>{
 const h=harness();assert.equal(h.parse(' Left-bottom '),8);assert.equal(h.parse('5'),5);assert.throws(()=>h.parse('Unknown Value 99'),/INVALID_PHOTO_ORIENTATION/);
 const missing=harness({propertyFailure:true});const candidate=await missing.choose(()=>true);assert(!missing.state.transforms.some(row=>row[0]==='rotate'));await candidate.dispose();
});
