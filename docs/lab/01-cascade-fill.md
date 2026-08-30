# The cascade was the frame

The first soak came in at 40 fps with the GPU spending 41.5 ms per
frame, and the reflex blame went to the 905 draw calls of the star
pass. Splitting the bench said otherwise:

```
draw          16.45 ms   (both, at 1920 by 1080)
draw_stars     1.02 ms   (1.9 million stars)
draw_cascade  15.99 ms   (55 thousand splats)
```

1.9 million stars cost one millisecond. The cascade cost sixteen, and
the reason is geometry: the octree splits cells to a roughly constant
apparent size, so every splat in view has a footprint of tens of
thousands of pixels, and the radial octaves each cover the sky again.
Total fill is sky coverage times overlap times octave count, on the
order of 150 megapixels, and no split threshold changes that product.

Two changes brought the frame back:

1. A peak luminance cull. With the near field's exposure gain, most
   splats tone map to nothing but still rasterized their whole
   footprint. A splat whose peak pixel radiance falls under
   `SPLAT_CULL_LUMA` now leaves through the vertex function.

2. A quarter resolution target. The cascade is smooth glow with sigmas
   of tens of pixels; rendering it into a target a quarter the size in
   each axis and sampling it bilinearly in the present pass costs
   nothing visible and divides the fill by sixteen.

After both, with the split timings at the same scene:

```
draw           2.27 ms
draw_stars     1.07 ms
```

The interactive HDR targets also moved to window point resolution with
the present pass upscaling to the drawable, which is gargantua's
posture, and the 20 second soak then held 119.6 fps with a frame cost
p99 of 5.4 ms against the 8.3 ms bar.

Two smaller frame time sources surfaced on the way: the hud was
re-rasterizing its CoreText every frame because the position line
changes continuously (now throttled to four updates a second), and the
cascade rebuild was packing 55 thousand splats on the main actor (now
packed on the worker; the install is a memcpy and a swap).
