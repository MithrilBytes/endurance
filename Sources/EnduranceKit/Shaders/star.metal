#include "Common.h"

// Pass 3: every live star and cascade splat as a point primitive with a
// normalized Gaussian point spread, additive blending, depth ignored, into a
// linear HDR target. Brightness lives in radiance, never in size, which is
// what keeps a receding star from twinkling; the flux golden enforces it.

struct PointOut {
    float4 position [[position]];
    float3 radiance;
    float sigmaPx;
    float sizePx;
    float pointSize [[point_size]];
};

// Cull a point whose center leaves POINT_GUARD_NDC times the clip volume,
// inside any hardware guard band, so wide splats at the frame edge behave
// identically on every device and in the oracle rasterizer.
static float4 guardBanded(float4 position) {
    if (position.w <= 0.0f
        || abs(position.x) > POINT_GUARD_NDC * position.w
        || abs(position.y) > POINT_GUARD_NDC * position.w) {
        return float4(0.0f, 0.0f, 2.0f, 1.0f);
    }
    return position;
}

vertex PointOut starVertex(uint vid [[vertex_id]],
                           uint iid [[instance_id]],
                           device const StarVertexIn* stars [[buffer(0)]],
                           constant FrameUniforms& u [[buffer(1)]],
                           device const float4* sectorOrigins [[buffer(2)]]) {
    // The base instance carries the sector's slot in the origins table, so
    // the whole pass is back to back draws with no state changes between.
    StarVertexIn s = stars[vid];
    float4 origin = sectorOrigins[iid];
    float3 world = float3(s.position) + origin.xyz;
    float d = max(length(world), D_MIN_PC);
    float flux = K_EXPOSURE * exp2(float(s.log2Luminosity)) / (d * d);
    flux = min(flux, FLUX_CLAMP) * u.psf.w;
    // origin.w is the sector's streaming progress. min(flux t, t / (1 - t))
    // ramps displayed brightness evenly whether the star is dim (the left
    // term, linear) or saturating the tone map (the right term, which walks
    // the shoulder), so churn never steps the frame.
    float t = origin.w;
    if (t < 1.0f) {
        flux = min(flux * t, t / max(1.0f - t, 1e-4f));
    }
    PointOut out;
    out.position = guardBanded(u.viewProjection * float4(world, 1.0f));
    out.radiance = float3(s.chroma) * flux;
    out.sigmaPx = u.psf.z;
    out.sizePx = u.psf.x;
    out.pointSize = u.psf.x;
    return out;
}

// Smooth ramp shared by the exclusion fade.
static float lodRamp(float x, float from, float to) {
    float t = clamp((x - from) / (to - from), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}

// One level's angular split ramp for the live cross fade.
static float splitRamp(float3 centerRel, float size, float split0, float split1) {
    float angle = size / max(length(centerRel), size * 0.5f);
    return lodRamp(angle, split0, split1);
}

vertex PointOut cascadeVertex(uint vid [[vertex_id]],
                              device const CascadeSplatIn* splats [[buffer(0)]],
                              constant FrameUniforms& u [[buffer(1)]],
                              constant CascadeFrame& frame [[buffer(3)]]) {
    CascadeSplatIn s = splats[vid];
    float3 world = float3(s.position) + u.cascadeDelta.xyz;
    float distance_ = length(world);
    // The lod cross fade is computed live: one minus this cell's own split
    // ramp when it is gated, times every ancestor's ramp. The relative cell
    // index reconstructs exactly from the packed position, and ancestors
    // are parity aware integer shifts, so the weight moves continuously
    // with the camera between census rebuilds and telescopes to one along
    // any chain at every instant.
    int level = int(s.levelGate) & 15;
    bool gated = (int(s.levelGate) & 16) != 0;
    float size = s.size;
    // The mode's split angle rides in the first frame slot's w.
    float split0 = frame.currentFrac[0].w;
    float split1 = split0 * (1.0f + LOD_FADE_FRAC);
    int3 rel = int3(round((float3(s.position) + frame.buildFrac[level].xyz) / size - 0.5f));
    float weight = 1.0f;
    if (gated && level > 0) {
        float3 centerRel = (float3(rel) + 0.5f) * size - frame.currentFrac[level].xyz;
        weight = 1.0f - splitRamp(centerRel, size, split0, split1);
    }
    float ancestorSize = size;
    for (int l = level; l < CASCADE_LEVEL_COUNT - 1; l++) {
        int3 parityBit = int3((frame.parity.x >> l) & 1u, (frame.parity.y >> l) & 1u, (frame.parity.z >> l) & 1u);
        rel = (rel + parityBit) >> 1;
        ancestorSize *= 2.0f;
        float3 centerRel = (float3(rel) + 0.5f) * ancestorSize - frame.currentFrac[l + 1].xyz;
        weight *= splitRamp(centerRel, ancestorSize, split0, split1);
    }
    // The root fades by distance to the root box edge; it has no ancestors
    // to ramp it in.
    float3 rootRel = ((float3(rel) + 0.5f) * ancestorSize - frame.currentFrac[CASCADE_LEVEL_COUNT - 1].xyz)
        / ancestorSize;
    float rootCheb = max(abs(rootRel.x), max(abs(rootRel.y), abs(rootRel.z)));
    float reach = float(CASCADE_ROOT_HALF) + 0.5f;
    weight *= 1.0f - lodRamp(rootCheb, reach * (1.0f - LOD_FADE_FRAC), reach);
    float starFade = u.psf.w;
    float exclusionR = u.cascadeDelta.w;
    float exclusion = 1.0f;
    if (exclusionR > 0.0f && starFade > 0.0f) {
        float uncovered = lodRamp(distance_, exclusionR * (1.0f - LOD_FADE_FRAC), exclusionR);
        exclusion = mix(1.0f, uncovered, starFade);
    }
    weight *= exclusion;
    // Inside a cell its light is ambient, not a point; clamping the distance
    // to half the cell keeps the splat finite while the fade retires it.
    float d = max(distance_, s.size * 0.5f);
    // The exposure gain: underexposed while stars are on, the field mode's
    // far exposure once they fade. See CASCADE_NEAR_GAIN in StarConstants.
    float gain = mix(u.screen.z, u.screen.y, starFade);
    float flux = min(K_EXPOSURE * gain * s.power / (d * d) * weight, FLUX_CLAMP) * u.screen.w;
    // The footprint matches the cell's apparent size: a near cell is a soft
    // glow, not a false star. The Gaussian stays normalized, so this moves
    // light around the frame without changing its total.
    float apparentRadius = (s.size * 0.5f) / d;
    // Sigma is capped so the support always spans six sigmas: a Gaussian
    // sliced off at one sigma reads as a hard edged square.
    float sigmaPx = max(float(PSF_SIGMA_PX), CASCADE_SPLAT_SIGMA * apparentRadius * u.screen.x);
    sigmaPx = min(sigmaPx, SPLAT_SIZE_CAP_PX / PSF_SUPPORT_SIGMAS);
    float sizePx = PSF_SUPPORT_SIGMAS * sigmaPx;
    // A splat too dim for the tone map to show still burns fill rate over
    // its whole footprint; cull it here.
    float peak = flux / (PSF_TRUNCATION * 2.0f * M_PI_F * sigmaPx * sigmaPx);
    PointOut out;
    out.position = peak < SPLAT_CULL_LUMA
        ? float4(0.0f, 0.0f, 2.0f, 1.0f)
        : guardBanded(u.viewProjection * float4(world, 1.0f));
    out.radiance = float3(CASCADE_CHROMA_R, CASCADE_CHROMA_G, CASCADE_CHROMA_B) * flux;
    out.sigmaPx = sigmaPx;
    out.sizePx = sizePx;
    out.pointSize = sizePx;
    return out;
}

// The normalized Gaussian point spread. Because it is normalized, a star's
// integrated frame luminance is independent of its rendered footprint.
fragment float4 starFragment(PointOut in [[stage_in]],
                             float2 pointCoord [[point_coord]]) {
    float2 offset = (pointCoord - 0.5f) * in.sizePx;
    float sigma = in.sigmaPx;
    float norm = 1.0f / (PSF_TRUNCATION * 2.0f * M_PI_F * sigma * sigma);
    float weight = norm * exp(-dot(offset, offset) / (2.0f * sigma * sigma));
    return float4(in.radiance * weight, 1.0f);
}

// Debug view: live sector bounds as instanced wireframe cubes shaded by
// lambda, the planes inspection.
struct DebugOut {
    float4 position [[position]];
    float3 color;
};

vertex DebugOut debugVertex(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            device const float4* sectors [[buffer(0)]],
                            constant FrameUniforms& u [[buffer(1)]]) {
    // 12 edges as 24 vertices of the unit cube.
    const int edges[24] = { 0,1, 1,3, 3,2, 2,0, 4,5, 5,7, 7,6, 6,4, 0,4, 1,5, 2,6, 3,7 };
    int corner = edges[vid];
    float3 unit = float3(float(corner & 1), float((corner >> 1) & 1), float((corner >> 2) & 1));
    float4 sector = sectors[iid];
    float3 world = sector.xyz + unit * CELL_PC;
    float heat = clamp(sector.w / 1000.0f, 0.0f, 2.0f) * 0.5f;
    DebugOut out;
    out.position = u.viewProjection * float4(world, 1.0f);
    out.color = float3(heat, 1.0f - abs(heat - 0.5f) * 2.0f, 1.0f - heat) * 0.15f;
    return out;
}

fragment float4 debugFragment(DebugOut in [[stage_in]]) {
    return float4(in.color, 1.0f);
}
