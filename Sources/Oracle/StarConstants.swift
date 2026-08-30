/// A value that can be written as a Metal literal.
public protocol ConstantValue: Sendable {
    var metalLiteral: String { get }
}

extension Double: ConstantValue {
    public var metalLiteral: String {
        var text = "\(self)"
        if !text.contains(".") && !text.contains("e") { text += ".0" }
        return text + "f"
    }
}

extension UInt32: ConstantValue {
    public var metalLiteral: String { "\(self)u" }
}

/// Where a number stands relative to the physics it claims.
public enum ConstantStatus: String, Sendable {
    /// Taken from a cited source.
    case computed
    /// Chosen to look good on a monitor; the image, not the math, is the judge.
    case stylized
    /// Computed from other constants in this table and golden checked.
    case derived
    /// Part of the determinism contract; changing it bumps GEN_VERSION.
    case contract
}

/// Anything the generated Metal header can carry.
public protocol ConstantEntry: Sendable {
    var symbol: String { get }
    var metalLiteral: String { get }
    var status: ConstantStatus { get }
    var source: String { get }
    var note: String { get }
}

/// One named number together with its status and where it came from. Nothing
/// numeric ships without one of these, so a reader can always trace a figure
/// to a source or to an admitted fudge.
public struct Constant<Value: ConstantValue>: ConstantEntry {
    public let symbol: String
    public let value: Value
    public let status: ConstantStatus
    public let source: String
    public let note: String

    public init(_ symbol: String, _ value: Value, status: ConstantStatus, source: String, note: String = "") {
        self.symbol = symbol
        self.value = value
        self.status = status
        self.source = source
        self.note = note
    }

    public var metalLiteral: String { value.metalLiteral }
}

/// The single source of truth for every constant used by the generator, the
/// renderer and the oracle. Distances are in parsecs, masses and luminosities
/// in solar units.
public enum StarConstants {
    static let kroupa = "Kroupa, P., 2001. On the variation of the initial mass function. MNRAS 322, 231."
    static let demircan = "Demircan, O. and Kahraman, G., 1991. Stellar mass-luminosity and mass-radius relations. Ap&SS 181, 313."
    static let eker = "Eker, Z. et al., 2018. Interrelated main-sequence mass-luminosity, mass-radius, and mass-effective temperature relations. MNRAS 479, 5491."
    static let iau = "IAU 2015 Resolution B3 on recommended nominal conversion constants for selected solar and planetary properties."
    static let kim = "Kim, B. et al., 2002. Design of advanced color temperature control system for HDTV applications. J. Korean Phys. Soc. 41, 865."
    static let cox = "Cox, A. N. (ed.), 2000. Allen's Astrophysical Quantities, 4th ed. Springer."
    static let blandHawthorn = "Bland-Hawthorn, J. and Gerhard, O., 2016. The galaxy in context: structural, kinematic, and integrated properties. ARA&A 54, 529."
    static let steele = "Steele, G., Lea, D. and Flood, C., 2014. Fast splittable pseudorandom number generators. OOPSLA 2014."
    static let ebert = "Ebert, D. et al., 2003. Texturing and Modeling: A Procedural Approach, 3rd ed. Morgan Kaufmann."
    static let springel = "Springel, V. et al., 2005. Simulations of the formation, evolution and clustering of galaxies and quasars. Nature 435, 629."
    static let svs = "NASA SVS 14950, 2026. Flying Through Galaxies. Goddard Space Flight Center Conceptual Image Lab."
    static let linShu = "Lin, C. C. and Shu, F. H., 1964. On the spiral structure of disk galaxies. ApJ 140, 646."
    public static let design = "endurance design choice, see note."

    // MARK: The determinism contract

    public static let genVersion = Constant<UInt32>(
        "GEN_VERSION", 1,
        status: .contract,
        source: design,
        note: "Any change to a constant, a formula or a draw order bumps this, and every golden is keyed by it.")

    public static let drawsPerStar = Constant<UInt32>(
        "DRAWS_PER_STAR", 16,
        status: .contract,
        source: design,
        note: "Uniforms consumed per star in fixed order whether or not a branch uses them: nine for three candidate position triples, three acceptance draws, one mass draw, three spares. Fixed consumption means a refactor cannot silently shift a stream.")

    public static let poissonCountCap = Constant<UInt32>(
        "POISSON_COUNT_CAP", 32768,
        status: .contract,
        source: design,
        note: "Defensive bound on the Knuth arrival loop, four times LAMBDA_MAX. A draw this far into the tail has probability indistinguishable from zero; the cap exists so the loop provably terminates.")

    // MARK: Population

    public static let n0Density = Constant<Double>(
        "N0_DENSITY", 0.12,
        status: .computed,
        source: cox,
        note: "Local stellar number density in stars per cubic parsec, all masses, solar neighbourhood.")

    public static let cellPc = Constant<Double>(
        "CELL_PC", 32.0,
        status: .stylized,
        source: design,
        note: "Sector edge length in parsecs. Sized so half precision positions inside a sector resolve to about 0.03 pc, two orders below anything visible.")

    public static let imfAlphaLow = Constant<Double>(
        "IMF_ALPHA_LOW", 1.3,
        status: .computed,
        source: kroupa,
        note: "dN/dm proportional to m to the minus 1.3 on [0.08, 0.5) solar masses.")

    public static let imfAlphaHigh = Constant<Double>(
        "IMF_ALPHA_HIGH", 2.3,
        status: .computed,
        source: kroupa,
        note: "dN/dm proportional to m to the minus 2.3 on [0.5, 60] solar masses, continuous at the break.")

    public static let imfMassMin = Constant<Double>(
        "IMF_M_MIN", 0.08,
        status: .computed,
        source: kroupa,
        note: "The brown dwarf segment below 0.08 solar masses is truncated. Named stylization.")

    public static let imfMassBreak = Constant<Double>(
        "IMF_M_BREAK", 0.5,
        status: .computed,
        source: kroupa,
        note: "Break between the two power law segments.")

    public static let imfMassMax = Constant<Double>(
        "IMF_M_MAX", 60.0,
        status: .computed,
        source: kroupa,
        note: "Upper truncation of the sampled mass function.")

    public static let imfP1 = Constant<Double>(
        "IMF_P1", Imf.lowSegmentProbability,
        status: .derived,
        source: kroupa,
        note: "Probability that a mass draw lands in the low segment, from the closed form segment integrals. Golden checked.")

    public static let imfMeanL = Constant<Double>(
        "IMF_MEAN_L", Imf.meanLuminosity,
        status: .derived,
        source: kroupa + " " + eker,
        note: "Mean luminosity per star over the whole mass function in solar units, exact piecewise power law integration. Dominated by the rare bright end, which is what makes the far cascade honest.")

    // MARK: Mass to luminosity

    public static let mlExponent1 = Constant<Double>(
        "ML_EXPONENT_1", 2.3,
        status: .computed,
        source: eker,
        note: "L proportional to m to the 2.3 below the first knot.")

    public static let mlExponent2 = Constant<Double>(
        "ML_EXPONENT_2", 4.0,
        status: .computed,
        source: eker,
        note: "The main sequence workhorse segment, anchored at L(1) = 1.")

    public static let mlExponent3 = Constant<Double>(
        "ML_EXPONENT_3", 3.5,
        status: .computed,
        source: eker,
        note: "Intermediate mass segment.")

    public static let mlExponent4 = Constant<Double>(
        "ML_EXPONENT_4", 1.0,
        status: .computed,
        source: eker,
        note: "Radiation pressure flattens the relation toward linear at the top.")

    public static let mlKnot1 = Constant<Double>(
        "ML_KNOT_1", 0.43,
        status: .computed,
        source: eker)

    public static let mlKnot2 = Constant<Double>(
        "ML_KNOT_2", 2.0,
        status: .computed,
        source: eker)

    public static let mlKnot3 = Constant<Double>(
        "ML_KNOT_3", 55.0,
        status: .computed,
        source: eker)

    public static let mlCoefficient1 = Constant<Double>(
        "ML_COEFF_1", Photometry.mlCoefficient1,
        status: .derived,
        source: eker,
        note: "The folklore coefficients are discontinuous at the knots, so these are solved for C0 continuity; 0.238175, within 4 percent of the fits they approximate. The ml_continuity golden holds the knots to a relative gap under 1e-6.")

    public static let mlCoefficient3 = Constant<Double>(
        "ML_COEFF_3", Photometry.mlCoefficient3,
        status: .derived,
        source: eker,
        note: "Square root of two, solved for continuity at the second knot.")

    public static let mlCoefficient4 = Constant<Double>(
        "ML_COEFF_4", Photometry.mlCoefficient4,
        status: .derived,
        source: eker,
        note: "31726.47, solved for continuity at the third knot.")

    // MARK: Mass to radius

    public static let mrLowCoefficient = Constant<Double>(
        "MR_LOW_COEFF", 1.06,
        status: .computed,
        source: demircan,
        note: "R = 1.06 m to the 0.945 below the knot.")

    public static let mrLowExponent = Constant<Double>(
        "MR_LOW_EXP", 0.945,
        status: .computed,
        source: demircan)

    public static let mrHighExponent = Constant<Double>(
        "MR_HIGH_EXP", 0.555,
        status: .computed,
        source: demircan)

    public static let mrKnot = Constant<Double>(
        "MR_KNOT", 1.66,
        status: .computed,
        source: demircan)

    public static let mrHighCoefficient = Constant<Double>(
        "MR_HIGH_COEFF", Photometry.mrHighCoefficient,
        status: .derived,
        source: demircan,
        note: "Re-solved for continuity at the knot: 1.291659, 2.9 percent below the cited 1.33.")

    // MARK: Temperature and chromaticity

    public static let tSun = Constant<Double>(
        "T_SUN", 5772.0,
        status: .computed,
        source: iau,
        note: "IAU nominal solar effective temperature in kelvin.")

    public static let tClampLow = Constant<Double>(
        "T_CLAMP_LOW", 2400.0,
        status: .stylized,
        source: design,
        note: "Lower temperature clamp. The mass floor keeps every rendered star above 3000 K, so this never binds; it stands guard for future population changes.")

    public static let tClampHigh = Constant<Double>(
        "T_CLAMP_HIGH", 45000.0,
        status: .stylized,
        source: design,
        note: "Upper temperature clamp. Binds above about 33 solar masses, where the honest temperature would reach 60000 K; it keeps O stars inside the range where the chromaticity fit behaves.")

    public static let chromaTemperatureMax = Constant<Double>(
        "CHROMA_T_MAX", 25000.0,
        status: .stylized,
        source: kim,
        note: "The Kim approximation to the CIE Planckian locus is valid to 25000 K; hotter stars use the 25000 K chromaticity while keeping their true luminosity.")

    public static let chromaTemperatureMin = Constant<Double>(
        "CHROMA_T_MIN", 1667.0,
        status: .computed,
        source: kim,
        note: "Lower validity bound of the locus fit. The temperature clamp keeps stars above it.")

    // MARK: Radiometry

    public static let kExposure = Constant<Double>(
        "K_EXPOSURE", 0.3,
        status: .stylized,
        source: design,
        note: "The one free aesthetic constant in the radiometry, mapping solar luminosities per square parsec to frame radiance. Frozen by eye against the default preset at the default camera.")

    public static let dMinPc = Constant<Double>(
        "D_MIN_PC", 0.05,
        status: .stylized,
        source: design,
        note: "Proximity clamp on the inverse square law, so flying through a star saturates instead of dividing by zero.")

    public static let psfSigmaPx = Constant<Double>(
        "PSF_SIGMA_PX", 1.1,
        status: .stylized,
        source: design,
        note: "Gaussian point spread sigma in pixels. An instrument response, not physics.")

    public static let psfSupportSigmas = Constant<Double>(
        "PSF_SUPPORT_SIGMAS", 6.0,
        status: .stylized,
        source: design,
        note: "Point primitive side in sigmas. The Gaussian is renormalized for the truncation so integrated frame luminance stays within the flux golden's bar at any subpixel offset.")

    public static let psfTruncation = Constant<Double>(
        "PSF_TRUNCATION", 0.9946076967722628,
        status: .derived,
        source: design,
        note: "Integral of the unit Gaussian over the six sigma point square: erf of 3 over root 2, squared. Dividing by it makes the truncated point spread integrate to one.")

    public static let pointGuardNdc = Constant<Double>(
        "POINT_GUARD_NDC", 1.4,
        status: .contract,
        source: design,
        note: "Point primitives whose center leaves this multiple of the clip volume are culled in the vertex function. Hardware guard bands cull wide points at a device specific boundary, measured at 1.5 on M1 Pro; culling ourselves inside it makes the render deterministic across devices and lets the oracle rasterizer mirror it exactly.")

    public static let fluxClamp = Constant<Double>(
        "FLUX_CLAMP", 60000.0,
        status: .stylized,
        source: design,
        note: "Per star radiance ceiling just under the half float maximum of 65504, so a close flyby saturates cleanly instead of writing infinity into the accumulation target.")

    // MARK: The web field

    public static let webWavelengthPc = Constant<Double>(
        "WEB_WAVELENGTH", 1100.0,
        status: .stylized,
        source: springel + " " + svs,
        note: "Base wavelength of the ridged noise. This is noise, not gravity; the exponents were tuned by eye against SVS 14950 and the Millennium Run morphology, which is the honest way to say the filaments are painted.")

    public static let webOctaves = Constant<UInt32>(
        "WEB_OCTAVES", 4,
        status: .stylized,
        source: ebert)

    public static let webLacunarity = Constant<Double>(
        "WEB_LACUNARITY", 2.03,
        status: .stylized,
        source: ebert,
        note: "Slightly off 2 so octave lattices never align.")

    public static let webGain = Constant<Double>(
        "WEB_GAIN", 0.55,
        status: .stylized,
        source: ebert)

    public static let webFloor = Constant<Double>(
        "WEB_FLOOR", 0.20,
        status: .stylized,
        source: design,
        note: "Void threshold on the squared ridged sum: g is proportional to max(0, v squared minus this). Zeroes about forty percent of space; chosen at freeze against the voids golden and the look of the default still.")

    public static let webMeanNorm = Constant<Double>(
        "WEB_MEAN_NORM", 0.1102813474627931,
        status: .derived,
        source: design,
        note: "Monte Carlo mean of max(0, v squared minus WEB_FLOOR) at GEN_VERSION freeze, 4e6 samples of the calibration stream. Dividing by it gives the web field spatial mean 1; the web_mean golden guards drift.")

    // MARK: The spiral field

    public static let diskScaleLength = Constant<Double>(
        "DISK_SCALE_LEN", 2600.0,
        status: .computed,
        source: blandHawthorn,
        note: "Exponential disk scale length in parsecs.")

    public static let diskScaleHeight = Constant<Double>(
        "DISK_SCALE_HEIGHT", 300.0,
        status: .computed,
        source: blandHawthorn,
        note: "Exponential disk scale height in parsecs.")

    public static let armCount = Constant<UInt32>(
        "ARM_COUNT", 2,
        status: .stylized,
        source: blandHawthorn)

    public static let armPitchDegrees = Constant<Double>(
        "ARM_PITCH", 12.5,
        status: .computed,
        source: blandHawthorn,
        note: "Logarithmic arm pitch angle in degrees.")

    public static let armContrast = Constant<Double>(
        "ARM_CONTRAST", 3.0,
        status: .stylized,
        source: linShu,
        note: "Arm to interarm density ratio. The arm term is a density painting, not a density wave; no Lin and Shu dynamics.")

    public static let armSharpness = Constant<Double>(
        "ARM_SHARPNESS", 2.0,
        status: .stylized,
        source: design,
        note: "Exponent on the raised cosine arm profile. The profile's spatial mean is 3/8, folded into the arm normalization.")

    public static let bulgeSigmaPc = Constant<Double>(
        "BULGE_SIGMA_PC", 600.0,
        status: .stylized,
        source: blandHawthorn,
        note: "Gaussian bulge sigma in parsecs.")

    public static let bulgeWeight = Constant<Double>(
        "BULGE_WEIGHT", 2.0,
        status: .stylized,
        source: design,
        note: "Bulge central density relative to the disk center.")

    public static let spiralMeanNorm = Constant<Double>(
        "SPIRAL_MEAN_NORM", 0.05298883296932469,
        status: .derived,
        source: design,
        note: "Monte Carlo mean of the raw spiral density over the normalization box, 16 kpc square by 2 kpc tall, at GEN_VERSION freeze. Dividing by it gives the field spatial mean 1 over that box.")

    public static let spiralNormBoxRadiusPc = Constant<Double>(
        "SPIRAL_NORM_BOX_R", 8000.0,
        status: .stylized,
        source: design,
        note: "Half width in x and y of the box the spiral normalization is measured over.")

    public static let spiralNormBoxHeightPc = Constant<Double>(
        "SPIRAL_NORM_BOX_H", 1000.0,
        status: .stylized,
        source: design,
        note: "Half height in z of the spiral normalization box.")

    // MARK: Counting

    public static let lambdaMax = Constant<Double>(
        "LAMBDA_MAX", 8192.0,
        status: .stylized,
        source: design,
        note: "Cap on the expected star count per sector, bounding the cost of the deepest filament knot.")

    // MARK: The camera

    public static let zoomDetent = Constant<Double>(
        "ZOOM_DETENT", 0.85,
        status: .stylized,
        source: design,
        note: "Each scroll detent multiplies the view scale by this inward or its inverse outward.")

    public static let zoomDampMs = Constant<Double>(
        "ZOOM_DAMP_MS", 90.0,
        status: .stylized,
        source: design,
        note: "Half life of the critically damped approach in log view scale. Log space is the whole trick: the rate is constant per octave of scale, so the pull never slams near the target or crawls far from it.")

    public static let zoomClampMin = Constant<Double>(
        "ZOOM_CLAMP_MIN", 0.2,
        status: .stylized,
        source: design,
        note: "View scale floor in parsecs.")

    public static let zoomClampMax = Constant<Double>(
        "ZOOM_CLAMP_MAX", 65536.0,
        status: .stylized,
        source: design,
        note: "View scale ceiling in parsecs, wider than a galaxy.")

    public static let speedPerScale = Constant<Double>(
        "SPEED_PER_SCALE", 0.6,
        status: .stylized,
        source: design,
        note: "Flight and pan speed per second as a multiple of the view scale. Speed is altitude, the Spore and Google Earth rule.")

    public static let boostFactor = Constant<Double>(
        "BOOST_FACTOR", 6.0,
        status: .stylized,
        source: design,
        note: "Shift multiplies translation speed by this.")

    public static let pickConeDegrees = Constant<Double>(
        "PICK_CONE_DEG", 2.5,
        status: .stylized,
        source: design,
        note: "The nearest rendered star within this cone of the view ray wins the pick.")

    public static let fovYDegrees = Constant<Double>(
        "FOV_Y_DEG", 50.0,
        status: .stylized,
        source: design,
        note: "Vertical field of view, shared with gargantua's camera.")

    // MARK: Streaming and the far cascade

    public static let starsCutoffPc = Constant<Double>(
        "STARS_CUTOFF_PC", 400.0,
        status: .stylized,
        source: design,
        note: "Star streaming pauses when the view scale exceeds this; panning a galaxy view generates nothing.")

    public static let starsCutoffHysteresis = Constant<Double>(
        "STARS_CUTOFF_HYST", 1.25,
        status: .stylized,
        source: design,
        note: "Streaming resumes only when the view scale falls below the cutoff divided by this.")

    public static let cascadeKMax = Constant<UInt32>(
        "CASCADE_K_MAX", 11,
        status: .stylized,
        source: design,
        note: "Coarsest cascade level; a 65 kpc cell, wider than a galaxy.")

    public static let cascadeSplitDegrees = Constant<Double>(
        "CASCADE_SPLIT_DEG", 10.0,
        status: .stylized,
        source: design,
        note: "A cascade cell splits into its eight children when its apparent size crosses this, cross faded over LOD_FADE_FRAC of the band above it with weights that telescope to one along any ancestor chain. Sets the far field's angular resolution; the census scales with its inverse cube, which is why it is not smaller.")

    public static let cascadeRefineSurface = Constant<Double>(
        "CASCADE_REFINE_SB", 500.0,
        status: .stylized,
        source: design,
        note: "Cells below this surface brightness, power over size squared in solar luminosities per square parsec, do not split: a void has no structure worth resolving, and gating refinement is what keeps the census to tens of thousands. Surface brightness rather than density, so a galaxy diluted inside a 65 kpc cell still refines down to its disk. Ramped over a factor of two so the gate cross fades like the angular split.")

    public static let spiralSplitDegrees = Constant<Double>(
        "SPIRAL_SPLIT_DEG", 1.5,
        status: .stylized,
        source: design,
        note: "The spiral's split threshold. An island galaxy is one bright compact object on black, so the surface brightness gate already prunes almost everything and the survivors can afford fine angular resolution; the space filling fields stay at CASCADE_SPLIT_DEG because fog needs none.")

    public static let cascadeRootHalf = Constant<UInt32>(
        "CASCADE_ROOT_HALF", 4,
        status: .stylized,
        source: design,
        note: "Root region half width in top level cells; the reach of the far field, about 295 kpc. Roots fade by distance to the box edge because they have no ancestors to ramp them in.")

    public static let cascadeSplatCap = Constant<UInt32>(
        "CASCADE_SPLAT_CAP", 163840,
        status: .contract,
        source: design,
        note: "Hard bound on emitted splats, sizing the buffers; forty percent above the worst measured census so no camera position can overrun it.")

    public static let cascadeSplatSigma = Constant<Double>(
        "CASCADE_SPLAT_SIGMA", 1.1,
        status: .stylized,
        source: design,
        note: "A cascade cell's Gaussian footprint sigma as a fraction of its apparent angular radius, floored at the point spread sigma. A near cell renders as a soft glow the size it actually subtends instead of a false star. At 1.1, sigma is 0.55 of the cell spacing, which is where a lattice of Gaussians tiles flat: any less underfills along shared faces, and those seams stack coherently down lattice aligned sight lines into dark bands. The Gaussian stays normalized, so the lod and flux accounting is unchanged.")

    public static let splatCullLuma = Constant<Double>(
        "SPLAT_CULL_LUMA", 2e-7,
        status: .stylized,
        source: design,
        note: "A cascade splat whose peak pixel radiance falls below this is culled in the vertex function: far under the tone map's darkest representable step, but its footprint would still burn fill rate. The near field's underexposed cascade is almost entirely culled by this, which is what keeps the frame budget.")

    public static let splatSizeCapPx = Constant<Double>(
        "SPLAT_SIZE_CAP_PX", 500.0,
        status: .stylized,
        source: design,
        note: "Point primitive size ceiling in pixels, just under Metal's limit. The sigma is capped at a sixth of this first, so a huge near cell renders as a smaller soft blob instead of a Gaussian sliced off at one sigma, which reads as a hard edged square; the support always spans six sigmas and the truncation correction stays exact.")

    public static let cascadeNearGain = Constant<Double>(
        "CASCADE_NEAR_GAIN", 0.002,
        status: .stylized,
        source: design,
        note: "Cascade exposure while resolved stars are on. The population's honest aggregate obeys Olbers: at 78 solar luminosities per cubic parsec over the cascade's reach, the sky integral outshines every individual star at any exposure constant, so the near field deliberately underexposes the far aggregate the way a camera exposed for stars cannot see airglow. The one deliberate radiometric departure, crossfaded away at the star cutoff.")

    public static let cascadeFarGain = Constant<Double>(
        "CASCADE_FAR_GAIN", 0.017,
        status: .stylized,
        source: design,
        note: "Cascade exposure once stars are faded out, for the web and uniform fields, chosen so the mean far field tone maps to structured glow rather than white; those fields fill all of space and their honest far view is an Olbers wall. Level swap conservation is unaffected because the gain is uniform across levels at any instant.")

    public static let spiralNearGain = Constant<Double>(
        "SPIRAL_NEAR_GAIN", 0.03,
        status: .stylized,
        source: design,
        note: "Near cascade exposure inside the spiral: high enough that the disk reads as a milky band from within.")

    public static let spiralFarGain = Constant<Double>(
        "SPIRAL_FAR_GAIN", 1.0,
        status: .stylized,
        source: design,
        note: "Far cascade exposure for the spiral: the honest aggregate. An island galaxy at tens of kiloparsecs has the surface brightness of a long exposure photograph only when exposed for it, and there is no Olbers integral to fight because the field decays.")

    public static let cascadeChromaR = Constant<Double>(
        "CASCADE_CHROMA_R", 0.7283479824903675,
        status: .derived,
        source: kim,
        note: "Luminosity weighted population mean chromaticity, red, measured at GEN_VERSION freeze by quadrature over the mass function. Close to the 25000 K locus because the mean is dominated by the hot bright end. One color for the whole far sky; a population tinted cascade is roadmap.")

    public static let cascadeChromaG = Constant<Double>(
        "CASCADE_CHROMA_G", 0.987567878864836,
        status: .derived,
        source: kim,
        note: "Luminosity weighted population mean chromaticity, green.")

    public static let cascadeChromaB = Constant<Double>(
        "CASCADE_CHROMA_B", 1.9236408886055534,
        status: .derived,
        source: kim,
        note: "Luminosity weighted population mean chromaticity, blue.")

    public static let cascadeSampleLevel = Constant<UInt32>(
        "CASCADE_SAMPLE_LEVEL", 3,
        status: .stylized,
        source: design,
        note: "First cascade level whose cells average g at the full stratified sample count; finer cells, smooth at cell scale, use half the samples per axis. Every cell is a mean because a center sample aliases anything smaller than the cell into lattice blocks and split handoffs then disagree about the same volume, which reads as seams along cell planes.")

    public static let cascadeSamplesPerAxis = Constant<UInt32>(
        "CASCADE_SAMPLES_PER_AXIS", 4,
        status: .stylized,
        source: design,
        note: "Stratified samples per axis for coarse cell means, 64 per cell. Coarse levels rebuild only when the camera crosses one of their own cells, so the cost stays off the frame loop.")

    public static let lodFadeFrac = Constant<Double>(
        "LOD_FADE_FRAC", 0.15,
        status: .stylized,
        source: design,
        note: "Fraction of a level region's half width over which cells cross fade in radiance at the boundary. Radiance weighting, not dither: additive emission needs no ordering, and a continuous weight is what keeps the lod_step golden under its bar.")

    // MARK: Memory

    public static let memoryBudgetFraction = Constant<Double>(
        "MEMORY_BUDGET_FRACTION", 0.10,
        status: .contract,
        source: design,
        note: "The arena is budgeted before it is allocated at the smaller of this fraction of the device's recommended working set and the absolute cap. Over budget configurations are refused with exit code 2.")

    public static let memoryBudgetCapBytes = Constant<Double>(
        "MEMORY_BUDGET_CAP", 96.0e6,
        status: .contract,
        source: design,
        note: "Absolute arena budget cap in bytes.")

    public static let arenaHeadroom = Constant<Double>(
        "ARENA_HEADROOM", 4.0,
        status: .stylized,
        source: design,
        note: "Arena capacity as a multiple of the expected star count, absorbing Poisson and density field variance; the spawn sits on a filament where the field runs at two and a half times the mean, and the default preset must hold it and its Poisson tail without shedding. Capacity clamps to the memory budget, so the max preset keeps the 96 MB contract and instead sheds its farthest sectors under pressure, nearest first retention.")

    // MARK: The gargantua seam

    public static let parallaxPcPerUnit = Constant<Double>(
        "PARALLAX_PC_PER_UNIT", 0.0,
        status: .stylized,
        source: design,
        note: "Exchange rate from gargantua's geometrized units to starfield displacement. Zero treats the background as at infinity; a nonzero rate buys parallax during dolly at the cost of rebakes.")

    /// Every entry, in the order the generated header carries them.
    public static let all: [any ConstantEntry] = [
        genVersion, drawsPerStar, poissonCountCap,
        n0Density, cellPc,
        imfAlphaLow, imfAlphaHigh, imfMassMin, imfMassBreak, imfMassMax, imfP1, imfMeanL,
        mlExponent1, mlExponent2, mlExponent3, mlExponent4,
        mlKnot1, mlKnot2, mlKnot3,
        mlCoefficient1, mlCoefficient3, mlCoefficient4,
        mrLowCoefficient, mrLowExponent, mrHighExponent, mrKnot, mrHighCoefficient,
        tSun, tClampLow, tClampHigh, chromaTemperatureMax, chromaTemperatureMin,
        kExposure, dMinPc, psfSigmaPx, psfSupportSigmas, psfTruncation, pointGuardNdc, fluxClamp,
        cascadeSplatSigma, splatCullLuma, splatSizeCapPx,
        webWavelengthPc, webOctaves, webLacunarity, webGain, webFloor, webMeanNorm,
        diskScaleLength, diskScaleHeight, armCount, armPitchDegrees, armContrast, armSharpness,
        bulgeSigmaPc, bulgeWeight, spiralMeanNorm, spiralNormBoxRadiusPc, spiralNormBoxHeightPc,
        lambdaMax,
        zoomDetent, zoomDampMs, zoomClampMin, zoomClampMax, speedPerScale, boostFactor,
        pickConeDegrees, fovYDegrees,
        starsCutoffPc, starsCutoffHysteresis, cascadeKMax,
        cascadeSplitDegrees, spiralSplitDegrees, cascadeRefineSurface, cascadeRootHalf, cascadeSplatCap,
        cascadeNearGain, cascadeFarGain, spiralNearGain, spiralFarGain,
        cascadeSampleLevel, cascadeSamplesPerAxis,
        cascadeChromaR, cascadeChromaG, cascadeChromaB, lodFadeFrac,
        memoryBudgetFraction, memoryBudgetCapBytes, arenaHeadroom,
        parallaxPcPerUnit,
    ]
}
