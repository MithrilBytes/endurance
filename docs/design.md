# Design notes

The longer story behind the README: how the universe function, the
streamer and the far cascade work, what the image deliberately fakes,
and where the numbers come from. The measurements behind individual
tuning choices live in `docs/lab/`.

## The universe function

Space is a cubic lattice of 32 pc sectors. All randomness flows from
one 64 bit seed through SplitMix64; every consumer gets its own
substream, and each star consumes exactly sixteen uniforms in a fixed
order, so no refactor can silently shift a stream. A sector's expected
star count is derived, not tuned: local density times cell volume
times the mass function tail above the preset's mass floor, modulated
by a density field with spatial mean one. Positions come from fixed
count rejection against the field, and one mass draw then determines
luminosity, radius, temperature and chromaticity through the cited
relations. Rendering only the bright tail of the population is the
single largest stylization in the program, and it is named.

## Streaming

Sectors stream around the camera on a worker queue under an amortized
budget that follows demand: an idle camera costs a 1.5 ms trickle per
frame, and a boost flight that outruns it raises the budget with the
backlog up to about one core, so the ball stays full instead of
thinning behind a fast camera. Everything lands in a single shared
storage arena managed by a freelist, so sector churn never reallocates
GPU memory. Residency is nearest first: in a neighbourhood dense
enough to fill the arena, an arriving sector displaces the farthest
resident, so the streamed ball follows the camera no matter where you
fly; drops for space are counted on the hud, and the soak golden
holds a floor on wanted sector coverage so a streamer that falls
behind fails loudly. Sectors fade in as they land and fade out before
eviction, shaped so displayed brightness ramps evenly whether a star
is dim or saturating the tone map, and streaming churn never steps
the frame. The camera never moves: it sits at the float origin and
the world is offset by its double precision position.

## The far cascade

Beyond the streamed ball, the far cascade carries the whole
population's light analytically: an octree of lattice cells whose
radiance needs no stars at all, splitting where a cell is both big on
screen and bright enough to hold structure. Every cell's brightness is
a stratified mean of the density field, never a center sample, so a
thin disk cannot slip between sample planes and the web cannot alias
into lattice blocks. The cross fade weights are evaluated live in the
vertex function from the octree's own lattice arithmetic, so they move
continuously with the camera and telescope to one along any ancestor
chain, conserving light exactly at every instant. Each cell renders as
a normalized Gaussian sized to its apparent extent, with sigma at 0.55
of the cell spacing, the point where a lattice of Gaussians tiles flat
instead of showing its seams. The cascade draws at a quarter of the
frame's resolution because smooth glow does not need pixels, which is
what holds 120 Hz.

## Navigation

One scalar governs navigation: the view scale, in parsecs. The scroll
wheel edits it exponentially and every interpolation is damped in log
scale, so the pull is constant per octave of zoom. Flight speed is
proportional to it; in map mode it is the orbit distance, and zooming
in re-aims at the pick under the cursor.

## Exposure

Two knowingly unphysical exposure choices, both named constants with
full notes. First, the population's honest aggregate obeys Olbers: at
the mean luminosity the initial mass function implies, the integrated
sky outshines every individual star at any exposure setting, so the
near field deliberately underexposes the far aggregate, the way a
camera exposed for stars cannot see airglow. Second, the far exposure
is set per field: the spiral is an island you expose for; the web
fills all of space and is exposed down so its far view reads as
structured glow rather than a wall of light.

## Known limits

The sky is the bright tail of the population; everything below the
preset's mass floor does not exist among resolved stars, and dense
regions are darker than they should be by the missing unresolved glow.
Stars are single, motionless and constant; the vertex layout reserves
flag bits for variability and multiplicity. The spiral field is
painted density, not dynamics, and the web field is noise shaped to
look like gravity's work. The far cascade is emissive and monochrome:
one population color for the whole sky, no dust, no reddening. Flying
inside 0.05 pc of a star clamps the inverse square law rather than
resolving it; a star up close is a bright pixel, not a sun. The far
field is deliberately soft: a cell never renders smaller than its
Gaussian can tile, so far structure blurs at about the split angle.
Stars ahead of a fast flight appear at the streaming horizon and
trailing sectors fade out a lattice step before eviction; both are
the moving ball of resolved stars doing its bookkeeping in the open.
And in map mode a click into a void has nothing to focus, so the
pivot falls back to a point on the ray, which can feel like grabbing
air.

## Development

`make hooks` installs the commit hooks, `make check` runs the tests
and the commit lint, and `make constants` regenerates the Metal
constants header from `Sources/Oracle/StarConstants.swift`, which is
the single source of truth. CI builds the release binary and runs the
CPU side tests on every push; GPU validation stays local, because a
hosted runner's GPU is not dependable enough to gate a merge on.
Determinism is a contract with a version number: `GEN_VERSION = 1`,
and every golden is keyed by it. Bitwise determinism is guaranteed per
architecture and OS major, not across them, because libm's
transcendentals differ in the last bits. The tests run in release
because the counting goldens generate tens of thousands of sectors;
`make test` passes the right flags.

## References

The founding citations live next to the numbers they justify in
`Sources/Oracle/StarConstants.swift`: Kroupa 2001 for the mass
function, Demircan and Kahraman 1991 for the radii, Eker et al. 2018
for the luminosities, IAU 2015 B3 for the solar temperature, Kim et
al. 2002 for the Planckian locus, Cox 2000 for the local density,
Bland-Hawthorn and Gerhard 2016 for the disk, Steele, Lea and Flood
2014 for the generator, and the Khronos PBR Neutral specification for
the tone map. The visual reference is NASA SVS 14950, Flying Through
Galaxies.
