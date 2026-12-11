// Installed display geometry, independent of any recorded semantic mapping.
// Source frame: height 2, +Y superior, +Z anterior, before pose/fullness.
// These bounded superficial fields are original geometry definitions. They
// never inspect exercise art, anatomical names or workout relationships.
export const surfaceProjectionRevision='alkion-surface-5';
export const surfaceRegions=Object.freeze([null,'chest','back','shoulders','quads','hamstrings','calves','biceps','triceps','glutes','core','forearms','adductors','abductors']);
export const regionProjectionGLSL=`
 // A stable body-space grain: fixed to the surface, never to the screen, so
 // a rim does not shimmer while the figure turns.
 #ifdef GL_FRAGMENT_PRECISION_HIGH
 highp float zoneGrain(highp vec3 p){highp vec3 q=floor(p*150.0);return fract(sin(dot(q,vec3(12.9898,78.233,37.719)))*43758.5453);}
 #else
 float zoneGrain(vec3 p){vec3 q=floor(p*150.0);return fract(dot(q,vec3(.7548777,.5698403,.4142136)));}
 #endif
 // Rounded fields: d<1 inside, 1 on the outline. The outline dissolves over
 // a band of ±rim, so a zone reads as an area, never a cut-out shape.
 float zoneShape(vec2 q){vec2 a=pow(abs(q),vec2(2.4));return pow(a.x+a.y,1.0/2.4);}
 bool inZone(float d,vec3 p,float rim){return d<1.0+rim*(2.0*zoneGrain(p)-1.0);}
 // Painted regions: the mask is read at a UV displaced by the grain within
 // ±.0103 (±.02 body units at the atlas' ~2100 texels per unit), so each
 // painted outline dissolves like a zone rim. A displaced read that leaves the
 // mesh's UV islands keeps the undisplaced id, so the empty atlas between
 // islands never speckles a region. The guard does not tell islands apart: it
 // relies on the installed atlas keeping its islands more than ±.0103 apart.
 float softMask(sampler2D masks,sampler2D islands,vec2 uv,vec3 p,float original){
  vec2 q=uv+.0103*(2.0*vec2(zoneGrain(p.yzx),zoneGrain(p.zxy))-1.0);
  return texture2D(islands,q).a>.5?texture2D(masks,q).r:original;
 }
 float projectRegion(vec3 p,float original){
  float x=abs(p.x);
  // Posterior pelvis: one rounded lobe per side, clear of the cleft, the
  // lower back, the lateral hip and the proximal thighs.
  float glute=max(zoneShape(vec2((x-.104)/.098,(p.y-.035)/(p.y<.035?.115:.12))),
   max(1.0+(.016-x)/.025,1.0+(p.z+.04)/.05));
  if(inZone(glute,p,.16))return 9.0/255.0;
  // Abdominal wall and lateral obliques, below the chest, above the groin:
  // a shield that narrows toward the groin and rounds at both ends.
  float core=max(zoneShape(vec2(x/(.112+.05*smoothstep(.08,.36,p.y)),(p.y-.255)/.155)),
   1.0+(.012-p.z)/.05);
  if(inZone(core,p,.14))return 10.0/255.0;
  // The box fields below test a point displaced by the grain within ±.02, so
  // their cuts dissolve over the same band as the zone rims.
  vec3 s=p+.02*(2.0*vec3(zoneGrain(p.zxy),zoneGrain(p.yzx),zoneGrain(p.zyx))-1.0);
  float sx=abs(s.x);
  // Both lower arms, between elbow and wrist; hands and upper arms excluded.
  if(s.y>.035&&s.y<.305&&sx>.335&&sx<.515)return 11.0/255.0;
  // The hip fields below claim only surface the source masks leave unpainted,
  // so the painted quads and hamstrings keep the thigh at every angle.
  if(original>.5/255.0)return original;
  // Lateral hip, iliac crest to greater trochanter, beside the pelvis.
  if(s.y>-.07&&s.y<.17&&sx>(.158-.20*s.y)&&sx<.25&&s.z>-.06&&s.z<.05)return 13.0/255.0;
  // Medial proximal thigh, groin toward mid-thigh, front and back.
  if(s.y>-.32&&s.y<-.02&&sx>.03&&sx<(.075+.14*(s.y+.32))&&s.z>-.08&&s.z<.10)return 12.0/255.0;
  return original;
 }`;
