// Generated from Sources/Oracle/StarConstants.swift. Do not edit by hand.
// Regenerate with: make constants
#ifndef ENDURANCE_STAR_CONSTANTS_H
#define ENDURANCE_STAR_CONSTANTS_H

// Any change to a constant, a formula or a draw order bumps this, and every golden is keyed by it.
// Status: contract. Source: endurance design choice, see note.
#define GEN_VERSION (1u)

// Uniforms consumed per star in fixed order whether or not a branch uses them: nine for three candidate position triples, three acceptance draws, one mass draw, three spares. Fixed consumption means a refactor cannot silently shift a stream.
// Status: contract. Source: endurance design choice, see note.
#define DRAWS_PER_STAR (16u)

// Defensive bound on the Knuth arrival loop, four times LAMBDA_MAX. A draw this far into the tail has probability indistinguishable from zero; the cap exists so the loop provably terminates.
// Status: contract. Source: endurance design choice, see note.
#define POISSON_COUNT_CAP (32768u)

// Local stellar number density in stars per cubic parsec, all masses, solar neighbourhood.
// Status: computed. Source: Cox, A. N. (ed.), 2000. Allen's Astrophysical Quantities, 4th ed. Springer.
#define N0_DENSITY (0.12f)

// Sector edge length in parsecs. Sized so half precision positions inside a sector resolve to about 0.03 pc, two orders below anything visible.
// Status: stylized. Source: endurance design choice, see note.
#define CELL_PC (32.0f)

// dN/dm proportional to m to the minus 1.3 on [0.08, 0.5) solar masses.
// Status: computed. Source: Kroupa, P., 2001. On the variation of the initial mass function. MNRAS 322, 231.
#define IMF_ALPHA_LOW (1.3f)

// dN/dm proportional to m to the minus 2.3 on [0.5, 60] solar masses, continuous at the break.
// Status: computed. Source: Kroupa, P., 2001. On the variation of the initial mass function. MNRAS 322, 231.
#define IMF_ALPHA_HIGH (2.3f)

// The brown dwarf segment below 0.08 solar masses is truncated. Named stylization.
// Status: computed. Source: Kroupa, P., 2001. On the variation of the initial mass function. MNRAS 322, 231.
#define IMF_M_MIN (0.08f)

// Break between the two power law segments.
// Status: computed. Source: Kroupa, P., 2001. On the variation of the initial mass function. MNRAS 322, 231.
#define IMF_M_BREAK (0.5f)

// Upper truncation of the sampled mass function.
// Status: computed. Source: Kroupa, P., 2001. On the variation of the initial mass function. MNRAS 322, 231.
#define IMF_M_MAX (60.0f)

// Probability that a mass draw lands in the low segment, from the closed form segment integrals. Golden checked.
// Status: derived. Source: Kroupa, P., 2001. On the variation of the initial mass function. MNRAS 322, 231.
#define IMF_P1 (0.7608823653770327f)

// Mean luminosity per star over the whole mass function in solar units, exact piecewise power law integration. Dominated by the rare bright end, which is what makes the far cascade honest.
// Status: derived. Source: Kroupa, P., 2001. On the variation of the initial mass function. MNRAS 322, 231. Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define IMF_MEAN_L (651.7557292653664f)

// L proportional to m to the 2.3 below the first knot.
// Status: computed. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_EXPONENT_1 (2.3f)

// The main sequence workhorse segment, anchored at L(1) = 1.
// Status: computed. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_EXPONENT_2 (4.0f)

// Intermediate mass segment.
// Status: computed. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_EXPONENT_3 (3.5f)

// Radiation pressure flattens the relation toward linear at the top.
// Status: computed. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_EXPONENT_4 (1.0f)

// Status: computed. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_KNOT_1 (0.43f)

// Status: computed. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_KNOT_2 (2.0f)

// Status: computed. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_KNOT_3 (55.0f)

// The folklore coefficients are discontinuous at the knots, so these are solved for C0 continuity; 0.238175, within 4 percent of the fits they approximate. The ml_continuity golden holds the knots to a relative gap under 1e-6.
// Status: derived. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_COEFF_1 (0.23817511001034142f)

// Square root of two, solved for continuity at the second knot.
// Status: derived. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_COEFF_3 (1.4142135623730951f)

// 31726.47, solved for continuity at the third knot.
// Status: derived. Source: Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491.
#define ML_COEFF_4 (31726.467657147088f)

// R = 1.06 m to the 0.945 below the knot.
// Status: computed. Source: Demircan, O. and Kahraman, G., 1991. Stellar mass-luminosity and mass-radius relations. Ap&SS 181, 313.
#define MR_LOW_COEFF (1.06f)

// Status: computed. Source: Demircan, O. and Kahraman, G., 1991. Stellar mass-luminosity and mass-radius relations. Ap&SS 181, 313.
#define MR_LOW_EXP (0.945f)

// Status: computed. Source: Demircan, O. and Kahraman, G., 1991. Stellar mass-luminosity and mass-radius relations. Ap&SS 181, 313.
#define MR_HIGH_EXP (0.555f)

// Status: computed. Source: Demircan, O. and Kahraman, G., 1991. Stellar mass-luminosity and mass-radius relations. Ap&SS 181, 313.
#define MR_KNOT (1.66f)

// Re-solved for continuity at the knot: 1.291659, 2.9 percent below the cited 1.33.
// Status: derived. Source: Demircan, O. and Kahraman, G., 1991. Stellar mass-luminosity and mass-radius relations. Ap&SS 181, 313.
#define MR_HIGH_COEFF (1.2916594319462866f)

// IAU nominal solar effective temperature in kelvin.
// Status: computed. Source: IAU 2015 Resolution B3 on recommended nominal conversion constants for selected solar and planetary properties.
#define T_SUN (5772.0f)

// Lower temperature clamp. The mass floor keeps every rendered star above 3000 K, so this never binds; it stands guard for future population changes.
// Status: stylized. Source: endurance design choice, see note.
#define T_CLAMP_LOW (2400.0f)

// Upper temperature clamp. Binds above about 33 solar masses, where the honest temperature would reach 60000 K; it keeps O stars inside the range where the chromaticity fit behaves.
// Status: stylized. Source: endurance design choice, see note.
#define T_CLAMP_HIGH (45000.0f)

// The Kim approximation to the CIE Planckian locus is valid to 25000 K; hotter stars use the 25000 K chromaticity while keeping their true luminosity.
// Status: stylized. Source: Kim, B. et al., 2002. Design of advanced color temperature control system for HDTV applications. J. Korean Phys. Soc. 41, 865.
#define CHROMA_T_MAX (25000.0f)

// Lower validity bound of the locus fit. The temperature clamp keeps stars above it.
// Status: computed. Source: Kim, B. et al., 2002. Design of advanced color temperature control system for HDTV applications. J. Korean Phys. Soc. 41, 865.
#define CHROMA_T_MIN (1667.0f)

// The one free aesthetic constant in the radiometry, mapping solar luminosities per square parsec to frame radiance. Frozen by eye against the default preset at the default camera.
// Status: stylized. Source: endurance design choice, see note.
#define K_EXPOSURE (0.3f)

// Proximity clamp on the inverse square law, so flying through a star saturates instead of dividing by zero.
// Status: stylized. Source: endurance design choice, see note.
#define D_MIN_PC (0.05f)

// Gaussian point spread sigma in pixels. An instrument response, not physics.
// Status: stylized. Source: endurance design choice, see note.
#define PSF_SIGMA_PX (1.1f)

// Point primitive side in sigmas. The Gaussian is renormalized for the truncation so integrated frame luminance stays within the flux golden's bar at any subpixel offset.
// Status: stylized. Source: endurance design choice, see note.
#define PSF_SUPPORT_SIGMAS (6.0f)

// Integral of the unit Gaussian over the six sigma point square: erf of 3 over root 2, squared. Dividing by it makes the truncated point spread integrate to one.
// Status: derived. Source: endurance design choice, see note.
#define PSF_TRUNCATION (0.9946076967722628f)

// Point primitives whose center leaves this multiple of the clip volume are culled in the vertex function. Hardware guard bands cull wide points at a device specific boundary, measured at 1.5 on M1 Pro; culling ourselves inside it makes the render deterministic across devices and lets the oracle rasterizer mirror it exactly.
// Status: contract. Source: endurance design choice, see note.
#define POINT_GUARD_NDC (1.4f)

// Per star radiance ceiling just under the half float maximum of 65504, so a close flyby saturates cleanly instead of writing infinity into the accumulation target.
// Status: stylized. Source: endurance design choice, see note.
#define FLUX_CLAMP (60000.0f)

// A cascade cell's Gaussian footprint sigma as a fraction of its apparent angular radius, floored at the point spread sigma. A near cell renders as a soft glow the size it actually subtends instead of a false star. At 1.1, sigma is 0.55 of the cell spacing, which is where a lattice of Gaussians tiles flat: any less underfills along shared faces, and those seams stack coherently down lattice aligned sight lines into dark bands. The Gaussian stays normalized, so the lod and flux accounting is unchanged.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_SPLAT_SIGMA (1.1f)

// A cascade splat whose peak pixel radiance falls below this is culled in the vertex function: far under the tone map's darkest representable step, but its footprint would still burn fill rate. The near field's underexposed cascade is almost entirely culled by this, which is what keeps the frame budget.
// Status: stylized. Source: endurance design choice, see note.
#define SPLAT_CULL_LUMA (2e-07f)

// Point primitive size ceiling in pixels, just under Metal's limit. The sigma is capped at a sixth of this first, so a huge near cell renders as a smaller soft blob instead of a Gaussian sliced off at one sigma, which reads as a hard edged square; the support always spans six sigmas and the truncation correction stays exact.
// Status: stylized. Source: endurance design choice, see note.
#define SPLAT_SIZE_CAP_PX (500.0f)

// Base wavelength of the ridged noise. This is noise, not gravity; the exponents were tuned by eye against SVS 14950 and the Millennium Run morphology, which is the honest way to say the filaments are painted.
// Status: stylized. Source: Springel, V. et al., 2005. Simulations of the formation, evolution and clustering of galaxies and quasars. Nature 435, 629. NASA SVS 14950, 2026. Flying Through Galaxies. Goddard Space Flight Center Conceptual Image Lab.
#define WEB_WAVELENGTH (1100.0f)

// Status: stylized. Source: Ebert, D. et al., 2003. Texturing and Modeling: A Procedural Approach, 3rd ed. Morgan Kaufmann.
#define WEB_OCTAVES (4u)

// Slightly off 2 so octave lattices never align.
// Status: stylized. Source: Ebert, D. et al., 2003. Texturing and Modeling: A Procedural Approach, 3rd ed. Morgan Kaufmann.
#define WEB_LACUNARITY (2.03f)

// Status: stylized. Source: Ebert, D. et al., 2003. Texturing and Modeling: A Procedural Approach, 3rd ed. Morgan Kaufmann.
#define WEB_GAIN (0.55f)

// Void threshold on the squared ridged sum: g is proportional to max(0, v squared minus this). Zeroes about forty percent of space; chosen at freeze against the voids golden and the look of the default still.
// Status: stylized. Source: endurance design choice, see note.
#define WEB_FLOOR (0.2f)

// Monte Carlo mean of max(0, v squared minus WEB_FLOOR) at GEN_VERSION freeze, 4e6 samples of the calibration stream. Dividing by it gives the web field spatial mean 1; the web_mean golden guards drift.
// Status: derived. Source: endurance design choice, see note.
#define WEB_MEAN_NORM (0.1102813474627931f)

// Exponential disk scale length in parsecs.
// Status: computed. Source: Bland-Hawthorn, J. and Gerhard, O., 2016. The galaxy in context: structural, kinematic, and integrated properties. ARA&A 54, 529.
#define DISK_SCALE_LEN (2600.0f)

// Exponential disk scale height in parsecs.
// Status: computed. Source: Bland-Hawthorn, J. and Gerhard, O., 2016. The galaxy in context: structural, kinematic, and integrated properties. ARA&A 54, 529.
#define DISK_SCALE_HEIGHT (300.0f)

// Status: stylized. Source: Bland-Hawthorn, J. and Gerhard, O., 2016. The galaxy in context: structural, kinematic, and integrated properties. ARA&A 54, 529.
#define ARM_COUNT (2u)

// Logarithmic arm pitch angle in degrees.
// Status: computed. Source: Bland-Hawthorn, J. and Gerhard, O., 2016. The galaxy in context: structural, kinematic, and integrated properties. ARA&A 54, 529.
#define ARM_PITCH (12.5f)

// Arm to interarm density ratio. The arm term is a density painting, not a density wave; no Lin and Shu dynamics.
// Status: stylized. Source: Lin, C. C. and Shu, F. H., 1964. On the spiral structure of disk galaxies. ApJ 140, 646.
#define ARM_CONTRAST (3.0f)

// Exponent on the raised cosine arm profile. The profile's spatial mean is 3/8, folded into the arm normalization.
// Status: stylized. Source: endurance design choice, see note.
#define ARM_SHARPNESS (2.0f)

// Gaussian bulge sigma in parsecs.
// Status: stylized. Source: Bland-Hawthorn, J. and Gerhard, O., 2016. The galaxy in context: structural, kinematic, and integrated properties. ARA&A 54, 529.
#define BULGE_SIGMA_PC (600.0f)

// Bulge central density relative to the disk center.
// Status: stylized. Source: endurance design choice, see note.
#define BULGE_WEIGHT (2.0f)

// Monte Carlo mean of the raw spiral density over the normalization box, 16 kpc square by 2 kpc tall, at GEN_VERSION freeze. Dividing by it gives the field spatial mean 1 over that box.
// Status: derived. Source: endurance design choice, see note.
#define SPIRAL_MEAN_NORM (0.05298883296932469f)

// Half width in x and y of the box the spiral normalization is measured over.
// Status: stylized. Source: endurance design choice, see note.
#define SPIRAL_NORM_BOX_R (8000.0f)

// Half height in z of the spiral normalization box.
// Status: stylized. Source: endurance design choice, see note.
#define SPIRAL_NORM_BOX_H (1000.0f)

// Cap on the expected star count per sector, bounding the cost of the deepest filament knot.
// Status: stylized. Source: endurance design choice, see note.
#define LAMBDA_MAX (8192.0f)

// Each scroll detent multiplies the view scale by this inward or its inverse outward.
// Status: stylized. Source: endurance design choice, see note.
#define ZOOM_DETENT (0.85f)

// Half life of the critically damped approach in log view scale. Log space is the whole trick: the rate is constant per octave of scale, so the pull never slams near the target or crawls far from it.
// Status: stylized. Source: endurance design choice, see note.
#define ZOOM_DAMP_MS (90.0f)

// View scale floor in parsecs.
// Status: stylized. Source: endurance design choice, see note.
#define ZOOM_CLAMP_MIN (0.2f)

// View scale ceiling in parsecs, wider than a galaxy.
// Status: stylized. Source: endurance design choice, see note.
#define ZOOM_CLAMP_MAX (65536.0f)

// Flight and pan speed per second as a multiple of the view scale. Speed is altitude, the Spore and Google Earth rule.
// Status: stylized. Source: endurance design choice, see note.
#define SPEED_PER_SCALE (0.6f)

// Shift multiplies translation speed by this.
// Status: stylized. Source: endurance design choice, see note.
#define BOOST_FACTOR (6.0f)

// The nearest rendered star within this cone of the view ray wins the pick.
// Status: stylized. Source: endurance design choice, see note.
#define PICK_CONE_DEG (2.5f)

// Vertical field of view, shared with gargantua's camera.
// Status: stylized. Source: endurance design choice, see note.
#define FOV_Y_DEG (50.0f)

// Star streaming pauses when the view scale exceeds this; panning a galaxy view generates nothing.
// Status: stylized. Source: endurance design choice, see note.
#define STARS_CUTOFF_PC (400.0f)

// Streaming resumes only when the view scale falls below the cutoff divided by this.
// Status: stylized. Source: endurance design choice, see note.
#define STARS_CUTOFF_HYST (1.25f)

// Coarsest cascade level; a 65 kpc cell, wider than a galaxy.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_K_MAX (11u)

// A cascade cell splits into its eight children when its apparent size crosses this, cross faded over LOD_FADE_FRAC of the band above it with weights that telescope to one along any ancestor chain. Sets the far field's angular resolution; the census scales with its inverse cube, which is why it is not smaller.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_SPLIT_DEG (10.0f)

// The spiral's split threshold. An island galaxy is one bright compact object on black, so the surface brightness gate already prunes almost everything and the survivors can afford fine angular resolution; the space filling fields stay at CASCADE_SPLIT_DEG because fog needs none.
// Status: stylized. Source: endurance design choice, see note.
#define SPIRAL_SPLIT_DEG (1.5f)

// Cells below this surface brightness, power over size squared in solar luminosities per square parsec, do not split: a void has no structure worth resolving, and gating refinement is what keeps the census to tens of thousands. Surface brightness rather than density, so a galaxy diluted inside a 65 kpc cell still refines down to its disk. Ramped over a factor of two so the gate cross fades like the angular split.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_REFINE_SB (500.0f)

// Root region half width in top level cells; the reach of the far field, about 295 kpc. Roots fade by distance to the box edge because they have no ancestors to ramp them in.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_ROOT_HALF (4u)

// Hard bound on emitted splats, sizing the buffers; forty percent above the worst measured census so no camera position can overrun it.
// Status: contract. Source: endurance design choice, see note.
#define CASCADE_SPLAT_CAP (163840u)

// Cascade exposure while resolved stars are on. The population's honest aggregate obeys Olbers: at 78 solar luminosities per cubic parsec over the cascade's reach, the sky integral outshines every individual star at any exposure constant, so the near field deliberately underexposes the far aggregate the way a camera exposed for stars cannot see airglow. The one deliberate radiometric departure, crossfaded away at the star cutoff.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_NEAR_GAIN (0.002f)

// Cascade exposure once stars are faded out, for the web and uniform fields, chosen so the mean far field tone maps to structured glow rather than white; those fields fill all of space and their honest far view is an Olbers wall. Level swap conservation is unaffected because the gain is uniform across levels at any instant.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_FAR_GAIN (0.017f)

// Near cascade exposure inside the spiral: high enough that the disk reads as a milky band from within.
// Status: stylized. Source: endurance design choice, see note.
#define SPIRAL_NEAR_GAIN (0.03f)

// Far cascade exposure for the spiral: the honest aggregate. An island galaxy at tens of kiloparsecs has the surface brightness of a long exposure photograph only when exposed for it, and there is no Olbers integral to fight because the field decays.
// Status: stylized. Source: endurance design choice, see note.
#define SPIRAL_FAR_GAIN (1.0f)

// First cascade level whose cells average g at the full stratified sample count; finer cells, smooth at cell scale, use half the samples per axis. Every cell is a mean because a center sample aliases anything smaller than the cell into lattice blocks and split handoffs then disagree about the same volume, which reads as seams along cell planes.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_SAMPLE_LEVEL (3u)

// Stratified samples per axis for coarse cell means, 64 per cell. Coarse levels rebuild only when the camera crosses one of their own cells, so the cost stays off the frame loop.
// Status: stylized. Source: endurance design choice, see note.
#define CASCADE_SAMPLES_PER_AXIS (4u)

// Luminosity weighted population mean chromaticity, red, measured at GEN_VERSION freeze by quadrature over the mass function. Close to the 25000 K locus because the mean is dominated by the hot bright end. One color for the whole far sky; a population tinted cascade is roadmap.
// Status: derived. Source: Kim, B. et al., 2002. Design of advanced color temperature control system for HDTV applications. J. Korean Phys. Soc. 41, 865.
#define CASCADE_CHROMA_R (0.7283479824903675f)

// Luminosity weighted population mean chromaticity, green.
// Status: derived. Source: Kim, B. et al., 2002. Design of advanced color temperature control system for HDTV applications. J. Korean Phys. Soc. 41, 865.
#define CASCADE_CHROMA_G (0.987567878864836f)

// Luminosity weighted population mean chromaticity, blue.
// Status: derived. Source: Kim, B. et al., 2002. Design of advanced color temperature control system for HDTV applications. J. Korean Phys. Soc. 41, 865.
#define CASCADE_CHROMA_B (1.9236408886055534f)

// Fraction of a level region's half width over which cells cross fade in radiance at the boundary. Radiance weighting, not dither: additive emission needs no ordering, and a continuous weight is what keeps the lod_step golden under its bar.
// Status: stylized. Source: endurance design choice, see note.
#define LOD_FADE_FRAC (0.15f)

// The arena is budgeted before it is allocated at the smaller of this fraction of the device's recommended working set and the absolute cap. Over budget configurations are refused with exit code 2.
// Status: contract. Source: endurance design choice, see note.
#define MEMORY_BUDGET_FRACTION (0.1f)

// Absolute arena budget cap in bytes.
// Status: contract. Source: endurance design choice, see note.
#define MEMORY_BUDGET_CAP (96000000.0f)

// Arena capacity as a multiple of the expected star count, absorbing Poisson and density field variance; the spawn sits on a filament where the field runs at two and a half times the mean, and the default preset must hold it and its Poisson tail without shedding. Capacity clamps to the memory budget, so the max preset keeps the 96 MB contract and instead sheds its farthest sectors under pressure, nearest first retention.
// Status: stylized. Source: endurance design choice, see note.
#define ARENA_HEADROOM (4.0f)

// Exchange rate from gargantua's geometrized units to starfield displacement. Zero treats the background as at infinity; a nonzero rate buys parallax during dolly at the cost of rebakes.
// Status: stylized. Source: endurance design choice, see note.
#define PARALLAX_PC_PER_UNIT (0.0f)

#endif
