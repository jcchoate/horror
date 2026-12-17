// Clean procedural hard-surface 3D generator for all 6 hospital props.
// Produces v2 binary meshes matched 1:1 with assets/med_atlas.jpg (1536x1024, 3x2 tiles).
//
// Compile & run:
//   clang++ -O3 -std=c++17 tools/build_clean_props.cpp -o /tmp/build_clean_props && /tmp/build_clean_props assets

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

static constexpr float PI = 3.14159265358979323846f;
static constexpr float TILE = 512.0f;
static constexpr float GUTTER = 4.0f;
static constexpr float INNER = 504.0f;
static constexpr float ATLAS_W = 1536.0f;
static constexpr float ATLAS_H = 1024.0f;

struct V3 {
    float x, y, z;
};
static inline V3 operator+(V3 a, V3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline V3 operator-(V3 a, V3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline V3 operator*(V3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
static inline float dot(V3 a, V3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline V3 cross(V3 a, V3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
static inline V3 norm(V3 a) {
    float l = std::sqrt(dot(a, a));
    return l > 1e-7f ? a * (1.0f / l) : V3{0.0f, 1.0f, 0.0f};
}

struct UVRect {
    float u0, v0, u1, v1;
};

struct Vertex {
    float px, py, pz, nx, ny, nz, u, v;
};

struct MeshBuilder {
    int col = 0, row = 0;
    std::vector<Vertex> verts;
    std::vector<uint16_t> tris;
    std::vector<uint8_t> em;

    UVRect tileUV(float lu0, float lv0, float lu1, float lv1) const {
        return {
            (col * TILE + GUTTER + lu0 * INNER) / ATLAS_W,
            (row * TILE + GUTTER + lv0 * INNER) / ATLAS_H,
            (col * TILE + GUTTER + lu1 * INNER) / ATLAS_W,
            (row * TILE + GUTTER + lv1 * INNER) / ATLAS_H
        };
    }

    // Palette swatch 0..15 in bottom v=[0.70..1.00] 8x2 grid (inset cleanly)
    UVRect pal(int idx) const {
        int r = idx / 8;
        int c = idx % 8;
        float u0 = (c + 0.2f) / 8.0f;
        float u1 = (c + 0.8f) / 8.0f;
        float v0 = 0.70f + (r + 0.2f) * 0.15f;
        float v1 = 0.70f + (r + 0.8f) * 0.15f;
        return tileUV(u0, v0, u1, v1);
    }

    uint16_t addVert(V3 p, V3 n, float u, float v) {
        uint16_t id = static_cast<uint16_t>(verts.size());
        verts.push_back({p.x, p.y, p.z, n.x, n.y, n.z, u, v});
        return id;
    }

    // Adds triangle ensuring winding matches outward average normal
    void addTri(uint16_t a, uint16_t b, uint16_t c, uint8_t emissive = 0) {
        V3 pa{verts[a].px, verts[a].py, verts[a].pz};
        V3 pb{verts[b].px, verts[b].py, verts[b].pz};
        V3 pc{verts[c].px, verts[c].py, verts[c].pz};
        V3 na{verts[a].nx, verts[a].ny, verts[a].nz};
        V3 cr = cross(pb - pa, pc - pa);
        if (dot(cr, cr) < 1e-13f) return;
        if (dot(cr, na) < 0.0f) std::swap(b, c);
        tris.push_back(a);
        tris.push_back(b);
        tris.push_back(c);
        em.push_back(emissive);
    }

    // Quad (p0=TL, p1=TR, p2=BR, p3=BL) looking at front face -> UV top-down
    void addQuad(V3 p0, V3 p1, V3 p2, V3 p3, V3 n0, V3 n1, V3 n2, V3 n3,
                 UVRect uv, uint8_t emissive = 0, bool flipU = false) {
        float uL = flipU ? uv.u1 : uv.u0;
        float uR = flipU ? uv.u0 : uv.u1;
        uint16_t a = addVert(p0, n0, uL, uv.v0);
        uint16_t b = addVert(p1, n1, uR, uv.v0);
        uint16_t c = addVert(p2, n2, uR, uv.v1);
        uint16_t d = addVert(p3, n3, uL, uv.v1);
        addTri(a, b, c, emissive);
        addTri(a, c, d, emissive);
    }

    void addFlatQuad(V3 p0, V3 p1, V3 p2, V3 p3, UVRect uv, uint8_t emissive = 0, bool flipU = false) {
        V3 n = norm(cross(p2 - p0, p1 - p0));
        // Ensure p0->p1->p2 follows outward direction
        V3 cr = cross(p1 - p0, p2 - p0);
        n = norm(cr);
        addQuad(p0, p1, p2, p3, n, n, n, n, uv, emissive, flipU);
    }

    // Sharp axis-aligned box with independent UV per face [+X,-X,+Y,-Y,+Z,-Z]
    void addBox(float cx, float cy, float cz, float sx, float sy, float sz,
                UVRect fUV[6], uint8_t emMask = 0) {
        float hx = sx * 0.5f, hy = sy * 0.5f, hz = sz * 0.5f;
        float x0 = cx - hx, x1 = cx + hx, y0 = cy - hy, y1 = cy + hy, z0 = cz - hz, z1 = cz + hz;
        // Game world uses left-handed X-right / Z-forward:
        // +Z front (viewer at +Z looking -Z sees +X on left, -X on right)
        addQuad({x1,y1,z1},{x0,y1,z1},{x0,y0,z1},{x1,y0,z1}, {0,0,1},{0,0,1},{0,0,1},{0,0,1}, fUV[4], (emMask >> 4) & 1);
        // -Z back (viewer at -Z looking +Z sees -X on left, +X on right)
        addQuad({x0,y1,z0},{x1,y1,z0},{x1,y0,z0},{x0,y0,z0}, {0,0,-1},{0,0,-1},{0,0,-1},{0,0,-1}, fUV[5], (emMask >> 5) & 1);
        // +X right (viewer at +X looking -X sees -Z on left, +Z on right)
        addQuad({x1,y1,z0},{x1,y1,z1},{x1,y0,z1},{x1,y0,z0}, {1,0,0},{1,0,0},{1,0,0},{1,0,0}, fUV[0], (emMask >> 0) & 1);
        // -X left (viewer at -X looking +X sees +Z on left, -Z on right)
        addQuad({x0,y1,z1},{x0,y1,z0},{x0,y0,z0},{x0,y0,z1}, {-1,0,0},{-1,0,0},{-1,0,0},{-1,0,0}, fUV[1], (emMask >> 1) & 1);
        // +Y top
        addQuad({x0,y1,z0},{x1,y1,z0},{x1,y1,z1},{x0,y1,z1}, {0,1,0},{0,1,0},{0,1,0},{0,1,0}, fUV[2], (emMask >> 2) & 1);
        // -Y bottom
        addQuad({x0,y0,z1},{x1,y0,z1},{x1,y0,z0},{x0,y0,z0}, {0,-1,0},{0,-1,0},{0,-1,0},{0,-1,0}, fUV[3], (emMask >> 3) & 1);
    }

    void addUniformBox(float cx, float cy, float cz, float sx, float sy, float sz, UVRect uv) {
        UVRect arr[6] = {uv, uv, uv, uv, uv, uv};
        addBox(cx, cy, cz, sx, sy, sz, arr, 0);
    }

    // Smooth chamfered box (beveled 12 edges + 8 corners) for crisp cushions, casings & panels!
    void addChamferBox(float cx, float cy, float cz, float sx, float sy, float sz, float b, UVRect uv) {
        b = std::min({b, sx * 0.42f, sy * 0.42f, sz * 0.42f});
        float hx = sx * 0.5f, hy = sy * 0.5f, hz = sz * 0.5f;
        float ix = hx - b, iy = hy - b, iz = hz - b;
        // 6 main flat inner faces (crisp outward normals)
        addQuad({cx-ix,cy+iy,cz+hz},{cx+ix,cy+iy,cz+hz},{cx+ix,cy-iy,cz+hz},{cx-ix,cy-iy,cz+hz}, {0,0,1},{0,0,1},{0,0,1},{0,0,1}, uv);
        addQuad({cx+ix,cy+iy,cz-hz},{cx-ix,cy+iy,cz-hz},{cx-ix,cy-iy,cz-hz},{cx+ix,cy-iy,cz-hz}, {0,0,-1},{0,0,-1},{0,0,-1},{0,0,-1}, uv);
        addQuad({cx+hx,cy+iy,cz+iz},{cx+hx,cy+iy,cz-iz},{cx+hx,cy-iy,cz-iz},{cx+hx,cy-iy,cz+iz}, {1,0,0},{1,0,0},{1,0,0},{1,0,0}, uv);
        addQuad({cx-hx,cy+iy,cz-iz},{cx-hx,cy+iy,cz+iz},{cx-hx,cy-iy,cz+iz},{cx-hx,cy-iy,cz-iz}, {-1,0,0},{-1,0,0},{-1,0,0},{-1,0,0}, uv);
        addQuad({cx-ix,cy+hy,cz-iz},{cx+ix,cy+hy,cz-iz},{cx+ix,cy+hy,cz+iz},{cx-ix,cy+hy,cz+iz}, {0,1,0},{0,1,0},{0,1,0},{0,1,0}, uv);
        addQuad({cx-ix,cy-hy,cz+iz},{cx+ix,cy-hy,cz+iz},{cx+ix,cy-hy,cz-iz},{cx-ix,cy-hy,cz-iz}, {0,-1,0},{0,-1,0},{0,-1,0},{0,-1,0}, uv);

        // 12 beveled edges (angled 45-deg normals blend highlights smoothly!)
        auto bEdge = [&](V3 a0, V3 a1, V3 b0, V3 b1, V3 na, V3 nb) {
            V3 nA = norm(na * 0.75f + nb * 0.25f);
            V3 nB = norm(na * 0.25f + nb * 0.75f);
            addQuad(a0, a1, b1, b0, nA, nA, nB, nB, uv);
        };
        // Top 4 bevels
        bEdge({cx-ix,cy+hy,cz+iz},{cx+ix,cy+hy,cz+iz},{cx-ix,cy+iy,cz+hz},{cx+ix,cy+iy,cz+hz}, {0,1,0},{0,0,1});
        bEdge({cx+ix,cy+hy,cz-iz},{cx-ix,cy+hy,cz-iz},{cx+ix,cy+iy,cz-hz},{cx-ix,cy+iy,cz-hz}, {0,1,0},{0,0,-1});
        bEdge({cx+ix,cy+hy,cz+iz},{cx+ix,cy+hy,cz-iz},{cx+hx,cy+iy,cz+iz},{cx+hx,cy+iy,cz-iz}, {0,1,0},{1,0,0});
        bEdge({cx-ix,cy+hy,cz-iz},{cx-ix,cy+hy,cz+iz},{cx-hx,cy+iy,cz-iz},{cx-hx,cy+iy,cz+iz}, {0,1,0},{-1,0,0});
        // Bottom 4 bevels
        bEdge({cx-ix,cy-iy,cz+hz},{cx+ix,cy-iy,cz+hz},{cx-ix,cy-hy,cz+iz},{cx+ix,cy-hy,cz+iz}, {0,0,1},{0,-1,0});
        bEdge({cx+ix,cy-iy,cz-hz},{cx-ix,cy-iy,cz-hz},{cx+ix,cy-hy,cz-iz},{cx-ix,cy-hy,cz-iz}, {0,0,-1},{0,-1,0});
        bEdge({cx+hx,cy-iy,cz+iz},{cx+hx,cy-iy,cz-iz},{cx+ix,cy-hy,cz+iz},{cx+ix,cy-hy,cz-iz}, {1,0,0},{0,-1,0});
        bEdge({cx-hx,cy-iy,cz-iz},{cx-hx,cy-iy,cz+iz},{cx-ix,cy-hy,cz-iz},{cx-ix,cy-hy,cz+iz}, {-1,0,0},{0,-1,0});
        // Vertical 4 bevels
        bEdge({cx+ix,cy+iy,cz+hz},{cx+hx,cy+iy,cz+iz},{cx+ix,cy-iy,cz+hz},{cx+hx,cy-iy,cz+iz}, {0,0,1},{1,0,0});
        bEdge({cx-hx,cy+iy,cz+iz},{cx-ix,cy+iy,cz+hz},{cx-hx,cy-iy,cz+iz},{cx-ix,cy-iy,cz+hz}, {-1,0,0},{0,0,1});
        bEdge({cx+hx,cy+iy,cz-iz},{cx+ix,cy+iy,cz-hz},{cx+hx,cy-iy,cz-iz},{cx+ix,cy-iy,cz-hz}, {1,0,0},{0,0,-1});
        bEdge({cx-ix,cy+iy,cz-hz},{cx-hx,cy+iy,cz-iz},{cx-ix,cy-iy,cz-hz},{cx-hx,cy-iy,cz-iz}, {0,0,-1},{-1,0,0});

        // 8 corner bevel triangles
        for (int sx_i : {-1, 1}) {
            for (int sy_i : {-1, 1}) {
                for (int sz_i : {-1, 1}) {
                    V3 px{cx + sx_i * hx, cy + sy_i * iy, cz + sz_i * iz};
                    V3 py{cx + sx_i * ix, cy + sy_i * hy, cz + sz_i * iz};
                    V3 pz{cx + sx_i * ix, cy + sy_i * iy, cz + sz_i * hz};
                    V3 cn = norm({static_cast<float>(sx_i), static_cast<float>(sy_i), static_cast<float>(sz_i)});
                    uint16_t va = addVert(px, cn, uv.u0, uv.v0);
                    uint16_t vb = addVert(py, cn, uv.u1, uv.v0);
                    uint16_t vc = addVert(pz, cn, uv.u1, uv.v1);
                    addTri(va, vb, vc, 0);
                }
            }
        }
    }

    // Oriented frustum/cylinder between p0 and p1 with smooth radial normals & crisp flat caps
    void addCylinder(V3 p0, V3 p1, float r0, float r1, int segs, UVRect uv,
                     bool cap0 = true, bool cap1 = true, uint8_t emSide = 0) {
        V3 ax = norm(p1 - p0);
        V3 ref = std::fabs(ax.y) < 0.9f ? V3{0, 1, 0} : V3{1, 0, 0};
        V3 tx = norm(cross(ref, ax));
        V3 ty = cross(ax, tx);

        float len = std::sqrt(dot(p1 - p0, p1 - p0));
        float dr = r0 - r1;
        std::vector<V3> dirs(segs), nrms(segs);
        for (int i = 0; i < segs; ++i) {
            float a = (2.0f * PI * i) / segs;
            V3 rad = tx * std::cos(a) + ty * std::sin(a);
            dirs[i] = rad;
            nrms[i] = norm(rad * len + ax * dr);
        }

        for (int i = 0; i < segs; ++i) {
            int j = (i + 1) % segs;
            float uA = uv.u0 + (uv.u1 - uv.u0) * (float(i) / segs);
            float uB = uv.u0 + (uv.u1 - uv.u0) * (float(i + 1) / segs);
            V3 b0 = p0 + dirs[i] * r0, b1 = p0 + dirs[j] * r0;
            V3 t0 = p1 + dirs[i] * r1, t1 = p1 + dirs[j] * r1;
            uint16_t ib0 = addVert(b0, nrms[i], uA, uv.v1);
            uint16_t ib1 = addVert(b1, nrms[j], uB, uv.v1);
            uint16_t it0 = addVert(t0, nrms[i], uA, uv.v0);
            uint16_t it1 = addVert(t1, nrms[j], uB, uv.v0);
            addTri(ib0, ib1, it1, emSide);
            addTri(ib0, it1, it0, emSide);
        }

        if (cap0 && r0 > 1e-5f) {
            V3 nb = ax * -1.0f;
            float uc = 0.5f * (uv.u0 + uv.u1), vc = 0.5f * (uv.v0 + uv.v1);
            uint16_t ic = addVert(p0, nb, uc, vc);
            for (int i = 0; i < segs; ++i) {
                int j = (i + 1) % segs;
                uint16_t v1 = addVert(p0 + dirs[j] * r0, nb, uv.u1, vc);
                uint16_t v2 = addVert(p0 + dirs[i] * r0, nb, uv.u0, vc);
                addTri(ic, v1, v2, emSide);
            }
        }
        if (cap1 && r1 > 1e-5f) {
            float uc = 0.5f * (uv.u0 + uv.u1), vc = 0.5f * (uv.v0 + uv.v1);
            uint16_t ic = addVert(p1, ax, uc, vc);
            for (int i = 0; i < segs; ++i) {
                int j = (i + 1) % segs;
                uint16_t v1 = addVert(p1 + dirs[i] * r1, ax, uv.u0, vc);
                uint16_t v2 = addVert(p1 + dirs[j] * r1, ax, uv.u1, vc);
                addTri(ic, v1, v2, emSide);
            }
        }
    }

    // Swept circular tube along a polyline using parallel transport frames (zero twist)
    void addTubePath(const std::vector<V3>& path, float r, int segs, UVRect uv, bool caps = true) {
        if (path.size() < 2) return;
        size_t n = path.size();
        std::vector<V3> tang(n);
        for (size_t i = 0; i < n; ++i) {
            if (i == 0) tang[i] = norm(path[1] - path[0]);
            else if (i + 1 == n) tang[i] = norm(path[n - 1] - path[n - 2]);
            else tang[i] = norm(path[i + 1] - path[i - 1]);
        }
        V3 ref = std::fabs(tang[0].y) < 0.9f ? V3{0, 1, 0} : V3{1, 0, 0};
        V3 bx = norm(cross(ref, tang[0]));
        V3 by = cross(tang[0], bx);

        std::vector<std::vector<uint16_t>> rings(n, std::vector<uint16_t>(segs));
        for (size_t i = 0; i < n; ++i) {
            if (i > 0) {
                bx = norm(bx - tang[i] * dot(bx, tang[i]));
                by = cross(tang[i], bx);
            }
            float vv = uv.v0 + (uv.v1 - uv.v0) * (float(i) / (n - 1));
            for (int s = 0; s < segs; ++s) {
                float a = (2.0f * PI * s) / segs;
                V3 rn = bx * std::cos(a) + by * std::sin(a);
                float uu = uv.u0 + (uv.u1 - uv.u0) * (float(s) / segs);
                rings[i][s] = addVert(path[i] + rn * r, rn, uu, vv);
            }
        }
        for (size_t i = 0; i + 1 < n; ++i) {
            for (int s = 0; s < segs; ++s) {
                int ns = (s + 1) % segs;
                addTri(rings[i][s], rings[i][ns], rings[i + 1][ns]);
                addTri(rings[i][s], rings[i + 1][ns], rings[i + 1][s]);
            }
        }
        if (caps) {
            V3 n0 = tang[0] * -1.0f;
            uint16_t c0 = addVert(path[0], n0, uv.u0, uv.v0);
            for (int s = 0; s < segs; ++s) {
                int ns = (s + 1) % segs;
                V3 pA{verts[rings[0][ns]].px, verts[rings[0][ns]].py, verts[rings[0][ns]].pz};
                V3 pB{verts[rings[0][s]].px, verts[rings[0][s]].py, verts[rings[0][s]].pz};
                uint16_t va = addVert(pA, n0, uv.u1, uv.v0);
                uint16_t vb = addVert(pB, n0, uv.u0, uv.v0);
                addTri(c0, va, vb);
            }
            V3 n1 = tang[n - 1];
            uint16_t c1 = addVert(path[n - 1], n1, uv.u1, uv.v1);
            for (int s = 0; s < segs; ++s) {
                int ns = (s + 1) % segs;
                V3 pA{verts[rings[n - 1][s]].px, verts[rings[n - 1][s]].py, verts[rings[n - 1][s]].pz};
                V3 pB{verts[rings[n - 1][ns]].px, verts[rings[n - 1][ns]].py, verts[rings[n - 1][ns]].pz};
                uint16_t va = addVert(pA, n1, uv.u0, uv.v1);
                uint16_t vb = addVert(pB, n1, uv.u1, uv.v1);
                addTri(c1, va, vb);
            }
        }
    }

    // Swivel hospital caster wheel touching y=0
    void addWheel(float cx, float cz, float r, float w, float forkH, float yaw,
                  UVRect uvFork, UVRect uvTire, UVRect uvHub) {
        float sy = std::sin(yaw), cy = std::cos(yaw);
        V3 ax = {cy, 0.0f, sy};     // Wheel axle direction
        V3 dir = {-sy, 0.0f, cy};   // Rolling forward direction
        float trailing = r * 0.42f;
        V3 wc = {cx - dir.x * trailing, r, cz - dir.z * trailing};

        // Rubber tire cylinder
        addCylinder(wc - ax * (w * 0.5f), wc + ax * (w * 0.5f), r, r, 16, uvTire);
        // Hub cap
        addCylinder(wc - ax * (w * 0.56f), wc + ax * (w * 0.56f), r * 0.52f, r * 0.52f, 12, uvHub);
        // Twin caster fork arms from swivel stem (cx, forkH, cz) down to axle ends
        V3 stemTop = {cx, r + forkH, cz};
        V3 stemMid = {cx, r + forkH * 0.55f, cz};
        addCylinder(stemMid, stemTop, r * 0.36f, r * 0.36f, 10, uvFork);
        addCylinder(wc - ax * (w * 0.65f), stemMid - ax * (w * 0.55f), r * 0.22f, r * 0.28f, 8, uvFork);
        addCylinder(wc + ax * (w * 0.65f), stemMid + ax * (w * 0.55f), r * 0.22f, r * 0.28f, 8, uvFork);
        addBox(cx, r + forkH * 0.58f, cz, r * 0.9f, r * 0.45f, w * 1.45f,
               (UVRect[6]){uvFork, uvFork, uvFork, uvFork, uvFork, uvFork});
    }

    // Revolved closed profile around Z-axis (used for MRI gantry ring & curved reservoir bags)
    void addRevolveZ(V3 center, const std::vector<std::pair<float, float>>& profRZ,
                     int segs, UVRect uv, bool flipNormals = false) {
        // profRZ: pairs of (r >= 0, z_offset) along closed/open profile loop
        size_t m = profRZ.size();
        for (size_t k = 0; k + 1 < m; ++k) {
            float r0 = profRZ[k].first, z0 = profRZ[k].second;
            float r1 = profRZ[k + 1].first, z1 = profRZ[k + 1].second;
            float dr = r1 - r0, dz = z1 - z0;
            float segL = std::sqrt(dr * dr + dz * dz);
            if (segL < 1e-6f) continue;
            // Radial tangent in (r, z) is (dr, dz); outward normal in (r, z) is (dz, -dr)
            float nr = dz / segL, nz = -dr / segL;
            if (flipNormals) { nr = -nr; nz = -nz; }

            float vA = uv.v0 + (uv.v1 - uv.v0) * (float(k) / (m - 1));
            float vB = uv.v0 + (uv.v1 - uv.v0) * (float(k + 1) / (m - 1));

            for (int i = 0; i < segs; ++i) {
                int j = (i + 1) % segs;
                float a0 = (2.0f * PI * i) / segs;
                float a1 = (2.0f * PI * j) / segs;
                float c0 = std::cos(a0), s0 = std::sin(a0);
                float c1 = std::cos(a1), s1 = std::sin(a1);
                float uA = uv.u0 + (uv.u1 - uv.u0) * (float(i) / segs);
                float uB = uv.u0 + (uv.u1 - uv.u0) * (float(i + 1) / segs);

                V3 p00{center.x + r0 * c0, center.y + r0 * s0, center.z + z0};
                V3 p01{center.x + r0 * c1, center.y + r0 * s1, center.z + z0};
                V3 p10{center.x + r1 * c0, center.y + r1 * s0, center.z + z1};
                V3 p11{center.x + r1 * c1, center.y + r1 * s1, center.z + z1};

                V3 n0 = norm({nr * c0, nr * s0, nz});
                V3 n1 = norm({nr * c1, nr * s1, nz});

                uint16_t v00 = addVert(p00, n0, uA, vA);
                uint16_t v01 = addVert(p01, n1, uB, vA);
                uint16_t v10 = addVert(p10, n0, uA, vB);
                uint16_t v11 = addVert(p11, n1, uB, vB);
                addTri(v00, v01, v11);
                addTri(v00, v11, v10);
            }
        }
    }

    // Center X/Z at 0, place lowest point at Y=0, normalize max span to 1.90
    void finalizeAndWrite(const std::string& path, const char* name) {
        if (verts.empty()) return;
        float mnx = 1e9f, mxx = -1e9f, mny = 1e9f, mxy = -1e9f, mnz = 1e9f, mxz = -1e9f;
        for (const auto& v : verts) {
            mnx = std::min(mnx, v.px); mxx = std::max(mxx, v.px);
            mny = std::min(mny, v.py); mxy = std::max(mxy, v.py);
            mnz = std::min(mnz, v.pz); mxz = std::max(mxz, v.pz);
        }
        float span = std::max({mxx - mnx, mxy - mny, mxz - mnz});
        float sc = 1.90f / std::max(span, 1e-5f);
        float cx = 0.5f * (mnx + mxx), cz = 0.5f * (mnz + mxz);
        for (auto& v : verts) {
            v.px = (v.px - cx) * sc;
            v.py = (v.py - mny) * sc;
            v.pz = (v.pz - cz) * sc;
        }
        uint32_t vc = static_cast<uint32_t>(verts.size());
        uint32_t tc = static_cast<uint32_t>(tris.size() / 3);
        FILE* f = std::fopen(path.c_str(), "wb");
        if (!f) { std::fprintf(stderr, "Failed to write %s\n", path.c_str()); return; }
        std::fwrite(&vc, 4, 1, f);
        std::fwrite(&tc, 4, 1, f);
        std::fwrite(verts.data(), sizeof(Vertex), vc, f);
        std::fwrite(tris.data(), sizeof(uint16_t), tris.size(), f);
        std::fwrite(em.data(), sizeof(uint8_t), tc, f);
        std::fclose(f);
        std::printf("%-14s v=%5u  t=%5u  size=[%.3f %.3f %.3f]\n",
                    name, vc, tc, (mxx - mnx) * sc, (mxy - mny) * sc, (mxz - mnz) * sc);
    }
};

// ============================================================================
// 1. Hospital Transport Stretcher (1.90 x 0.83 x 0.83 m, along X)
// ============================================================================
static void buildStretcher(const std::string& dir) {
    MeshBuilder m; m.col = 0; m.row = 0;
    UVRect uWhite = m.pal(0), uDark = m.pal(2), uTire = m.pal(3), uSteel = m.pal(4);
    UVRect uPad = m.tileUV(0.02f, 0.02f, 0.62f, 0.64f);
    UVRect uLbl = m.tileUV(0.67f, 0.04f, 0.98f, 0.28f);

    // 4 large swivel casters (y=0..0.18)
    for (float sx : {-0.76f, 0.76f}) {
        for (float sz : {-0.30f, 0.30f}) {
            m.addWheel(sx, sz, 0.068f, 0.036f, 0.055f, 0.25f, uSteel, uTire, uDark);
        }
    }
    // Lower H-chassis & hydraulic base cover
    m.addChamferBox(0.0f, 0.20f, 0.0f, 1.56f, 0.06f, 0.64f, 0.015f, uDark);
    m.addChamferBox(0.0f, 0.24f, 0.0f, 0.95f, 0.05f, 0.44f, 0.012f, uWhite);
    // Scissor lift X-columns + hydraulic pistons
    for (float sz : {-0.20f, 0.20f}) {
        m.addCylinder({-0.46f, 0.22f, sz}, {0.42f, 0.66f, sz}, 0.022f, 0.022f, 10, uSteel);
        m.addCylinder({0.46f, 0.22f, sz}, {-0.42f, 0.66f, sz}, 0.022f, 0.022f, 10, uSteel);
        m.addCylinder({-0.12f, 0.22f, sz * 0.5f}, {0.18f, 0.62f, sz * 0.5f}, 0.026f, 0.020f, 10, uDark);
    }
    // Deck steel frame + bumper corners + clean flush caution plaque
    m.addChamferBox(0.0f, 0.68f, 0.0f, 1.84f, 0.055f, 0.76f, 0.015f, uWhite);
    m.addFlatQuad({0.46f, 0.702f, 0.382f}, {0.22f, 0.702f, 0.382f}, {0.22f, 0.658f, 0.382f}, {0.46f, 0.658f, 0.382f}, uLbl);
    m.addFlatQuad({0.22f, 0.702f, -0.382f}, {0.46f, 0.702f, -0.382f}, {0.46f, 0.658f, -0.382f}, {0.22f, 0.658f, -0.382f}, uLbl);
    for (float sx : {-0.91f, 0.91f}) {
        for (float sz : {-0.38f, 0.38f}) {
            m.addCylinder({sx, 0.65f, sz}, {sx, 0.71f, sz}, 0.036f, 0.036f, 10, uDark);
        }
    }
    // Contoured beveled blue vinyl mattress pad
    m.addChamferBox(0.0f, 0.765f, 0.0f, 1.76f, 0.115f, 0.69f, 0.028f, uPad);
    // Head & foot tubular push-bars with vertical pickets
    for (float sx : {-0.91f, 0.91f}) {
        m.addTubePath({{sx, 0.68f, -0.34f}, {sx, 0.88f, -0.33f}, {sx, 0.91f, -0.28f},
                       {sx, 0.91f,  0.28f}, {sx, 0.88f,  0.33f}, {sx, 0.68f,  0.34f}}, 0.016f, 10, uWhite);
        m.addTubePath({{sx, 0.91f, -0.22f}, {sx, 0.91f, 0.22f}}, 0.020f, 10, uDark);
        for (float pz : {-0.18f, 0.0f, 0.18f}) {
            m.addCylinder({sx, 0.69f, pz}, {sx, 0.90f, pz}, 0.009f, 0.009f, 8, uSteel);
        }
    }
    // Twin side guard rails with rubber grips
    for (float sz : {-0.405f, 0.405f}) {
        m.addTubePath({{-0.36f, 0.70f, sz}, {-0.36f, 0.87f, sz}, {-0.32f, 0.90f, sz},
                       { 0.32f, 0.90f, sz}, { 0.36f, 0.87f, sz}, { 0.36f, 0.70f, sz}}, 0.014f, 10, uWhite);
        m.addCylinder({-0.22f, 0.90f, sz}, {0.22f, 0.90f, sz}, 0.019f, 0.019f, 10, uDark);
        m.addCylinder({-0.14f, 0.70f, sz}, {-0.14f, 0.89f, sz}, 0.009f, 0.009f, 8, uSteel);
        m.addCylinder({ 0.14f, 0.70f, sz}, { 0.14f, 0.89f, sz}, 0.009f, 0.009f, 8, uSteel);
    }
    m.finalizeAndWrite(dir + "/med_stretcher.bin", "med_stretcher");
}

// ============================================================================
// 2. Clinical MRI Scanner (1.13 x 1.09 x 1.90 m, table at +Z, gantry at -Z)
// ============================================================================
static void buildMri(const std::string& dir) {
    MeshBuilder m; m.col = 1; m.row = 0;
    UVRect uWhite = m.pal(0), uGrey = m.pal(1), uDark = m.pal(2), uSlate = m.pal(7), uBlue = m.pal(8);
    UVRect uShell = m.pal(0);
    UVRect uVents = m.tileUV(0.04f, 0.49f, 0.48f, 0.64f);
    UVRect uCtrl = m.tileUV(0.55f, 0.02f, 0.98f, 0.31f);
    UVRect uWarn = m.tileUV(0.55f, 0.36f, 0.98f, 0.64f);

    // Gantry plinth + outer curved housing around Z axis at (-0.44 Z)
    float gz = -0.44f, gy = 0.56f;
    m.addChamferBox(0.0f, 0.14f, gz, 0.98f, 0.28f, 0.86f, 0.03f, uGrey);
    // Smooth 36-segment revolved gantry magnet drum (clean seamless off-white shell, zero stripe artifacts!)
    std::vector<std::pair<float, float>> prof = {
        {0.250f, -0.42f}, {0.265f, -0.43f}, {0.480f, -0.43f}, {0.545f, -0.37f},
        {0.555f, -0.18f}, {0.555f,  0.18f}, {0.545f,  0.37f}, {0.480f,  0.43f},
        {0.265f,  0.43f}, {0.250f,  0.42f}, {0.250f, -0.42f}
    };
    m.addRevolveZ({0.0f, gy, gz}, prof, 36, uShell);
    // Recessed dark-grey inner bore sleeve + sleek blue ring accent
    std::vector<std::pair<float, float>> boreProf = {
        {0.249f, -0.415f}, {0.249f, 0.415f}
    };
    m.addRevolveZ({0.0f, gy, gz}, boreProf, 36, uGrey, true);
    std::vector<std::pair<float, float>> rimProf = {
        {0.252f, 0.428f}, {0.305f, 0.434f}, {0.315f, 0.430f}, {0.252f, 0.422f}
    };
    m.addRevolveZ({0.0f, gy, gz}, rimProf, 36, uBlue);
    // Side cooling vent panels on left & right gantry plinth
    UVRect ventR[6] = {uVents, uVents, uGrey, uGrey, uGrey, uGrey};
    m.addBox(0.50f, 0.24f, gz, 0.02f, 0.16f, 0.48f, ventR);
    m.addBox(-0.50f, 0.24f, gz, 0.02f, 0.16f, 0.48f, ventR);
    // Top acoustic/cryo cowling
    m.addChamferBox(0.0f, 1.045f, gz, 0.44f, 0.11f, 0.68f, 0.025f, uWhite);

    // Front operator control panels + Yellow magnet danger plaque
    UVRect ctrlF[6] = {uDark, uDark, uDark, uDark, uCtrl, uDark};
    m.addBox(-0.37f, 0.64f, gz + 0.445f, 0.18f, 0.13f, 0.03f, ctrlF);
    UVRect warnF[6] = {uDark, uDark, uDark, uDark, uWarn, uDark};
    m.addBox( 0.37f, 0.64f, gz + 0.445f, 0.17f, 0.12f, 0.03f, warnF);

    // Motorized patient table cantilevered from (+0.45 Z) into the bore
    m.addChamferBox(0.0f, 0.22f, 0.42f, 0.42f, 0.44f, 0.56f, 0.025f, uGrey);
    m.addChamferBox(0.0f, 0.46f, 0.48f, 0.46f, 0.10f, 0.94f, 0.02f, uWhite);
    // Sliding tabletop entering gantry bore
    m.addChamferBox(0.0f, 0.525f, 0.34f, 0.42f, 0.055f, 1.24f, 0.015f, uWhite);
    // Slate patient cushion + head cradle coil
    m.addChamferBox(0.0f, 0.57f, 0.38f, 0.38f, 0.05f, 1.12f, 0.018f, uSlate);
    m.addChamferBox(0.0f, 0.61f, -0.04f, 0.28f, 0.06f, 0.24f, 0.018f, uGrey);
    m.finalizeAndWrite(dir + "/med_mri.bin", "med_mri");
}

// ============================================================================
// 3. Stainless Steel IV Drip Stand (0.54 x 1.90 x 0.58 m)
// ============================================================================
static void buildDrip(const std::string& dir) {
    MeshBuilder m; m.col = 2; m.row = 0;
    UVRect uChrome = m.pal(4), uDark = m.pal(2), uTire = m.pal(3), uAcrylic = m.pal(15);
    UVRect uBag = m.tileUV(0.02f, 0.02f, 0.56f, 0.64f);

    // 5-spoke radial base with 5 crisp casters
    for (int i = 0; i < 5; ++i) {
        float a = (2.0f * PI * i) / 5.0f;
        float x = std::cos(a) * 0.23f, z = std::sin(a) * 0.23f;
        m.addWheel(x, z, 0.028f, 0.020f, 0.024f, a, uChrome, uTire, uDark);
        m.addCylinder({0.0f, 0.095f, 0.0f}, {x, 0.065f, z}, 0.020f, 0.016f, 10, uDark);
    }
    m.addCylinder({0, 0.08f, 0}, {0, 0.14f, 0}, 0.044f, 0.036f, 12, uDark);
    // Robust stainless pole (19mm lower, collar at 1.05m, 14mm upper — zero pixel dropout!)
    m.addCylinder({0, 0.13f, 0}, {0, 1.06f, 0}, 0.019f, 0.019f, 12, uChrome);
    m.addCylinder({0, 1.03f, 0}, {0, 1.09f, 0}, 0.026f, 0.026f, 12, uDark);
    m.addCylinder({0, 1.08f, 0}, {0, 1.86f, 0}, 0.014f, 0.014f, 12, uChrome);
    // Top finial cap
    m.addCylinder({0, 1.85f, 0}, {0, 1.90f, 0}, 0.020f, 0.010f, 12, uDark);
    // Twin curved ram's-horn hooks
    m.addTubePath({{0, 1.84f, 0}, {-0.07f, 1.87f, 0}, {-0.13f, 1.84f, 0}, {-0.15f, 1.79f, 0}, {-0.12f, 1.76f, 0}}, 0.008f, 8, uChrome);
    m.addTubePath({{0, 1.84f, 0}, { 0.07f, 1.87f, 0}, { 0.13f, 1.84f, 0}, { 0.15f, 1.79f, 0}, { 0.12f, 1.76f, 0}}, 0.008f, 8, uChrome);

    // Saline 1000mL IV Bag hanging from left hook
    m.addCylinder({-0.12f, 1.77f, 0}, {-0.12f, 1.70f, 0}, 0.004f, 0.004f, 6, uChrome);
    UVRect bagF[6] = {uAcrylic, uAcrylic, uAcrylic, uAcrylic, uBag, uBag};
    m.addBox(-0.12f, 1.56f, 0.0f, 0.12f, 0.23f, 0.052f, bagF);
    // Drip chamber + translucent tubing coiled lightly down to clamp
    m.addCylinder({-0.12f, 1.44f, 0}, {-0.12f, 1.38f, 0}, 0.012f, 0.009f, 8, uAcrylic);
    m.addTubePath({{-0.12f, 1.38f, 0}, {-0.09f, 1.18f, 0.04f}, {-0.03f, 0.96f, 0.05f}, {-0.06f, 0.74f, 0.02f}}, 0.0055f, 6, uAcrylic);
    m.finalizeAndWrite(dir + "/med_drip.bin", "med_drip");
}

// ============================================================================
// 4. Rolling Vital Signs Patient Monitor (0.96 x 1.90 x 0.96 m, faces +Z)
// ============================================================================
static void buildVitals1(const std::string& dir) {
    MeshBuilder m; m.col = 0; m.row = 1;
    UVRect uWhite = m.pal(0), uGrey = m.pal(1), uDark = m.pal(2), uTire = m.pal(3);
    UVRect uSteel = m.pal(4), uBlue = m.pal(8), uMesh = m.pal(13);
    UVRect uLCD = m.tileUV(0.01f, 0.01f, 0.71f, 0.65f);
    UVRect uKeys = m.tileUV(0.75f, 0.01f, 0.99f, 0.43f);
    UVRect uPorts = m.tileUV(0.75f, 0.47f, 0.99f, 0.65f);

    // 5-star rolling caster base
    for (int i = 0; i < 5; ++i) {
        float a = (2.0f * PI * i) / 5.0f + 0.3f;
        float x = std::cos(a) * 0.33f, z = std::sin(a) * 0.33f;
        m.addWheel(x, z, 0.052f, 0.030f, 0.042f, a, uSteel, uTire, uDark);
        m.addCylinder({0, 0.14f, 0}, {x, 0.105f, z}, 0.042f, 0.026f, 10, uWhite);
    }
    m.addCylinder({0, 0.10f, 0}, {0, 0.22f, 0}, 0.085f, 0.068f, 14, uDark);

    // Clean vertical aluminum/white column + collar
    m.addCylinder({0, 0.20f, 0}, {0, 1.32f, 0}, 0.042f, 0.036f, 14, uSteel);
    m.addChamferBox(0.0f, 1.32f, 0.0f, 0.16f, 0.08f, 0.16f, 0.015f, uDark);

    // Clean wire supply basket attached to front of column (y=0.68..0.92) + mid perimeter bar
    m.addChamferBox(0.0f, 0.68f, 0.14f, 0.32f, 0.026f, 0.22f, 0.008f, uMesh);
    for (float sx : {-0.15f, 0.15f}) {
        m.addCylinder({sx, 0.68f, 0.04f}, {sx, 0.90f, 0.04f}, 0.008f, 0.008f, 8, uSteel);
        m.addCylinder({sx, 0.68f, 0.24f}, {sx, 0.90f, 0.24f}, 0.008f, 0.008f, 8, uSteel);
    }
    for (float ry : {0.79f, 0.90f}) {
        m.addTubePath({{-0.15f, ry, 0.04f}, {-0.15f, ry, 0.24f}, {0.15f, ry, 0.24f}, {0.15f, ry, 0.04f}}, 0.008f, 8, uSteel);
    }
    // Coiled blue SpO2 cable plugged directly into left sensor port block (-0.285, 1.54, 0.01)
    m.addTubePath({{-0.29f, 1.54f, 0.02f}, {-0.32f, 1.38f, 0.06f}, {-0.26f, 1.16f, 0.10f},
                   {-0.23f, 0.92f, 0.08f}, {-0.19f, 0.78f, -0.02f}, {-0.17f, 0.92f, -0.07f}}, 0.011f, 8, uBlue);
    // BP cuff pouch on right side
    m.addChamferBox(0.18f, 0.84f, 0.02f, 0.08f, 0.20f, 0.16f, 0.015f, uDark);

    // Top Monitor Head (y=1.35..1.85, angled slightly upward for ergonomic view)
    m.addChamferBox(0.0f, 1.59f, -0.02f, 0.56f, 0.45f, 0.26f, 0.028f, uWhite);
    m.addChamferBox(0.0f, 1.59f, -0.14f, 0.48f, 0.36f, 0.08f, 0.02f, uGrey);
    // Top molded carry handle
    m.addTubePath({{-0.13f, 1.80f, -0.02f}, {-0.12f, 1.89f, -0.02f}, {0.12f, 1.89f, -0.02f}, {0.13f, 1.80f, -0.02f}}, 0.020f, 10, uGrey);

    // Crisp recessed dark bezel frame on +Z face
    m.addUniformBox(0.0f, 1.59f, 0.105f, 0.52f, 0.41f, 0.02f, uDark);
    // Glowing Widescreen LCD Quad (+Z face, flipU=true for LH world orientation!)
    m.addFlatQuad({-0.23f, 1.77f, 0.118f}, {0.12f, 1.77f, 0.118f}, {0.12f, 1.41f, 0.118f}, {-0.23f, 1.41f, 0.118f}, uLCD, 1, true);
    // Right Softkey & Rotary Control Strip (+Z face right of LCD)
    m.addFlatQuad({0.135f, 1.77f, 0.118f}, {0.245f, 1.77f, 0.118f}, {0.245f, 1.41f, 0.118f}, {0.135f, 1.41f, 0.118f}, uKeys, 0, true);
    // Left Side Sensor Port Panel (-X face)
    UVRect portBox[6] = {uGrey, uPorts, uGrey, uGrey, uGrey, uGrey};
    m.addBox(-0.285f, 1.56f, 0.01f, 0.025f, 0.24f, 0.16f, portBox);

    m.finalizeAndWrite(dir + "/med_vitals1.bin", "med_vitals1");
}

// ============================================================================
// 5. ICU Electric Hospital Bed + Monitor (1.22 x 1.21 x 1.89 m, along Z)
// ============================================================================
static void buildVitals2(const std::string& dir) {
    MeshBuilder m; m.col = 1; m.row = 1;
    UVRect uWhite = m.pal(0), uGrey = m.pal(1), uDark = m.pal(2), uTire = m.pal(3);
    UVRect uSteel = m.pal(4), uSheet = m.pal(6), uBlue = m.pal(8), uRed = m.pal(14), uYellow = m.pal(10);
    UVRect uLCD = m.tileUV(0.01f, 0.01f, 0.55f, 0.49f);
    UVRect uCtrl = m.tileUV(0.59f, 0.01f, 0.99f, 0.49f);
    UVRect uMatt = m.tileUV(0.01f, 0.53f, 0.99f, 0.67f);

    // 4 heavy ICU locking casters
    for (float sx : {-0.40f, 0.40f}) {
        for (float sz : {-0.76f, 0.76f}) {
            m.addWheel(sx, sz, 0.068f, 0.036f, 0.055f, 0.2f, uDark, uTire, uSteel);
        }
    }
    // Articulated under-chassis & dual lifting columns
    m.addChamferBox(0.0f, 0.20f, 0.0f, 0.84f, 0.08f, 1.58f, 0.02f, uGrey);
    m.addChamferBox(0.0f, 0.34f, -0.34f, 0.24f, 0.28f, 0.24f, 0.02f, uDark);
    m.addChamferBox(0.0f, 0.34f,  0.34f, 0.24f, 0.28f, 0.24f, 0.02f, uDark);
    // Main steel bed deck
    m.addChamferBox(0.0f, 0.52f, 0.0f, 0.94f, 0.07f, 1.78f, 0.02f, uDark);

    // Two-piece contoured ICU mattress (smooth angled backrest wedge rising smoothly toward -Z!)
    m.addChamferBox(0.0f, 0.605f, 0.26f, 0.86f, 0.13f, 1.14f, 0.032f, uMatt);
    // Smooth tapered 18-deg angled backrest section at -Z (z=-0.82 to -0.30, y rises 0.67 -> 0.83)
    m.addFlatQuad({-0.41f, 0.82f, -0.80f}, {0.41f, 0.82f, -0.80f}, {0.41f, 0.67f, -0.29f}, {-0.41f, 0.67f, -0.29f}, uMatt);
    m.addChamferBox(0.0f, 0.695f, -0.58f, 0.85f, 0.14f, 0.46f, 0.03f, uMatt);
    // Soft hospital pillow resting flush on backrest
    m.addChamferBox(0.0f, 0.825f, -0.66f, 0.54f, 0.09f, 0.28f, 0.035f, uSheet);

    // Solid Molded Headboard (-Z) & Footboard (+Z) with contoured top trim rails & nurse panel
    m.addChamferBox(0.0f, 0.75f, -0.89f, 0.96f, 0.44f, 0.065f, 0.02f, uWhite);
    m.addUniformBox(0.0f, 0.965f, -0.89f, 0.86f, 0.028f, 0.072f, uGrey);
    m.addChamferBox(0.0f, 0.70f,  0.89f, 0.96f, 0.36f, 0.065f, 0.02f, uWhite);
    m.addUniformBox(0.0f, 0.875f,  0.89f, 0.86f, 0.028f, 0.072f, uGrey);
    // Nurse Call & Lock control panel embedded cleanly on footboard outer +Z face
    m.addFlatQuad({-0.18f, 0.78f, 0.925f}, {0.18f, 0.78f, 0.925f}, {0.18f, 0.62f, 0.925f}, {-0.18f, 0.62f, 0.925f}, uCtrl, 0, true);

    // Split Fold-Up Side Guard Rails (open rail frames + molded top handles!)
    for (float sx : {-0.495f, 0.495f}) {
        m.addTubePath({{sx, 0.56f, -0.70f}, {sx, 0.85f, -0.66f}, {sx, 0.87f, -0.14f}, {sx, 0.56f, -0.10f}}, 0.018f, 10, uWhite);
        m.addUniformBox(sx, 0.86f, -0.40f, 0.048f, 0.036f, 0.48f, uGrey);
        m.addTubePath({{sx, 0.56f, 0.12f}, {sx, 0.81f, 0.16f}, {sx, 0.82f, 0.64f}, {sx, 0.56f, 0.68f}}, 0.018f, 10, uWhite);
        m.addUniformBox(sx, 0.81f,  0.40f, 0.048f, 0.036f, 0.44f, uGrey);
    }

    // Attached ICU Telemetry Monitor Stand at (-Z, +X) corner (mounted cleanly at x=0.52, z=-0.68)
    float mx = 0.52f, mz = -0.68f;
    m.addCylinder({mx, 0.52f, mz}, {mx, 1.08f, mz}, 0.022f, 0.022f, 12, uSteel);
    m.addCylinder({mx - 0.08f, 0.52f, mz}, {mx, 0.52f, mz}, 0.024f, 0.024f, 10, uDark);
    m.addChamferBox(mx, 1.12f, mz + 0.02f, 0.30f, 0.22f, 0.12f, 0.018f, uWhite);
    m.addUniformBox(mx, 1.12f, mz + 0.075f, 0.27f, 0.19f, 0.02f, uDark);
    m.addFlatQuad({mx - 0.125f, 1.205f, mz + 0.087f}, {mx + 0.125f, 1.205f, mz + 0.087f},
                  {mx + 0.125f, 1.035f, mz + 0.087f}, {mx - 0.125f, 1.035f, mz + 0.087f}, uLCD, 1, true);

    // Telemetry leads arching cleanly over the head rail onto upper mattress surface
    m.addTubePath({{mx - 0.04f, 1.02f, mz + 0.04f}, {0.48f, 0.91f, -0.58f}, {0.32f, 0.85f, -0.45f}, {0.14f, 0.77f, -0.34f}}, 0.008f, 6, uBlue);
    m.addTubePath({{mx - 0.04f, 1.00f, mz + 0.04f}, {0.46f, 0.90f, -0.55f}, {0.28f, 0.83f, -0.40f}, {0.08f, 0.76f, -0.28f}}, 0.008f, 6, uRed);
    m.addTubePath({{mx - 0.04f, 0.98f, mz + 0.04f}, {0.44f, 0.89f, -0.52f}, {0.24f, 0.81f, -0.36f}, {-0.02f, 0.75f, -0.24f}}, 0.008f, 6, uYellow);

    m.finalizeAndWrite(dir + "/med_vitals2.bin", "med_vitals2");
}

// ============================================================================
// 6. Anesly Anesthesia Workstation Tower (1.44 x 1.90 x 1.10 m, faces +Z)
// ============================================================================
static void buildTower(const std::string& dir) {
    MeshBuilder m; m.col = 2; m.row = 1;
    UVRect uWhite = m.pal(0), uGrey = m.pal(1), uDark = m.pal(2), uTire = m.pal(3);
    UVRect uSteel = m.pal(4), uBlue = m.pal(8), uGreen = m.pal(9);
    UVRect uSevo = m.pal(10), uIso = m.pal(11), uDes = m.pal(12), uAcrylic = m.pal(15);
    UVRect uLCDTop = m.tileUV(0.01f, 0.01f, 0.53f, 0.31f);
    UVRect uLCDBot = m.tileUV(0.01f, 0.35f, 0.53f, 0.65f);
    UVRect uFlow = m.tileUV(0.57f, 0.01f, 0.99f, 0.31f);
    UVRect uDrawers = m.tileUV(0.57f, 0.35f, 0.99f, 0.65f);

    // 4 heavy mobile casters (wide stable base footprint)
    for (float sx : {-0.50f, 0.50f}) {
        for (float sz : {-0.38f, 0.38f}) {
            m.addWheel(sx, sz, 0.068f, 0.036f, 0.055f, 0.25f, uSteel, uTire, uDark);
        }
    }
    // Lower bumper base + sleek blue edge trim
    m.addChamferBox(0.0f, 0.20f, 0.0f, 1.24f, 0.09f, 0.94f, 0.02f, uWhite);
    m.addUniformBox(0.0f, 0.20f, 0.472f, 1.18f, 0.032f, 0.015f, uBlue);

    // Right Drawer Pedestal (x=+0.06..+0.58, y=0.25..0.94) + pull-out worktop + 3D stainless handles!
    UVRect drwUV[6] = {uWhite, uWhite, uWhite, uWhite, uDrawers, uWhite};
    m.addBox(0.30f, 0.59f, 0.02f, 0.54f, 0.66f, 0.78f, drwUV);
    m.addChamferBox(0.30f, 0.78f, 0.42f, 0.24f, 0.026f, 0.032f, 0.006f, uSteel);
    m.addChamferBox(0.30f, 0.46f, 0.42f, 0.24f, 0.026f, 0.032f, 0.006f, uSteel);
    m.addChamferBox(0.30f, 0.94f, 0.04f, 0.58f, 0.05f, 0.84f, 0.015f, uGrey);

    // Left Ventilator & Absorber Bay (x=-0.56..-0.02, y=0.25..0.94)
    m.addChamferBox(-0.30f, 0.60f, -0.06f, 0.48f, 0.68f, 0.66f, 0.02f, uWhite);
    // Clear CO2 Soda-Lime Absorber Cylinder mounted on front left + corrugated breathing hose
    m.addCylinder({-0.36f, 0.34f, 0.30f}, {-0.36f, 0.62f, 0.30f}, 0.095f, 0.095f, 16, uAcrylic);
    m.addCylinder({-0.36f, 0.62f, 0.30f}, {-0.36f, 0.66f, 0.30f}, 0.105f, 0.105f, 16, uDark);
    m.addCylinder({-0.36f, 0.30f, 0.30f}, {-0.36f, 0.34f, 0.30f}, 0.105f, 0.105f, 16, uDark);
    m.addTubePath({{-0.36f, 0.66f, 0.30f}, {-0.30f, 0.80f, 0.34f}, {-0.14f, 0.84f, 0.28f}, {0.02f, 0.94f, 0.20f}}, 0.018f, 10, uDark);
    // Smooth tapered Green Breathing Reservoir Bag on left arm
    m.addTubePath({{-0.52f, 0.86f, 0.14f}, {-0.64f, 0.86f, 0.14f}, {-0.64f, 0.78f, 0.14f}}, 0.018f, 10, uSteel);
    m.addCylinder({-0.64f, 0.78f, 0.14f}, {-0.64f, 0.71f, 0.14f}, 0.022f, 0.056f, 14, uGreen);
    m.addCylinder({-0.64f, 0.71f, 0.14f}, {-0.64f, 0.62f, 0.14f}, 0.056f, 0.088f, 14, uGreen);
    m.addCylinder({-0.64f, 0.62f, 0.14f}, {-0.64f, 0.48f, 0.14f}, 0.088f, 0.082f, 14, uGreen);
    m.addCylinder({-0.64f, 0.48f, 0.14f}, {-0.64f, 0.38f, 0.14f}, 0.082f, 0.026f, 14, uGreen);

    // Upper Backplane Housing (y=0.95..1.78, z=-0.26..+0.12)
    m.addChamferBox(0.0f, 1.38f, -0.06f, 1.12f, 0.80f, 0.44f, 0.025f, uWhite);
    // Top overhanging shelf hood (y=1.78..1.88)
    m.addChamferBox(0.0f, 1.82f, 0.02f, 1.32f, 0.095f, 0.66f, 0.025f, uWhite);
    m.addUniformBox(0.0f, 1.82f, 0.352f, 1.24f, 0.028f, 0.014f, uBlue);

    // Dual Stacked Widescreen Monitors (mounted on upper left-center +Z face)
    // Upper screen frame + LCD
    m.addUniformBox(-0.24f, 1.56f, 0.165f, 0.48f, 0.32f, 0.03f, uDark);
    m.addFlatQuad({-0.45f, 1.69f, 0.183f}, {-0.03f, 1.69f, 0.183f}, {-0.03f, 1.43f, 0.183f}, {-0.45f, 1.43f, 0.183f}, uLCDTop, 1, true);
    // Lower screen frame + LCD
    m.addUniformBox(-0.24f, 1.18f, 0.165f, 0.48f, 0.32f, 0.03f, uDark);
    m.addFlatQuad({-0.45f, 1.31f, 0.183f}, {-0.03f, 1.31f, 0.183f}, {-0.03f, 1.05f, 0.183f}, {-0.45f, 1.05f, 0.183f}, uLCDBot, 1, true);

    // Right 3-Gas Flowmeter Bank (y=1.34..1.72, x=+0.06..+0.52)
    UVRect flowF[6] = {uDark, uDark, uDark, uDark, uFlow, uDark};
    m.addBox(0.30f, 1.53f, 0.17f, 0.40f, 0.34f, 0.04f, flowF);

    // Three Color-Coded Anesthetic Vaporizer Canisters (Isoflurane purple, Sevoflurane yellow, Desflurane blue)
    struct Vap { float x; UVRect uv; };
    for (const auto& vp : std::vector<Vap>{{0.12f, uIso}, {0.28f, uSevo}, {0.44f, uDes}}) {
        m.addCylinder({vp.x, 1.00f, 0.22f}, {vp.x, 1.24f, 0.22f}, 0.056f, 0.056f, 14, uDark);
        m.addCylinder({vp.x, 1.04f, 0.22f}, {vp.x, 1.16f, 0.22f}, 0.059f, 0.059f, 14, vp.uv);
        m.addCylinder({vp.x, 1.24f, 0.22f}, {vp.x, 1.29f, 0.22f}, 0.042f, 0.042f, 12, uSteel);
    }

    m.finalizeAndWrite(dir + "/med_tower.bin", "med_tower");
}

int main(int argc, char** argv) {
    std::string dir = argc > 1 ? argv[1] : "assets";
    buildStretcher(dir);
    buildMri(dir);
    buildDrip(dir);
    buildVitals1(dir);
    buildVitals2(dir);
    buildTower(dir);
    return 0;
}
