# nod. 로고 윤곽선 생성: python3 gen_logo.py InterDisplay-ExtraBold.ttf <출력폴더>
# 글꼴: Inter 4.1 (SIL OFL 1.1) https://github.com/rsms/inter
import sys, json
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.recordingPen import RecordingPen
from fontTools.pens.transformPen import TransformPen
font = TTFont(sys.argv[1]); out = sys.argv[2]
gs = font.getGlyphSet(); cmap = font.getBestCmap()
upm = font['head'].unitsPerEm
asc = font['hhea'].ascent
track = -0.025*upm
def glyphs(text):
    x=0; res=[]
    for i,ch in enumerate(text):
        g=cmap[ord(ch)]; res.append((ch,g,x)); x+=gs[g].width + (track if i<len(text)-1 else 0)
    return res, x
def build(text):
    gl, w = glyphs(text)
    # bounds
    from fontTools.pens.boundsPen import BoundsPen
    paths=[]; rec=[]
    minx=miny=1e9; maxx=maxy=-1e9
    for ch,g,x in gl:
        bp=BoundsPen(gs); tp=TransformPen(bp,(1,0,0,1,x,0)); gs[g].draw(tp)
        b=bp.bounds; minx=min(minx,b[0]);miny=min(miny,b[1]);maxx=max(maxx,b[2]);maxy=max(maxy,b[3])
    for ch,g,x in gl:
        sp=SVGPathPen(gs); tp=TransformPen(sp,(1,0,0,-1,x-minx,maxy)); gs[g].draw(tp)
        rp=RecordingPen(); tp=TransformPen(rp,(1,0,0,-1,x-minx,maxy)); gs[g].draw(tp)
        paths.append((ch,sp.getCommands())); rec.append((ch,rp.value))
    return paths, rec, maxx-minx, maxy-miny
paths, rec, W, H = build("nod.")
pad = 0
def svg(fg, dot, bg=None):
    s=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W:.0f} {H:.0f}" width="{W/10:.0f}" height="{H/10:.0f}" role="img" aria-label="nod.">'
    if bg: s+=f'<rect width="100%" height="100%" fill="{bg}"/>'
    word=''.join(p for ch,p in paths if ch!='.'); d=[p for ch,p in paths if ch=='.'][0]
    s+=f'<path fill="{fg}" d="{word}"/><path fill="{dot}" d="{d}"/></svg>'
    return s
open(f'{out}/nod-logo.svg','w').write(svg('#0A0A0A','#D7191F'))
open(f'{out}/nod-logo-inverse.svg','w').write(svg('#FFFFFF','#FF3B3B'))
# app icon: "n." centered in 1024 square
p2, r2, W2, H2 = build("n.")
S=1024; scale=0.56*S/W2
tx=(S-W2*scale)/2; ty=(S-H2*scale)/2
word=''.join(p for ch,p in p2 if ch!='.'); d=[p for ch,p in p2 if ch=='.'][0]
icon=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {S} {S}" width="{S}" height="{S}" role="img" aria-label="nod."><rect width="{S}" height="{S}" fill="#0A0A0A"/><g transform="translate({tx:.1f} {ty:.1f}) scale({scale:.5f})"><path fill="#FFFFFF" d="{word}"/><path fill="#FF3B3B" d="{d}"/></g></svg>'
open(f'{out}/nod-app-icon.svg','w').write(icon)
# Dart path code for the wordmark, normalized to height 1.0
def dart(rec,W,H,name):
    lines=[]
    for ch,ops in rec:
        var = 'dot' if ch=='.' else 'word'
        for op,args in ops:
            pts=[f'{a[0]/H:.4f}, {a[1]/H:.4f}' for a in args]
            if op=='moveTo': lines.append((var,f'..moveTo({pts[0]})'))
            elif op=='lineTo': lines.append((var,f'..lineTo({pts[0]})'))
            elif op=='qCurveTo':
                # expand implied on-curve points
                a=args
                for i in range(len(a)-1):
                    c=a[i]
                    e=a[i+1] if i==len(a)-2 else ((a[i][0]+a[i+1][0])/2,(a[i][1]+a[i+1][1])/2)
                    lines.append((var,f'..quadraticBezierTo({c[0]/H:.4f}, {c[1]/H:.4f}, {e[0]/H:.4f}, {e[1]/H:.4f})'))
            elif op=='curveTo':
                a=args; lines.append((var,f'..cubicTo({a[0][0]/H:.4f}, {a[0][1]/H:.4f}, {a[1][0]/H:.4f}, {a[1][1]/H:.4f}, {a[2][0]/H:.4f}, {a[2][1]/H:.4f})'))
            elif op=='closePath': lines.append((var,'..close()'))
            else: raise Exception(op)
    w='\n'.join('      '+l for v,l in lines if v=='word'); d='\n'.join('      '+l for v,l in lines if v=='dot')
    return W/H, w, d
ar,w,d = dart(rec,W,H,'nod')
ar2,w2,d2 = dart(r2,W2,H2,'n')
json.dump({'ar':ar,'w':w,'d':d,'ar2':ar2,'w2':w2,'d2':d2},open(f'{out}/dart.json','w'))
print(W,H,ar, W2,H2)
