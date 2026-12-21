#!/usr/bin/env python3
"""BloodStains' source made lighter (scripts/build-bloodstains.sh):

    scripts/bloodstains-patch.py SRC_DIR

It painted every wound of everyone hit again ten times a second for FlowTime
(8 s), each texel through four noises, so an explosion among a few people
(six wounds each) took the game to 2 to 5 frames per second until it ended.
- A wound is painted again when it has grown by a tenth (a drip: by a
  twentieth of its run) and when it ends, not each time: it grows by half in
  its first second and hardly after the third.
- All of it within 1.5 ms a frame, whose wounds are longest due first; the
  rest waits for the next frame. A new wound is painted the same way, the
  frame it is made or soon after, not six at once for each person.
- Texels out of a wound's reach are left before the noises, texels blood
  covers already too (its texture is opaque there); the triangles' middles
  and sizes are worked out once for a pose, not for each wound.
- The texture's colours come from a table of the 256 amounts of blood.
Where blood can be, its shapes and its colours are as they were.
Every change must be found exactly once, so another version of it says so.
"""
import pathlib
import sys

p = pathlib.Path(sys.argv[1]) / 'src/main.cpp'
s = p.read_text(encoding='utf-8').replace('\r\n', '\n')


def change(old, new):
    global s
    if s.count(old) != 1:
        sys.exit(f'bloodstains-patch: found {s.count(old)} times, not once: {old[:70]!r}')
    s = s.replace(old, new)


change('''    std::vector<RpAtomic*> atoms; std::vector<std::vector<RwV3d>> pos;
''', '''    std::vector<RpAtomic*> atoms; std::vector<std::vector<RwV3d>> pos;
    struct Ball { float x, y, z, r; };
    mutable std::vector<std::vector<Ball>> balls; // each triangle's middle and reach, when first asked for
    const std::vector<Ball>& Balls(size_t a) const {
        if (balls.size() != atoms.size()) balls.assign(atoms.size(), {});
        auto& b = balls[a];
        RpGeometry* g = atoms[a]->geometry;
        if ((int)b.size() == g->numTriangles) return b;
        b.resize(g->numTriangles);
        for (int t = 0; t < g->numTriangles; t++) {
            const RpTriangle& tr = g->triangles[t];
            const RwV3d &p0 = pos[a][tr.vertIndex[0]], &p1 = pos[a][tr.vertIndex[1]], &p2 = pos[a][tr.vertIndex[2]];
            float x = (p0.x + p1.x + p2.x) / 3.0f, y = (p0.y + p1.y + p2.y) / 3.0f, z = (p0.z + p1.z + p2.z) / 3.0f;
            auto d2 = [&](const RwV3d& q) { float dx = q.x - x, dy = q.y - y, dz = q.z - z; return dx * dx + dy * dy + dz * dz; };
            b[t] = { x, y, z, sqrtf(std::max({ d2(p0), d2(p1), d2(p2) })) };
        }
        return b;
    }
''')
change('''        atoms = Atomics(clump); pos.assign(atoms.size(), {});
''', '''        atoms = Atomics(clump); pos.assign(atoms.size(), {}); balls.clear();
''')

change('''    int nd; float dripLat[6], dripLen[6], dripWid[6];
    unsigned seed;
''', '''    int nd; float dripLat[6], dripLen[6], dripWid[6];
    unsigned seed;
    float paintedR, paintedRun; // its radius and its drips' run as last painted (0: not yet)
''')
change('float nextUpdate = 0; int woundCount = 0;', 'float nextUpdate = 0; size_t cursor = 0; int woundCount = 0;')

change('''static void Release(PedBlood& pb) {''', '''static struct { CPed* ped = nullptr; unsigned ms = 0; Pose pose; } g_pose;
static const Pose* PoseOf(CPed* ped) {
    unsigned ms = CTimer::m_snTimeInMilliseconds;
    if (g_pose.ped == ped && g_pose.ms == ms) return &g_pose.pose;
    g_pose.ped = nullptr;
    if (!g_pose.pose.Build(ped)) return nullptr;
    g_pose.ped = ped; g_pose.ms = ms;
    return &g_pose.pose;
}

static void Release(PedBlood& pb) {''')
change('''static void Forget(CPed* p) { auto''', '''static void Forget(CPed* p) { if (g_pose.ped == p) g_pose.ped = nullptr; auto''')
change('''static void ForgetAll() { for''', '''static void ForgetAll() { g_pose.ped = nullptr; for''')

change('''    void At(const CVector& p, float& blood, float& hole) const {
        CVector d = p - h; // cuts measure distance to a line, holes to a point
        if (halfLen > 0) d -= axis * std::clamp(Dot_(d, axis), -halfLen, halfLen);
        float dist = d.Magnitude();
''', '''    void At(const CVector& p, float& blood, float& hole) const {
        CVector d = p - h; // cuts measure distance to a line, holes to a point
        if (halfLen > 0) d -= axis * std::clamp(Dot_(d, axis), -halfLen, halfLen);
        float d2 = Dot_(d, d), far_ = std::max(r * 1.3f, holeR); // (edge, below, is 1.3 r at most)
        if (nd == 0 && d2 >= far_ * far_) { blood = hole = 0; return; }
        float dist = sqrtf(d2);
''')
change('''        float n1 = Noise(p.x * 60, p.y * 60, p.z * 60);
        float edge = r * (0.55f + 0.35f * Noise(p.x * 14, p.y * 14, p.z * 14) + 0.4f * n1); // splotchy at large sizes too
        float v = (1 - Smooth(edge * 0.5f, edge, dist)) * (0.75f + 0.25f * Noise(p.x * 140, p.y * 140, p.z * 140));
''', '''        float v = 0;
        if (dist < r * 1.3f) {
            float in = 1; // (within half the smallest edge: all of it)
            if (dist > r * 0.275f) {
                float n1 = Noise(p.x * 60, p.y * 60, p.z * 60);
                float edge = r * (0.55f + 0.35f * Noise(p.x * 14, p.y * 14, p.z * 14) + 0.4f * n1); // splotchy at large sizes too
                in = 1 - Smooth(edge * 0.5f, edge, dist);
            }
            if (in > 0) v = in * (0.75f + 0.25f * Noise(p.x * 140, p.y * 140, p.z * 140));
        }
''')
change('''        b0 = std::max(b0, 0.0f); b1 = std::max(b1, 0.0f); b2 = std::max(b2, 0.0f);
''', '''        int tx = ((x % W) + W) % W, ty = ((y % S) + S) % S;
        uint8_t* d = &mk.pix[(ty * W + tx) * 2];
        if (d[0] >= 224 && w.holeR <= 0) continue; // covered: opaque from 141 on (UploadMask)
        b0 = std::max(b0, 0.0f); b1 = std::max(b1, 0.0f); b2 = std::max(b2, 0.0f);
''')
change('''        int tx = ((x % W) + W) % W, ty = ((y % S) + S) % S;
        float jitter''', '''        float jitter''')
change('''        uint8_t* d = &mk.pix[(ty * W + tx) * 2];
        d[0] = std::max<uint8_t>(d[0], (uint8_t)(std::min(bl * jitter, 1.0f) * 255));
        d[1] = std::max<uint8_t>(d[1], (uint8_t)(ho * 255));
        any = true;
''', '''        uint8_t v0 = (uint8_t)(std::min(bl * jitter, 1.0f) * 255), v1 = (uint8_t)(ho * 255);
        if (v0 > d[0]) { d[0] = v0; any = true; } // (the texture is made again only for what changed)
        if (v1 > d[1]) { d[1] = v1; any = true; }
''')

change('''        for (int t = 0; t < g->numTriangles; t++) {
            const RpTriangle& tr = g->triangles[t];
            CVector P[3] = { V(pose.pos[a][tr.vertIndex[0]]), V(pose.pos[a][tr.vertIndex[1]]), V(pose.pos[a][tr.vertIndex[2]]) };
            CVector c = (P[0] + P[1] + P[2]) / 3.0f;
            float rad = std::max({ (P[0] - c).Magnitude(), (P[1] - c).Magnitude(), (P[2] - c).Magnitude() });
            if ((c - w.h).Magnitude() - rad > reach) continue;
''', '''        const auto& balls = pose.Balls(a);
        for (int t = 0; t < g->numTriangles; t++) {
            const Pose::Ball& b = balls[t];
            float dx = b.x - w.h.x, dy = b.y - w.h.y, dz = b.z - w.h.z, far_ = reach + b.r;
            if (dx * dx + dy * dy + dz * dz > far_ * far_) continue;
            const RpTriangle& tr = g->triangles[t];
            CVector P[3] = { V(pose.pos[a][tr.vertIndex[0]]), V(pose.pos[a][tr.vertIndex[1]]), V(pose.pos[a][tr.vertIndex[2]]) };
''')
change('''static int PaintWound(PedBlood& pb, const ActiveWound& aw, const Pose& pose, float age) {
    WoundShape w;
    if (!ShapeOf(aw, pose, age, w)) return 0;
''', '''static int PaintWound(PedBlood& pb, ActiveWound& aw, const Pose& pose, float age) {
    WoundShape w;
    if (!ShapeOf(aw, pose, age, w)) return 0;
    float run = aw.nd ? 1 - expf(-age * 3.0f / cfg.flowTime) : 0;
    if (aw.paintedR > 0 && w.r < aw.paintedR * 1.1f && run < aw.paintedRun + 0.05f &&
        !(age >= cfg.flowTime && (w.r > aw.paintedR * 1.01f || run > aw.paintedRun + 0.01f))) return 0;
    aw.paintedR = std::max(aw.paintedR, w.r); aw.paintedRun = run;
''')

change('''    Pose pose;
    if (!pose.Build(ped)) { if (cfg.log) LOG("%s ped %p model %d: no skinned mesh, skipped", why, ped, ped->m_nModelIndex); return false; }
''', '''    const Pose* posed = PoseOf(ped);
    if (!posed) { if (cfg.log) LOG("%s ped %p model %d: no skinned mesh, skipped", why, ped, ped->m_nModelIndex); return false; }
    const Pose& pose = *posed;
''')
change('''    int painted = PaintWound(pb, aw, pose, 0.0f);
    pb.wounds.push_back(aw); // keeps spreading for FlowTime seconds
    if (pb.wounds.size() > 24) pb.wounds.erase(pb.wounds.begin());
''', '''    int painted = 1; // (by UpdateWounds, this frame or soon after)
    pb.nextUpdate = std::min(pb.nextUpdate, Now());
    pb.wounds.push_back(aw); // keeps spreading for FlowTime seconds
    if (pb.wounds.size() > 24) { pb.wounds.erase(pb.wounds.begin()); if (pb.cursor) pb.cursor--; }
''')
change('''// Grows live wounds ~10 times a second.
static void UpdateWounds() {
    float now = Now();
    for (auto& kv : g_peds) {
        PedBlood& pb = kv.second;
        if (pb.wounds.empty() || now < pb.nextUpdate) continue;
        pb.nextUpdate = now + 0.1f;
        Pose pose;
        if (!pose.Build(kv.first)) continue;
        for (auto& aw : pb.wounds) PaintWound(pb, aw, pose, std::min(now - aw.born, cfg.flowTime));
        pb.wounds.erase(std::remove_if(pb.wounds.begin(), pb.wounds.end(), [&](const ActiveWound& aw) {
            return now - aw.born >= cfg.flowTime || pose.Index(aw.atomic) < 0; }), pb.wounds.end());
    }
}
''', '''// Grows live wounds ~10 times a second, at most 1.5 ms of it a frame: whose turn is longest due first, the
// rest in the frames after.
static double Ms() {
    static LARGE_INTEGER f; if (!f.QuadPart) QueryPerformanceFrequency(&f);
    LARGE_INTEGER t; QueryPerformanceCounter(&t);
    return t.QuadPart * 1000.0 / f.QuadPart;
}
static void UpdateWounds() {
    float now = Now();
    static std::vector<std::pair<float, CPed*>> due; due.clear();
    for (auto& kv : g_peds) if (!kv.second.wounds.empty() && now >= kv.second.nextUpdate) due.push_back({ kv.second.nextUpdate, kv.first });
    if (due.empty()) return;
    std::sort(due.begin(), due.end());
    const double until = Ms() + 1.5;
    for (auto& d : due) {
        PedBlood& pb = g_peds[d.second];
        const Pose* posed = PoseOf(d.second);
        if (!posed) { pb.nextUpdate = now + 0.1f; continue; }
        const Pose& pose = *posed;
        while (pb.cursor < pb.wounds.size()) {
            ActiveWound& aw = pb.wounds[pb.cursor++];
            PaintWound(pb, aw, pose, std::min(now - aw.born, cfg.flowTime));
            if (Ms() >= until) break;
        }
        if (pb.cursor < pb.wounds.size()) return; // the rest of this one's first, next frame
        pb.cursor = 0; pb.nextUpdate = now + 0.1f;
        pb.wounds.erase(std::remove_if(pb.wounds.begin(), pb.wounds.end(), [&](const ActiveWound& aw) {
            return now - aw.born >= cfg.flowTime || pose.Index(aw.atomic) < 0; }), pb.wounds.end());
        if (Ms() >= until) return;
    }
}
''')

change('''    for (int y = 0; y < S; y++) {
        RwUInt8* row = px + y * r->stride;
        const uint8_t* src = &m.pix[y * S * 2 * 2];
        for (int x = 0; x < S * 2; x++) {
            float bl = src[x * 2] / 255.0f;
            float a = Smooth(0.35f, 0.55f, bl) * 0.93f;
            float thick = 1.2f - 0.5f * bl; // thicker = darker
            float c[3];
            for (int k = 0; k < 3; k++) c[k] = std::clamp(bc[k] * thick, 0.0f, 1.0f);
            RwUInt8* d = row + x * 4; // BGRA
            d[0] = (RwUInt8)(c[2] * 255); d[1] = (RwUInt8)(c[1] * 255); d[2] = (RwUInt8)(c[0] * 255); d[3] = (RwUInt8)(a * 255);
        }
    }
''', '''    uint32_t table[256]; // BGRA for each amount of blood
    for (int i = 0; i < 256; i++) {
        float bl = i / 255.0f;
        float a = Smooth(0.35f, 0.55f, bl) * 0.93f;
        float thick = 1.2f - 0.5f * bl; // thicker = darker
        float c[3];
        for (int k = 0; k < 3; k++) c[k] = std::clamp(bc[k] * thick, 0.0f, 1.0f);
        table[i] = (uint32_t)(c[2] * 255) | (uint32_t)(c[1] * 255) << 8 | (uint32_t)(c[0] * 255) << 16 | (uint32_t)(a * 255) << 24;
    }
    for (int y = 0; y < S; y++) {
        uint32_t* row = (uint32_t*)(px + y * r->stride);
        const uint8_t* src = &m.pix[y * S * 2 * 2];
        for (int x = 0; x < S * 2; x++) row[x] = table[src[x * 2]];
    }
''')
p.write_text(s, encoding='utf-8')
