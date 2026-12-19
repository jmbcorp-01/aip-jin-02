"""방 한 종류: prims.json(시안의 가구 배치) → 블렌더 모델 → Cycles 빛 굽기 → glTF(JSON).
사용: python room.py <type> [preview]"""
import bpy, bmesh, math, random, sys, os, json, struct, base64
from mathutils import Vector, Matrix
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TYPE = sys.argv[1]; PREVIEW = len(sys.argv) > 2 and sys.argv[2] == 'preview'
DATA = json.load(open(os.environ.get('PRIMS', HERE + '/prims.json')))[TYPE]
OUT = HERE + '/out/'; os.makedirs(OUT, exist_ok=True)
W, D = DATA['W'], DATA['D']
RES = 2048 if W > 4 else 1536
SAMPLES = int(os.environ.get('SAMPLES', '96'))
F, H, LOW, TH = 0.08, 2.6, 0.3, 0.12
random.seed(hash(TYPE) % 1000)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'; scene.cycles.device = 'CPU'; scene.cycles.samples = SAMPLES
scene.view_settings.view_transform = 'Standard'

C3 = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))  # three → blender
def lin(h):
    h = h.lstrip('#'); c = [int(h[i:i+2], 16) / 255 for i in (0, 2, 4)]
    return [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c] + [1]

# ---------- 재질 ----------
MATS = {}
def mat_plain(key, hexc, noise=0.0, scale=40.0, rough=0.8):
    if key in MATS: return MATS[key]
    m = bpy.data.materials.new(key); nt = m.node_tree if m.node_tree else None
    m.use_nodes = True; nt = m.node_tree; b = nt.nodes['Principled BSDF']; b.inputs['Roughness'].default_value = rough
    if noise > 0:
        tc = nt.nodes.new('ShaderNodeTexCoord'); nz = nt.nodes.new('ShaderNodeTexNoise')
        nz.inputs['Scale'].default_value = scale; nz.inputs['Detail'].default_value = 8
        nt.links.new(tc.outputs['Object'], nz.inputs['Vector'])
        mix = nt.nodes.new('ShaderNodeMix'); mix.data_type = 'RGBA'
        c = lin(hexc); d = [max(0, v * (1 - noise)) for v in c[:3]] + [1]
        mix.inputs['A'].default_value = d; mix.inputs['B'].default_value = c
        nt.links.new(nz.outputs['Fac'], mix.inputs['Factor']); nt.links.new(mix.outputs['Result'], b.inputs['Base Color'])
    else:
        b.inputs['Base Color'].default_value = lin(hexc)
    MATS[key] = m; return m

def mat_brick(key, c1, c2, mortar, bw, rh, msize, offset, grain=0.0, bright=0.0):
    if key in MATS: return MATS[key]
    m = bpy.data.materials.new(key); m.use_nodes = True; nt = m.node_tree; b = nt.nodes['Principled BSDF']
    tc = nt.nodes.new('ShaderNodeTexCoord')
    br = nt.nodes.new('ShaderNodeTexBrick'); br.inputs['Scale'].default_value = 1.0
    br.inputs['Mortar Size'].default_value = msize; br.inputs['Mortar Smooth'].default_value = 0.2
    br.offset = offset; br.inputs['Brick Width'].default_value = bw; br.inputs['Row Height'].default_value = rh
    br.inputs['Color1'].default_value = lin(c1); br.inputs['Color2'].default_value = lin(c2); br.inputs['Mortar'].default_value = lin(mortar)
    nt.links.new(tc.outputs['Object'], br.inputs['Vector'])
    out = br.outputs['Color']
    if grain:
        mp2 = nt.nodes.new('ShaderNodeMapping'); mp2.inputs['Scale'].default_value = (0.6, 30.0, 1.0)
        nt.links.new(tc.outputs['Object'], mp2.inputs['Vector'])
        nz = nt.nodes.new('ShaderNodeTexNoise'); nz.inputs['Scale'].default_value = 3.0; nz.inputs['Detail'].default_value = 10
        nt.links.new(mp2.outputs['Vector'], nz.inputs['Vector'])
        mix = nt.nodes.new('ShaderNodeMix'); mix.data_type = 'RGBA'; mix.blend_type = 'MULTIPLY'; mix.inputs['Factor'].default_value = grain
        nt.links.new(out, mix.inputs['A']); nt.links.new(nz.outputs['Color'], mix.inputs['B']); out = mix.outputs['Result']
    if bright:
        bc = nt.nodes.new('ShaderNodeBrightContrast'); bc.inputs['Bright'].default_value = bright
        nt.links.new(out, bc.inputs['Color']); out = bc.outputs['Color']
    nt.links.new(out, b.inputs['Base Color'])
    MATS[key] = m; return m

FLOORS = {
    'wood': lambda: mat_brick('f_wood', '#c2a487', '#ab8d70', '#6e5a47', 1.25, 0.19, 0.0025, 0.37, 0.3, 0.07),
    'tile': lambda: mat_brick('f_tile', '#cfcfd3', '#c7c7cb', '#a6a6aa', 0.6, 0.6, 0.005, 0.0),
    'carpet': lambda: mat_plain('f_carpet', '#a2a4a8', 0.18, 260),
    'conc': lambda: mat_plain('f_conc', '#c6c6c8', 0.12, 9),
}
SOFT = {'fabric', 'fabricD', 'cush', 'linen', 'pill2', 'ott'}
NOISE = {'fabric': (0.12, 220), 'fabricD': (0.12, 220), 'cush': (0.12, 220), 'linen': (0.08, 180), 'pill2': (0.12, 200), 'ott': (0.1, 220),
         'rug': (0.1, 300), 'rugk': (0.1, 300), 'oak': (0.15, 30), 'walnut': (0.15, 30), 'wood': (0.15, 30), 'card': (0.1, 60), 'pot': (0.06, 50),
         'leaf': (0.25, 30), 'leaf2': (0.25, 30), 'shirt': (0.08, 180), 'conc': (0.12, 9), 'carpet': (0.18, 260)}
TONE = {'oak': '#bb9a76', 'walnut': '#6b5441', 'fabric': '#a2a2a6', 'fabricD': '#58585d', 'white': '#f5f4f1', 'black': '#141416',
        'screen': '#22262e', 'metal': '#b6b8bb', 'chrome': '#d4d5d8', 'ceramic': '#f8f8f6', 'water': '#dfe8ec', 'sky': '#e3ecf2'}
def mat_for(key, col):
    if key is None: key = 'x' + col
    n, s = NOISE.get(key, (0.03, 40))
    return mat_plain('m_' + key, TONE.get(key, col), n, s)

OBJS, GLASS = [], []
def finish(name, bm, mat, M4, bevel=0.0, seg=3, subsurf=0, group='base'):
    bm.transform(C3 @ M4)
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me); scene.collection.objects.link(ob); ob.data.materials.append(mat)
    if bevel > 0.002:
        md = ob.modifiers.new('bev', 'BEVEL'); md.width = bevel; md.segments = seg; md.limit_method = 'ANGLE'
    if subsurf:
        md = ob.modifiers.new('sub', 'SUBSURF'); md.levels = subsurf; md.render_levels = subsurf
    for p in me.polygons: p.use_smooth = bevel > 0.002 or subsurf > 0
    ob['group'] = group; OBJS.append(ob); return ob

def mk_box(w, h, d, M4, mat, r=0.01, subsurf=0, group='base', name='box'):
    bm = bmesh.new(); bmesh.ops.create_cube(bm, size=1); bmesh.ops.scale(bm, vec=(w, h, d), verts=bm.verts)
    r = max(0.0, min(r, w / 2.05, h / 2.05, d / 2.05))
    return finish(name, bm, mat, M4, r, 4 if r > 0.04 else 3, subsurf, group)

def mk_cyl(rt, rb, h, M4, mat, seg=48, group='base', name='cyl'):
    bm = bmesh.new(); bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=max(seg, 32), radius1=rb, radius2=rt, depth=h)
    bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(-math.pi / 2, 3, 'X'))
    return finish(name, bm, mat, M4, min(0.006, h / 3, max(rt, rb) / 3), 2, 0, group)

def mk_sph(r, M4, mat, jitter=0.0, sub=3, rot=None, group='base', name='sph'):
    bm = bmesh.new(); bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=r)
    for v in bm.verts:
        if jitter: v.co += v.normal * (random.random() - 0.5) * jitter * r
    if rot is not None: bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=rot)
    ob = finish(name, bm, mat, M4, 0, 0, 0, group)
    for p in ob.data.polygons: p.use_smooth = True
    return ob

def Tm(x, y, z, ry=0.0, sx=1, sy=1, sz=1):  # three 행렬
    return Matrix.Translation((x, y, z)) @ Matrix.Rotation(ry, 4, 'Y') @ Matrix.Diagonal((sx, sy, sz, 1))

# ---------- 식물 ----------
PLANT_N = [0]
def plant(x, z, s):
    kind = 'fig' if PLANT_N[0] % 2 == 0 else 'palm'; PLANT_N[0] += 1
    pot, char, wal = mat_for('pot', '#d8d3cc'), mat_for('char', '#2c2c30'), mat_for('walnut', '#6b5441')
    mk_cyl(0.17 * s, 0.13 * s, 0.36 * s, Tm(x, 0.18 * s, z), pot)
    mk_cyl(0.158 * s, 0.158 * s, 0.01, Tm(x, 0.34 * s, z), char)
    top = 1.05 if kind == 'fig' else 0.72
    mk_cyl(0.012 * s, 0.01 * s, (top - 0.3) * s, Tm(x, 0.3 * s + (top - 0.3) * s / 2, z), wal, 8)
    n = 34 if kind == 'fig' else 26
    for i in range(n):
        t = i / n; yy = 0.45 + t * (top - 0.4) + random.random() * 0.05
        a = i * 2.39996 + random.random() * 0.3; rr = (0.05 + (1 - t) * 0.14 + random.random() * 0.04) * s
        Lw = (0.075 if kind == 'fig' else 0.045) * s; Ll = (0.15 if kind == 'fig' else 0.17) * s
        # three 공간: 잎은 xz 평면에 납작, 바깥으로 기울기
        rot = Matrix.Rotation(-a, 3, 'Y') @ Matrix.Rotation(0.5 + random.random() * 0.6, 3, 'Z') @ Matrix.Diagonal((Ll, 0.012 * s, Lw))
        mk_sph(1.0, Tm(x + math.cos(a) * rr, yy * s, z + math.sin(a) * rr), mat_for('leaf' if i % 3 else 'leaf2', '#6c7f62'), 0, 2, rot)

# ---------- 벽걸이 판정 ----------
def group_of(p, M4, half):
    if p['k'] == 'plant': return 'base'
    corners = [M4 @ Vector((sx * half[0], sy * half[1], sz * half[2])) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    xs, ys, zs = [c.x for c in corners], [c.y for c in corners], [c.z for c in corners]
    if min(ys) < 0.6: return 'base'
    if min(zs) < 0.26 and max(zs) - min(zs) < 0.16: return 'wN'
    if min(xs) < 0.26 and max(xs) - min(xs) < 0.16: return 'wW'
    if max(zs) > D - 0.26 and max(zs) - min(zs) < 0.16: return 'wS'
    if max(xs) > W - 0.26 and max(xs) - min(xs) < 0.16: return 'wE'
    return 'base'

# ---------- 방 만들기 ----------
mk_box(W, F, D, Tm(W / 2, F / 2, D / 2), FLOORS[DATA['floor']](), 0.004, name='floor')
for p in DATA['prims']:
    M4 = Matrix([p['m'][0:4], p['m'][4:8], p['m'][8:12], p['m'][12:16]]).transposed()
    if p['k'] == 'plant':
        t = M4.to_translation(); plant(t.x, t.z, p['s']); continue
    if p.get('mat') == 'glass' or (p.get('op', 1) < 1):
        GLASS.append({'k': p['k'], 'w': p.get('w'), 'h': p.get('h'), 'd': p.get('d'), 'm': p['m'], 'col': p['col'], 'op': p['op']}); continue
    mat = mat_for(p.get('mat'), p['col'])
    if p['k'] == 'box':
        g = group_of(p, M4, (p['w'] / 2, p['h'] / 2, p['d'] / 2))
        soft = p.get('mat') in SOFT and p['r'] >= 0.04
        mk_box(p['w'], p['h'], p['d'], M4, mat, max(p['r'], 0.004), 1 if soft else 0, g)
    elif p['k'] == 'cyl':
        g = group_of(p, M4, (max(p['rt'], p['rb']), p['h'] / 2, max(p['rt'], p['rb'])))
        mk_cyl(p['rt'], p['rb'], p['h'], M4, mat, p['seg'], g)
    elif p['k'] == 'sph':
        mk_sph(p['r'], M4, mat)

# 방별 더하기
if TYPE == 'living':
    mk_box(0.55, 0.05, 0.85, Tm(4.95, F + 0.61, 3.28, 0.08), mat_plain('throw', '#c8c1b6', 0.12, 200), 0.02, 1)
    mk_cyl(0.2, 0.2, 0.025, Tm(2.1, F + 0.5125, 3.45), mat_for('oak', '#bb9a76'), 64)
    mk_cyl(0.012, 0.012, 0.5, Tm(2.1, F + 0.25, 3.45), mat_for('char', '#2c2c30'), 12)
    mk_cyl(0.17, 0.15, 0.015, Tm(2.1, F + 0.0075, 3.45), mat_for('char', '#2c2c30'), 48)


def mug(x, y, z, col='#f4f3f0'):
    mk_cyl(0.04, 0.036, 0.09, Tm(x, y + 0.045, z), mat_plain('mug' + col, col, 0.02, 40), 32)
def bowl(x, y, z):
    mk_cyl(0.16, 0.09, 0.07, Tm(x, y + 0.035, z), mat_for('white', '#f5f4f1'), 48)
    for i, c in enumerate(['#c9a24a', '#b8533a', '#9aa45a']):
        a = i * 2.1; mk_sph(0.045, Tm(x + math.cos(a) * 0.06, y + 0.09, z + math.sin(a) * 0.06), mat_plain('fruit' + c, c, 0.05, 20))
ch, wh, oak = mat_for('char', '#2c2c30'), mat_for('white', '#f5f4f1'), mat_for('oak', '#bb9a76')
if TYPE == 'bath':
    mk_cyl(0.2, 0.2, 0.03, Tm(0.34, F + 0.435, 3.2), mat_for('ceramic', '#f8f8f6'), 48)
    for i in range(3): mk_cyl(0.07, 0.07, 0.34, Tm(3.35, F + 0.47 + 0.07, 0.24) @ Matrix.Rotation(math.pi / 2, 4, 'Z') if False else Tm(3.08 + i * 0.16, F + 0.53, 0.28) @ Matrix.Rotation(math.pi / 2, 4, 'X'), mat_plain('towel', '#e6e1d8', 0.1, 180), 32)
    mk_box(0.36, 0.45, 0.36, Tm(3.3, F + 0.225, 3.2), mat_plain('hamper', '#c8bba6', 0.15, 80), 0.04)
    mk_box(0.38, 0.42, 0.04, Tm(1.0, F + 1.05, 0.06), mat_plain('towelh', '#d9d4cb', 0.1, 180), 0.015, 1)
if TYPE == 'kitchen':
    bowl(2.4, F + 0.76, 2.75)
    mk_box(2.0, 0.015, 1.4, Tm(2.4, F + 0.0075, 2.75), mat_plain('krug', '#d7d1c7', 0.1, 300), 0.006)
    mk_box(0.3, 0.02, 0.22, Tm(0.36, F + 0.92, 2.05), oak, 0.006)
    mk_cyl(0.08, 0.09, 0.18, Tm(3.25, F + 1.01, 0.3), mat_for('chrome', '#d4d5d8'), 32)
if TYPE == 'study':
    mk_box(1.5, 0.015, 1.1, Tm(1.25, F + 0.0075, 1.35), mat_plain('srug', '#cfc9bf', 0.1, 300), 0.006)
    mk_cyl(0.15, 0.17, 0.025, Tm(3.55, F + 0.0125, 2.3), ch, 48); mk_cyl(0.01, 0.01, 1.4, Tm(3.55, F + 0.72, 2.3), mat_plain('brass', '#b8a27a'), 16)
    mk_cyl(0.12, 0.2, 0.26, Tm(3.55, F + 1.5, 2.3), mat_plain('shade', '#efebe3', 0.05, 80), 64)
    mug(1.55, F + 0.76, 0.62, '#2c2c30')
if TYPE == 'laundry':
    mk_box(1.2, 0.015, 0.7, Tm(1.0, F + 0.0075, 1.25), mat_plain('lrug', '#d6d1c8', 0.1, 300), 0.006)
if TYPE == 'desk':
    for row in range(2):
        for k in range(4):
            x = 1.1 + k * 1.85; z = 2.65 if row else 1.35
            mk_box(0.42, 0.02, 0.13, Tm(x, F + 0.77, z + (0.06 if row else -0.06)), wh, 0.006)
            mug(x + (0.2 if k % 2 else -0.2), F + 0.76, z + (0.22 if row else -0.22), '#2c2c30' if (k + row) % 2 else '#f4f3f0')
if TYPE == 'pantry':
    for i in range(3): mug(0.85 + i * 0.1, F + 0.91, 0.3, '#f4f3f0')
if TYPE == 'meeting':
    for x in (1.2, 2.0, 2.8):
        mk_box(0.3, 0.012, 0.22, Tm(x, F + 0.775, 1.65), wh, 0.004)

# 굽기 전용 벽 (내보내지 않음): 북·서 높게, 남·동 낮게
wallm = mat_plain('bakewall', '#edebe7', 0.03, 6)
for (w, h, d, x, z) in [(W, H, TH, W / 2, TH / 2), (TH, H, D, TH / 2, D / 2), (W, LOW, TH, W / 2, D - TH / 2), (TH, LOW, D, W - TH / 2, D / 2)]:
    mk_box(w, h, d, Tm(x, F + h / 2, z), wallm, 0.0, group='bake')

# ---------- 빛 ----------
world = bpy.data.worlds.new('w'); scene.world = world; world.use_nodes = True
bg = world.node_tree.nodes['Background']; bg.inputs['Color'].default_value = lin('#eef0f3'); bg.inputs['Strength'].default_value = 0.8
sun_d = bpy.data.lights.new('sun', 'SUN'); sun_d.energy = 2.9; sun_d.angle = math.radians(6); sun_d.color = (1.0, 0.965, 0.93)
sun = bpy.data.objects.new('sun', sun_d); scene.collection.objects.link(sun)
dirv = (C3 @ Vector((14, 22, 10, 0))).to_3d().normalized()
sun.rotation_euler = (-dirv).to_track_quat('-Z', 'Y').to_euler()

if PREVIEW:
    cam_d = bpy.data.cameras.new('cam'); cam_d.lens = 40
    cam = bpy.data.objects.new('cam', cam_d); scene.collection.objects.link(cam); scene.camera = cam
    tgt = (C3 @ Vector((W / 2, 0.5, D / 2, 1))).to_3d(); dv = (C3 @ Vector((1, 1.15, 1.25, 0))).to_3d().normalized()
    cam.location = tgt + dv * (8 + W); cam.rotation_euler = (tgt - cam.location).to_track_quat('-Z', 'Y').to_euler()
    scene.render.resolution_x, scene.render.resolution_y = 900, 640
    scene.cycles.samples = 48; scene.cycles.use_denoising = True
    scene.render.filepath = OUT + TYPE + '_preview.png'; bpy.ops.render.render(write_still=True); sys.exit(0)

# ---------- 묶음별 하나로 ----------
dg = bpy.context.evaluated_depsgraph_get()
mats = list(MATS.values())
groups = {}
for ob in OBJS: groups.setdefault(ob['group'], []).append(ob)
joined = []
for gname, obs in groups.items():
    bm_all = bmesh.new()
    for ob in obs:
        me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg)); me.transform(ob.matrix_world)
        n0 = len(bm_all.faces); bm_all.from_mesh(me); bm_all.faces.ensure_lookup_table()
        mi = mats.index(ob.data.materials[0])
        for f in bm_all.faces[n0:]: f.material_index = mi
        bpy.data.meshes.remove(me)
    me = bpy.data.meshes.new(gname); bm_all.to_mesh(me); bm_all.free()
    for m in mats: me.materials.append(m)
    for u in list(me.uv_layers): me.uv_layers.remove(u)
    me.uv_layers.new(name='lm')
    o = bpy.data.objects.new(gname, me); scene.collection.objects.link(o); joined.append(o)
for ob in OBJS: bpy.data.objects.remove(ob)
export_objs = [o for o in joined if o.name != 'bake']
bpy.ops.object.select_all(action='DESELECT')
for o in export_objs: o.select_set(True)
bpy.context.view_layer.objects.active = export_objs[0]
bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.002, area_weight=0.0, scale_to_bounds=True)
bpy.ops.object.mode_set(mode='OBJECT')

img = bpy.data.images.new('bake', RES, RES, alpha=False, float_buffer=True)
for m in mats:
    n = m.node_tree.nodes.new('ShaderNodeTexImage'); n.image = img; m.node_tree.nodes.active = n
scene.render.bake.margin = 6
bpy.ops.object.bake(type='DIFFUSE', pass_filter={'DIRECT', 'INDIRECT', 'COLOR'}, margin=6)

px = np.empty(RES * RES * 4, dtype=np.float32); img.pixels.foreach_get(px)
rgb = np.clip(px, 0, 1); rgb = np.where(rgb <= 0.0031308, rgb * 12.92, 1.055 * np.power(rgb, 1 / 2.4) - 0.055); rgb[3::4] = 1
png = bpy.data.images.new('baked_' + TYPE, RES, RES, alpha=False); png.pixels.foreach_set(rgb)
png.filepath_raw = OUT + TYPE + '_bake.png'; png.file_format = 'PNG'; png.save()
fm = bpy.data.materials.new('baked'); fm.use_nodes = True
tn = fm.node_tree.nodes.new('ShaderNodeTexImage'); tn.image = png
fm.node_tree.links.new(tn.outputs['Color'], fm.node_tree.nodes['Principled BSDF'].inputs['Base Color'])
for o in export_objs:
    o.data.materials.clear(); o.data.materials.append(fm)
    for p in o.data.polygons: p.material_index = 0
for ob in list(scene.objects):
    if ob not in export_objs: bpy.data.objects.remove(ob)
glb = OUT + TYPE + '.glb'
bpy.ops.export_scene.gltf(filepath=glb, export_format='GLB', export_yup=True, export_image_format='JPEG', export_jpeg_quality=88)
b = open(glb, 'rb').read(); L = struct.unpack('<I', b[12:16])[0]; j = json.loads(b[20:20 + L]); o_ = 20 + L
bl = struct.unpack('<I', b[o_:o_ + 4])[0]
j['buffers'][0]['uri'] = 'data:application/octet-stream;base64,' + base64.b64encode(b[o_ + 8:o_ + 8 + bl]).decode()
j['extras'] = {'glass': GLASS}
open(OUT + TYPE + '.json', 'w').write(json.dumps(j, separators=(',', ':')))
print('done', TYPE, os.path.getsize(OUT + TYPE + '.json'))
