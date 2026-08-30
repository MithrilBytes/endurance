# What point sprites actually do

The parity golden holds the GPU cubemap to a CPU rasterizer that
re-derives every fragment. Getting from a max relative difference of
62 down to passing took three measurements of how Metal really treats
point primitives on M1 Pro, each with a small standalone probe.

1. Guard band culling. A 500 px point whose center sits outside the
   viewport still rasterizes its inside fragments, up to a boundary:
   sweeping the center outward, everything drew until the center
   crossed 1.5 times the clip volume, then nothing did. The cull
   boundary is NDC proportional, the same at 64 px and 256 px targets.
   Rather than mirror a device specific 1.5, the vertex function now
   culls at `POINT_GUARD_NDC` (1.4), inside any plausible hardware
   band, and the oracle mirrors that exactly.

2. Knife edges. A point square's boundary can pass within a
   sixty-fourth of a pixel of a fragment center, and the subpixel tie
   then falls whichever way the rasterizer's fixed point grid says.
   One bright star's tail row moved 11 percent of a pixel's value
   that way. The oracle now tracks, per pixel, the largest radiance a
   boundary tie could move, and the parity comparison excludes pixels
   where that stake could breach the bar, requiring them rare.

3. point_coord precision. With a fractional point size, the offsets
   reconstructed from `point_coord` differ from the true fragment to
   center distances by up to about a seventieth of a pixel. Through a
   Gaussian with sigma near 1.5 px that is a few percent per fragment,
   systematic per splat, and no CPU mirror can predict it. The golden
   therefore compares 16 px block sums, where the jitter cancels and
   what remains is radiometry; it passes at 3.5e-3 against a 5e-3 bar
   with zero excluded blocks.

The general lesson: an independent rasterizer can hold a GPU to
radiometry, but not to the rasterizer's own subpixel arithmetic, so
the bars have to be drawn around exactly the arithmetic that is
specified. Everything the shader computes (flux, weights, footprints)
mirrors to 1e-7; everything the fixed function hardware computes
(coverage, interpolation) gets a block sum or an exclusion with its
stake measured.

One residual: the guard band cull begins about nine degrees past a
cube face's edge, so a wide splat centered beyond that loses the tail
it would have laid across the border, and an assembled cubemap shows a
faint darkening at face seams in the fog. The stars are unaffected;
the fix, if the seam ever matters to gargantua, is a per pass guard
override for bakes.
