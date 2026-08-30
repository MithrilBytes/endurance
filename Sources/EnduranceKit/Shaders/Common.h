#ifndef ENDURANCE_COMMON_H
#define ENDURANCE_COMMON_H

#include <metal_stdlib>
#include "StarConstants.h"
using namespace metal;

// The 16 byte star vertex the arena stores. Position is relative to the
// sector origin in parsecs; luminosity is log2 in solar units.
struct StarVertexIn {
    packed_half3 position;
    packed_half3 chroma;
    half log2Luminosity;
    ushort flags;
};

// One far cascade splat, 24 bytes: cell center relative to the rebuild
// camera, cell size, radiance power in solar luminosities, and the lod
// cross fade weight computed at build time.
struct CascadeSplatIn {
    packed_float3 position;
    float size;
    float power;
    float weight;
};

// Per frame uniforms shared by the star and cascade draws.
struct FrameUniforms {
    float4x4 viewProjection;
    // x: star point size in drawable pixels, y: unused, z: star psf sigma
    // in drawable pixels, w: star fade in [0, 1] across the zoom cutoff.
    float4 psf;
    // x: rebuild camera minus current camera x, y, z; w: star exclusion
    // radius in parsecs for the cascade.
    float4 cascadeDelta;
    // x: pixels per radian at the viewport center, for cascade footprints.
    float4 screen;
};

struct PresentUniforms {
    float4 hudRect;
    float exposure;
    uint hudVisible;
    uint debugView;
    float pad;
};

#endif
