# Vanishing stars and the lattice in the sky

Two field reports from flying builds: stars disappearing outright, and
a cube lattice showing in the far field. Four separate causes, each
now fixed and instrumented.

## The star box stopped following the camera

The arena was sized at 2.5 times the mean expectation, and the spawn
sits on a filament running at two and a half times the mean: the still
at the default spawn landed 1,920,316 stars against a capacity of
1,920,437. Pinned exactly at the ceiling, the streamer's behavior
under pressure was first come, first served: sectors ahead of a moving
camera failed to allocate while sectors behind were too near to evict,
so the streamed ball stopped tracking the camera and a flight left its
own stars behind. Two fixes:

1. Headroom raised to 4.0, clamped to the memory budget cap, so the
   default preset holds its spawn neighbourhood outright.
2. Under real pressure, an arriving sector now displaces the farthest
   resident (with half a sector of hysteresis against thrash), so
   residency converges to nearest first and the box follows the camera
   no matter how dense the neighbourhood. Drops are counted on the hud
   and in the soak summary; a 30 second boost flight now reports zero.

Two behaviors that also remove stars are working as designed: sectors
fade out over the last lattice step before eviction behind the camera,
and the whole star field cross fades to the cascade when the view
scale passes STARS_CUTOFF_PC, resuming below the hysteresis point.

## The cube lattice

Three stacked causes, teased apart by rendering the far field after
each change:

1. Truncated squares. A dim cell fails the surface brightness gate, so
   it never splits, and near the camera it subtends a huge angle. Its
   Gaussian sigma wanted more than the 500 px point size cap allowed,
   and the cap sliced the Gaussian off at about one sigma: a hard
   edged square at half peak brightness. Sigma is now capped at a
   sixth of the size cap first, so the support always spans six sigmas
   and a near cell is a smaller soft blob instead of a square. This
   also retired the capped splat flux loss from the review.

2. Center sample aliasing. Cells below the supersampling level took g
   from one center sample, right at the web noise's wavelength, so
   cell brightness aliased into lattice aligned blocks and split
   handoffs disagreed with their parents about the same volume. Every
   cell is now a stratified mean, with fine cells at half the sample
   count and the worker's power cache absorbing the cold cost.

3. Gaussian underfill. The real find: with sigma at 0.45 of the cell
   spacing, a lattice of normalized Gaussians dips to about half
   brightness along shared faces. In a random direction those seams
   decorrelate across depth, but down a lattice aligned sight line
   they stack coherently into dark bands, which is exactly the cube
   look. The comb flattens near sigma of 0.55 times spacing, where the
   ripple falls to a quarter percent, so CASCADE_SPLAT_SIGMA moved
   from 0.9 to 1.1 of the apparent radius. The bands vanished; the
   cost is a fill factor of one and a half at quarter resolution and a
   slightly softer far field.
