// Alpha coverage measured from the bundled Space Mono at 40px in a 24×48
// cell (Pillow/FreeType). These are font metrics, not workout measurements.
export const glyphInk=Object.freeze({'.':.0223,':':.0446,';':.0587,',':.0363,'-':.0316,'_':.0491,'\\':.0961,'/':.0961,'|':.1043,'!':.0808,'+':.0791,'=':.088,'*':.1603,'<':.0956,'>':.0955,'?':.1469,'(':.1505,')':.1499,'[':.1309,']':.1309,'{':.1364,'}':.1369,'1':.1645,'2':.2085,'3':.2037,'4':.1883,'5':.2161,'6':.2257,'7':.1317,'8':.2286,'9':.2262,'0':.2223,'o':.1515,'x':.1227,'v':.1197,'n':.1337,'r':.1308,'s':.1415,'t':.1298,'u':.1325,'z':.1389,'X':.1828,'V':.1743,'A':.2052,'H':.2007,'K':.195,'M':.3072,'N':.2532,'O':.2052});
export const glyphAlphabet=Object.keys(glyphInk).join('');
// Separate optical sizes: the card keeps its native 128×212 slot. Character
// advances are smaller than their cells; density comes from ink, not overlap.
export const samplingPitch=Object.freeze({large:3.2,compact:1.6,aspect:.85});
const roles=['.',':','+','x','*X','AH','N','M'];
export const tonalGlyphs=roles.join('');
/** Tonal role pools, lightest ink first; shared with the GPU compose tables. */
export const glyphRoles=Object.freeze([...roles]);
const coverage=roles.map(pool=>[...pool].reduce((sum,glyph)=>sum+glyphInk[glyph],0)/pool.length);
const fraction=value=>value-Math.floor(value);
// Three fixed subcell phases distribute rows without displacing their source
// samples. A column keeps its phase at every row, so glyphs cannot overlap.
export const columnPhase=column=>Math.floor(fraction(column*.61803398875)*3)-1;
export function glyphCoverage(alpha,theme,compact){
 const gain=theme==='light'?(compact?1.9:1.15):(compact?1.15:1);
 return gain===1?alpha:1-Math.pow(1-alpha,gain);
}
const clamp=(value,min=0,max=1)=>Math.max(min,Math.min(max,value));
export function materialTone(shade){return clamp((shade/255-.16)/.84);}
export function shapePlaneLight(shade){
 const tone=materialTone(shade);
 // A continuous, monotonic shoulder keeps low planes legible and reserves
 // highlight headroom. This shapes source-normal light, never region ink.
 return 255*(.16+.84*(.08+.84*tone*(1.22-.22*tone)));
}
export function materialAlpha(shade,theme,coverage=1,compact=false){
 const tone=materialTone(shade),floor=theme==='light'?.80:compact?.64:.48;
 // Edge ink retains the source silhouette even when a grazing plane is dark.
 return Math.max(floor+(1-floor)*Math.pow(tone,.65),coverage<1?floor+.10:0);
}
// Adjacent measured roles mix without a periodic row/column threshold tile.
// Only near-equal-coverage pairs vary, in quiet 2×2 patches; no full alphabet
// scrambling. The fixed sampling phases break aligned cap-height scanlines.
/** The two adjacent roles a shade mixes between, and the upper role's share. */
export function glyphRoleMix(shade){
 const target=.023+.284*Math.pow(materialTone(shade),1.12);
 let lower=0;while(lower<roles.length-1&&coverage[lower+1]<target)lower++;
 const upper=Math.min(lower+1,roles.length-1),span=coverage[upper]-coverage[lower];
 return {lower,upper,mix:span?clamp((target-coverage[lower])/span):0};
}
/** A cell's fixed role threshold, compared against the shade's mix. */
export const glyphThreshold=(column,row)=>fraction(.5+column*.754877666+row*.569840296);
/** A cell's fixed member of a role pool, in quiet 2×2 patches. */
export const glyphChoice=(column,row,length)=>Math.floor(fraction(Math.floor(column/2)*.754877666+Math.floor(row/2)*.569840296)*length);
export function materialGlyph(shade,column,row,cell){
 if(cell.coverage===0)return ' ';
 if(cell.coverage<.9&&(cell.gx||cell.gy)){
  const tx=Math.abs(cell.gy),ty=Math.abs(cell.gx);
  return tx>ty*1.8?'-':ty>tx*1.8?'|':cell.gx*cell.gy>0?'/':'\\';
 }
 const {lower,upper,mix}=glyphRoleMix(shade);
 const pool=roles[glyphThreshold(column,row)<mix?upper:lower];
 return pool[glyphChoice(column,row,pool.length)];
}

// RGB carries source-normal light, UV region ID and normalized view depth;
// alpha is occupancy: 0 is empty, 1 to 255 is a surface with heat 0 to 1. WebGL readPixels is bottom-up. All tone decisions below
// use geometry only, never the region/color channel.
// Fixed directions and caller-owned result storage avoid garbage per sample.
const cavityDX=[1,0,1,1],cavityDY=[0,1,1,-1];
export function sampleSurfaceCell(pixels,width,height,column,row,compact=false,phase=0,out=null){
 const left=column*3,top=height-1-(row*3+phase);
 let occupied=0,count=0,first=0;
 for(let i=0;i<9;i++){
  const px=left+i%3,py=top-Math.floor(i/3),at=(py*width+px)*4;
  if(px>=0&&px<width&&py>=0&&py<height&&pixels[at+3]){
   occupied|=1<<i;if(!count)first=i;count++;
  }
 }
 if(!count)return null;
 const anchor=occupied&16?4:first,ax=left+anchor%3,ay=top-Math.floor(anchor/3),anchorAt=(ay*width+ax)*4,depth=pixels[anchorAt+2];
 let light=0,weight=0;
 for(let i=0;i<9;i++)if(occupied&(1<<i)){
  const at=((top-Math.floor(i/3))*width+left+i%3)*4;
  if(Math.abs(pixels[at+2]-depth)<=6){light+=pixels[at];weight++;}
 }
 let cavity=0,pairs=0;
 for(let radius=3;radius<=(compact?3:6);radius+=3)for(let direction=0;direction<4;direction++){
  const dx=cavityDX[direction]*radius,dy=cavityDY[direction]*radius;
  const x1=ax-dx,y1=ay-dy;
  if(x1<0||x1>=width||y1<0||y1>=height)continue;
  const at1=(y1*width+x1)*4,d1=pixels[at1+2];
  if(!pixels[at1+3]||Math.abs(d1-depth)>12)continue;
  const x2=ax+dx,y2=ay+dy;
  if(x2<0||x2>=width||y2<0||y2>=height)continue;
  const at2=(y2*width+x2)*4,d2=pixels[at2+2];
  if(!pixels[at2+3]||Math.abs(d2-depth)>12)continue;
  cavity+=Math.max(0,(d1+d2)/2-depth-.75);pairs++;
 }
 const planeLight=shapePlaneLight(light/weight);
 const recess=Math.min(20,pairs?cavity/pairs*4:0,(planeLight-41)*.65);
 const cell=out||{};
 cell.shade=Math.round(clamp(planeLight-recess,41,255));
 cell.region=pixels[anchorAt+1];cell.heat=(pixels[anchorAt+3]-1)/254;cell.at=anchorAt;cell.coverage=count/9;
 cell.gx=((occupied>>2)&1)+((occupied>>5)&1)+((occupied>>8)&1)-(occupied&1)-((occupied>>3)&1)-((occupied>>6)&1);
 cell.gy=((occupied>>6)&1)+((occupied>>7)&1)+((occupied>>8)&1)-(occupied&1)-((occupied>>1)&1)-((occupied>>2)&1);
 return cell;
}

export const colors={dark:{neutral:[240,240,245],accent:[255,104,53]},light:{neutral:[17,18,23],accent:[168,45,0]}};
/** How far a region's color stands between neutral (0) and accent (1). */
export function regionHeat(region,muscles,selected=null){return region===null?0:region===selected?1:Math.max(0,Math.min(1,muscles[region]?.score||0));}
