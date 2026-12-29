/*
 * reflux.h: reflux's C API (M10a), ABI version 2 (M10b).
 *
 * The library is built from the V module `capi` by `v run tools/python.vsh
 * build`, with gcc, and exports exactly the functions declared here (and,
 * on Windows, V's own table `_v_interface_exports`, which isn't for callers).
 *
 * Conventions (docs/m10a-plan.md, D2):
 * - Every function returns an int32_t: REFLUX_OK, or a negative code for a
 *   failure of the whole call. Where a function takes a buffer (err, err_len),
 *   it writes the reason there, NUL-terminated and cut to fit at a character
 *   boundary. A NULL buffer, or one of no length, gets nothing.
 * - Integers are int32_t or int64_t, never int. An array is a pointer and a
 *   length, and the caller allocates every array a function fills.
 * - Text going in is NUL-terminated UTF-8, and a list of texts an array of
 *   pointers and a count. The library never writes through them: they lack
 *   `const` only because V, which defines these functions, can't say it.
 * - Text coming out goes into a buffer the caller passes (buf, len),
 *   NUL-terminated, and the room it takes, its length and the NUL, goes to
 *   *needed unless needed is NULL. Text that doesn't fit is REFLUX_TOO_SMALL,
 *   with nothing written to buf: call again with *needed bytes.
 * - A handle is an int64_t id that is never used twice, so a stale or freed
 *   one is REFLUX_BAD_HANDLE rather than a crash. A database, a fluid and a
 *   flowsheet are independent: freeing one leaves the others as they were.
 * - Any thread may call, and several at once. But the library starts itself
 *   on its first call, and that start must not race: make one call, such as
 *   reflux_abi_version(), from one thread before calling from several. That
 *   thread may end afterwards.
 */
#ifndef REFLUX_H
#define REFLUX_H

#include <stdint.h>

/* ABI version 2 (M10b's D9) is the first break: a flash's phases have three
   places, liquid, vapour and liquid2, where ABI 1 had two. It adds γ–φ
   fluids, IF97's water, flowsheets, and units calculated by the caller. */
#define REFLUX_ABI_VERSION 2

/* A call's result. */
#define REFLUX_OK 0
#define REFLUX_BAD_ARGUMENT (-1) /* an argument it can't use */
#define REFLUX_BAD_HANDLE (-2)   /* an id that isn't a live handle of its kind */
#define REFLUX_NOT_FOUND (-3)    /* no compound by that name, or more than one */
#define REFLUX_DATA_ERROR (-4)   /* data it can't read, or can't build from */
#define REFLUX_TOO_SMALL (-5)    /* text that doesn't fit: see *needed */
#define REFLUX_FLOWSHEET_ERROR (-6) /* a flowsheet the file's reader refused, or a solve that failed (M10b) */
#define REFLUX_BUSY (-7)            /* a flowsheet another call is using: one thread at a time (M10b) */

/* Equations of state. */
#define REFLUX_VDW 0
#define REFLUX_RK 1
#define REFLUX_SRK 2
#define REFLUX_PR 3
#define REFLUX_IAPWS95 4 /* water alone, by IAPWS-95 (M5a): no alpha, no kij */
#define REFLUX_IF97 5    /* water alone, by IAPWS-IF97 (M5b): no alpha, no kij */
#define REFLUX_LKP 6     /* Lee–Kesler–Plöcker (M12): no F(T, V, n) */
#define REFLUX_CPA 7     /* CPA, SRK with association (M12) */
#define REFLUX_PCSAFT 8  /* PC-SAFT (M12) */
#define REFLUX_PSRK 9    /* PSRK: SRK mixed by UNIFAC on PSRK's table (M12) */

/* A cubic's EoS/Gᴱ mixing rule (M12), for reflux_fluid_ge_cubic. */
#define REFLUX_HV 0   /* Huron–Vidal */
#define REFLUX_MHV1 1 /* modified Huron–Vidal, first order */
#define REFLUX_MHV2 2 /* second order */
#define REFLUX_WS 3   /* Wong–Sandler */

/* A binary diagram (M12), for reflux_binary_diagram. */
#define REFLUX_PXY 0 /* P–x–y at a temperature */
#define REFLUX_TXY 1 /* T–x–y at a pressure */

/* A γ–φ fluid's liquid, an activity model (M6), for reflux_fluid_gamma_phi. */
#define REFLUX_NRTL 0
#define REFLUX_UNIQUAC 1
#define REFLUX_WILSON 2
#define REFLUX_UNIFAC 3
#define REFLUX_UNIFAC_LLE 4
#define REFLUX_UNIFAC_DORTMUND 5

/* A γ–φ fluid's vapour: the ideal gas, or a cubic's equation, REFLUX_VDW to
   REFLUX_PR. */
#define REFLUX_IDEAL_GAS (-1)

/* α functions. */
#define REFLUX_ALPHA_EQUATION 0        /* the equation's own: Soave's, for SRK and PR */
#define REFLUX_ALPHA_MATHIAS_COPEMAN 1 /* ChemSep's Mathias–Copeman constants, for PR */

/* A point's status, in a status array: 0 for an answer, or why there's none.
   A point without an answer has NaN for every value. */
#define REFLUX_POINT_OK 0
#define REFLUX_POINT_BAD_INPUT 1        /* a value it can't use: see the call */
#define REFLUX_POINT_NO_CONVERGENCE 2   /* an iteration ran out of steps */
#define REFLUX_POINT_NO_VOLUME_ROOT 3   /* no volume root at a state it needed */
#define REFLUX_POINT_MORE_PHASES 4      /* a flash's phase is itself unstable: a fourth phase, or a third liquid */
#define REFLUX_POINT_PHASES_SWAPPED 5   /* a vapour-fraction flash's phases swapped */
#define REFLUX_POINT_OUTSIDE_ENVELOPE 6 /* no such point on the phase envelope */
#define REFLUX_POINT_SUPERCRITICAL 7    /* at or above Tc: no vapour pressure */
#define REFLUX_POINT_NOT_FINITE 8       /* an answer that isn't finite: beyond the model */
#define REFLUX_POINT_NO_VALUE 9         /* reflux_transport: a property with no value at a phase */

/* A phase's label, by its phase identification parameter, and in a split
   of two liquids by mass density: liquid2 is the denser (M6's D9). */
#define REFLUX_NO_PHASE (-1)
#define REFLUX_LIQUID 0
#define REFLUX_VAPOR 1
#define REFLUX_LIQUID2 2
#define REFLUX_PHASES 3 /* how many places a flash has for its phases */

/* Volume roots, for reflux_props. Where there's one root, it's that one. */
#define REFLUX_ROOT_LIQUID 0 /* the smallest volume */
#define REFLUX_ROOT_VAPOR 1  /* the largest */
#define REFLUX_ROOT_STABLE 2 /* the one with the lower Gibbs energy */

/* reflux_props' properties, per mole of the phase: out[k * n + i] is property
   k at point i. */
#define REFLUX_PROP_Z 0      /* compressibility factor, PV/(nRT) */
#define REFLUX_PROP_V 1      /* molar volume, m3/mol */
#define REFLUX_PROP_H 2      /* enthalpy, J/mol */
#define REFLUX_PROP_S 3      /* entropy, J/(mol K) */
#define REFLUX_PROP_G 4      /* Gibbs energy, J/mol */
#define REFLUX_PROP_U 5      /* internal energy, J/mol */
#define REFLUX_PROP_A 6      /* Helmholtz energy, J/mol */
#define REFLUX_PROP_CP 7     /* isobaric heat capacity, J/(mol K) */
#define REFLUX_PROP_CV 8     /* isochoric heat capacity, J/(mol K) */
#define REFLUX_PROP_W 9      /* speed of sound, m/s */
#define REFLUX_PROP_MU_JT 10 /* Joule-Thomson coefficient, K/Pa */
#define REFLUX_PROPS 11      /* how many there are */

/* reflux_abi_version returns REFLUX_ABI_VERSION, for a caller to check before
   it calls anything else. */
int32_t reflux_abi_version(void);

/* reflux_version writes reflux's version, such as "0.1.0", into buf. A buffer
   too small for it is REFLUX_BAD_ARGUMENT. */
int32_t reflux_version(char *buf, int32_t len);

/* reflux_free drops a handle. */
int32_t reflux_free(int64_t id, char *err, int32_t err_len);

/* reflux_collect runs a full garbage collection, and writes the bytes live
   after it to live_bytes unless it's NULL: the collector's heap less its free
   blocks, for tests of memory. Before 0.4.0 it wrote the heap's size, which
   the collector grows in large steps and never gives back. */
int32_t reflux_collect(int64_t *live_bytes);

/* ---- Component data (docs/data-format.md) ---- */

/* reflux_data_root writes the data root a database opens when given none:
   $REFLUX_DATA if that's set; else the data folder beside the program that
   loaded the library, if that's a data root; else the source tree's the library
   was built from. A data root holds components/, a file per compound,
   vendor/chemsep/, ChemSep's kij banks and Mathias–Copeman constants, and
   parameters/, the equations of state's. A caller that keeps its data
   elsewhere passes it to reflux_database_open, as the Python package does. */
int32_t reflux_data_root(char *buf, int32_t len, int32_t *needed);

/* reflux_database_open opens a data root, or the default one if root is NULL
   or "", and writes the database's handle to *db. The n_extra directories of
   component files in extra are read after the root's compounds, and replace
   those with the same CAS number. */
int32_t reflux_database_open(char *root, char **extra, int32_t n_extra, int64_t *db,
                             char *err, int32_t err_len);

/* reflux_database_index writes every compound the database holds, in the
   format of index.toml: each one's CAS number, name, InChIKey and aliases. */
int32_t reflux_database_index(int64_t db, char *buf, int32_t len, int32_t *needed,
                              char *err, int32_t err_len);

/* reflux_compound finds a compound by CAS number, name, alias or InChIKey,
   ignoring case, and writes its component file, TOML. A query that finds
   none, or more than one, is REFLUX_NOT_FOUND, whose reason names the
   closest. */
int32_t reflux_compound(int64_t db, char *query, char *buf, int32_t len, int32_t *needed,
                        char *err, int32_t err_len);

/* ---- Fluids ---- */

/* reflux_fluid_new builds a fluid of the nc compounds named, for an equation
   of state (REFLUX_VDW, REFLUX_RK, REFLUX_SRK, REFLUX_PR, REFLUX_IAPWS95 or
   REFLUX_IF97), and writes its handle to *fluid.
   - alpha is REFLUX_ALPHA_EQUATION or REFLUX_ALPHA_MATHIAS_COPEMAN (PR only);
     a compound mc-PR.lib lacks keeps the equation's own.
   - kij is 1 for ChemSep's kij for the equation (PR and SRK have a bank),
     taking a pair's first listing, or 0 for none.
   - n_overrides pairs set by hand follow: the compounds pair_a[k] and
     pair_b[k], both in the fluid and named any way the database knows, get
     the kij pair_k[k].
   REFLUX_IAPWS95 and REFLUX_IF97 are water alone (nc 1, by any of its
   names), with alpha REFLUX_ALPHA_EQUATION, kij 0 and no overrides; their H
   and S are on the formation basis, as a cubic's (M5a's D6). Every call
   below takes them, but the TV and UV flashes IF97, which has no F(T, V, n):
   its vapour pressure is its own line's, region 4's.
   REFLUX_LKP, REFLUX_CPA, REFLUX_PCSAFT and REFLUX_PSRK (M12, new in ABI 2)
   build each compound from data/parameters/, as a flowsheet file's
   `equation` does (docs/flowsheet-format.md), with alpha
   REFLUX_ALPHA_EQUATION and kij 1, their parameter file's pairs; an
   override sets a pair's kᵢⱼ, as [[model.eos_pairs]]' k, but PSRK's, whose
   pairs are its groups'. LKP has no F(T, V, n): the TV and UV flashes,
   reflux_psat and reflux_critical_points refuse it. */
int32_t reflux_fluid_new(int64_t db, int32_t equation, char **names, int32_t nc, int32_t alpha,
                         int32_t kij, char **pair_a, char **pair_b, double *pair_k,
                         int32_t n_overrides, int64_t *fluid, char *err, int32_t err_len);

/* reflux_fluid_gamma_phi builds a γ–φ fluid of the nc compounds named (M6),
   as a flowsheet file's [model] with `liquid` builds one
   (docs/flowsheet-format.md), and writes its handle to *fluid:
   - liquid is its activity model, REFLUX_NRTL to REFLUX_UNIFAC_DORTMUND, on
     ChemSep's banks or UNIFAC's tables, each solvent's vapour pressure and
     liquid density its correlations';
   - vapour is REFLUX_IDEAL_GAS, or a cubic's equation, REFLUX_VDW to
     REFLUX_PR, whose kij is ChemSep's for kij 1 (0 for the ideal gas);
   - poynting is 1 for the Poynting factor, 0 for none;
   - the n_henry compounds henry names are Henry's-law solutes, beside any
     above every solvent's range, which are anyway;
   - ideal is 1 for a pair the bank doesn't list to be ideal (NRTL, Wilson)
     or of no residual interaction (UNIQUAC), 0 for the call to refuse it;
   - n_pairs pairs given by hand replace the bank's: the compounds pair_a[k]
     and pair_b[k], each by any name, and the model's parameters, a's with b
     first, as expressions in T, pair_values[k * m] to [k * m + m - 1]: m is
     3 for NRTL (tau_ab, tau_ba, alpha), 2 for UNIQUAC (tau_ab, tau_ba) and
     Wilson (lambda_ab, lambda_ba). UNIFAC takes none.
   reflux_fluid_setup writes how it was built. Every call below takes it,
   but the TV and UV flashes, which need F(T, V, n), and reflux_psat: its
   solvents' vapour pressures are their correlations'. New in ABI 2. */
int32_t reflux_fluid_gamma_phi(int64_t db, int32_t liquid, char **names, int32_t nc,
                               int32_t vapour, int32_t kij, int32_t poynting, char **henry,
                               int32_t n_henry, int32_t ideal, char **pair_a, char **pair_b,
                               char **pair_values, int32_t n_pairs, int64_t *fluid, char *err,
                               int32_t err_len);

/* reflux_fluid_ge_cubic builds a cubic with an EoS/Gᴱ mixing rule (M12), as a
   flowsheet file's [model] with `mixing` builds one:
   - equation is the cubic, REFLUX_VDW to REFLUX_PR, alpha as for
     reflux_fluid_new;
   - rule is REFLUX_HV, REFLUX_MHV1, REFLUX_MHV2 or REFLUX_WS;
   - liquid is the activity model whose Gᴱ it mixes a by, its pairs ChemSep's
     bank's but the n_pairs given, and ideal, as for reflux_fluid_gamma_phi;
   - the n_ws pairs ws_a[k] and ws_b[k] get Wong–Sandler's kᵢⱼ ws_k[k]
     (REFLUX_WS only; 0 by default).
   New in ABI 2. */
int32_t reflux_fluid_ge_cubic(int64_t db, int32_t equation, int32_t rule, int32_t liquid,
                              char **names, int32_t nc, int32_t alpha, int32_t ideal,
                              char **pair_a, char **pair_b, char **pair_values, int32_t n_pairs,
                              char **ws_a, char **ws_b, double *ws_k, int32_t n_ws,
                              int64_t *fluid, char *err, int32_t err_len);

/* reflux_fluid_setup writes how a fluid was built, as TOML: the equation, the
   kij bank's file, then each compound's CAS number, name, Tc (K), Pc (Pa),
   acentric factor, molar mass (kg/mol), dhf and s0 (its ideal gas's ΔHf in
   J/mol and S° in J/(mol K), at 298.15 K and 1 bar, where it has them) and
   alpha function, then each pair i < j's kij and where it came from: "file"
   (with its line and comment, and the lines of any listings not used),
   "override" or "missing". A γ–φ fluid's equation is its activity model's
   name (NRTL, UNIQUAC, Wilson, UNIFAC, UNIFAC-LLE or UNIFAC-Dortmund), with
   its vapour ("ideal gas" or the cubic's), poynting and any notes; each
   compound says whether it's a Henry's-law solute (solute) in place of an
   alpha; the pairs are the vapour's kij, a cubic's; and liquid_pairs give
   each solvent pair i, j's parameters, as expressions, with where they came
   from: "bank" (with its line and comment), "file" (the caller's), "ideal"
   or "no_residual". Floats are written so that they read back exactly. */
int32_t reflux_fluid_setup(int64_t fluid, char *buf, int32_t len, int32_t *needed, char *err,
                           int32_t err_len);

/* ---- Many points at once ----

   The functions below evaluate n points in one call, n >= 0. An input of
   per-point values has 1 entry, used for every point, or n. Each point gets
   a status (REFLUX_POINT_*), and a point that fails leaves the others as
   they would be alone. err gets the first failed point's reason, or "" if
   none failed, so the reason for one point is the same call made for it
   alone. A call fails as a whole only for a bad handle or an argument it
   can't use: a NULL array, a count other than 1 or n, an unknown root. */

/* reflux_props evaluates one phase of the fluid at n points (T in K, P in
   Pa, and the mole amounts z, nc per point, normalised by their sum), taking
   the volume root asked for (REFLUX_ROOT_*). It writes the REFLUX_PROPS
   properties to out (REFLUX_PROPS * n values: see REFLUX_PROP_*), ln phi to
   ln_phi (n * nc), the phase's label to phase (n), and each point's status
   to status (n). A point's T or P must be finite and above zero, and its z
   finite, non-negative and not all zero: anything else is
   REFLUX_POINT_BAD_INPUT. H, S, G, U and A are on the ideal gas's formation
   basis (ΔHf and S° at 298.15 K and 1 bar), which needs every compound's
   ΔHf and S°: see reflux_fluid_setup. A γ–φ fluid's liquid is
   incompressible, so it has no Cv and no speed of sound: those two are NaN
   at a point that is otherwise answered (ABI 2). The liquid root is the
   liquid's, the vapour root the vapour model's, the stable one the lower
   in G. */
int32_t reflux_props(int64_t fluid, int32_t root, int64_t n, double *t, int64_t t_len, double *p,
                     int64_t p_len, double *z, int64_t z_rows, double *out, double *ln_phi,
                     int32_t *phase, int32_t *status, char *err, int32_t err_len);

/* reflux_psat writes one compound's vapour pressure, in Pa, at n
   temperatures, in K: out[i] at t[i], with its status in status[i]. The
   compound is the fluid's component'th, counting from 0, and its vapour
   pressure is the fluid's equation and alpha for it alone, where its liquid
   and vapour fugacities are equal, or IF97's own saturation line, region
   4's. Since M12 (step 14), CPA's, PC-SAFT's and a mixing rule's compound
   is the fluid's model with the others absent, and where successive
   substitution fails, near Tc, Newton on both volumes from the model's
   critical point answers. A temperature at or above its Tc is
   REFLUX_POINT_SUPERCRITICAL, and one that isn't finite and above zero, or
   below IF97's line, REFLUX_POINT_BAD_INPUT. A γ–φ fluid and LKP's, with no
   F(T, V, n), are REFLUX_DATA_ERROR. */
int32_t reflux_psat(int64_t fluid, int32_t component, int64_t n, double *t, double *out,
                    int32_t *status, char *err, int32_t err_len);

/* ---- Stability and flashes ---- */

/* reflux_stability tests whether each of n feeds (T in K, P in Pa, and z,
   nc per point) is stable as one phase, by Michelsen's tangent-plane
   analysis: Wilson's two trial phases and a nearly pure one of each
   compound. It writes stable (n: 1, 0, or -1 for a point without an
   answer), the lowest tangent-plane distance tm any trial reached away from
   the feed (n), negative where the feed is unstable, and that trial's
   composition w (n * nc), the phase that would appear. If every trial came
   back to the feed itself, tm is 0 and w the feed. */
int32_t reflux_stability(int64_t fluid, int64_t n, double *t, int64_t t_len, double *p,
                         int64_t p_len, double *z, int64_t z_rows, int32_t *stable, double *tm,
                         double *w, int32_t *status, char *err, int32_t err_len);

/* Flashes, for reflux_flash: what a point's two values a and b are. H, S
   and U are per mole of feed, on the basis reflux_props describes, and V is
   the molar volume. */
#define REFLUX_FLASH_PT 0  /* a: T (K), b: P (Pa) */
#define REFLUX_FLASH_PH 1  /* a: P (Pa), b: H (J/mol) */
#define REFLUX_FLASH_PS 2  /* a: P (Pa), b: S (J/(mol K)) */
#define REFLUX_FLASH_TV 3  /* a: T (K), b: V (m3/mol) */
#define REFLUX_FLASH_UV 4  /* a: U (J/mol), b: V (m3/mol) */
#define REFLUX_FLASH_TVF 5 /* a: T (K), b: vapour fraction, 0 for a bubble point, 1 for a dew point */
#define REFLUX_FLASH_PVF 6 /* a: P (Pa), b: vapour fraction */

/* A flash's values per point, out[k * n + i]: per mole of feed. */
#define REFLUX_FLASH_BETA 0   /* vapour fraction */
#define REFLUX_FLASH_T 1      /* K */
#define REFLUX_FLASH_P 2      /* Pa */
#define REFLUX_FLASH_H 3      /* J/mol */
#define REFLUX_FLASH_S 4      /* J/(mol K) */
#define REFLUX_FLASH_V 5      /* m3/mol */
#define REFLUX_FLASH_VALUES 6 /* how many there are */

/* A phase's values per point, phase[(k * n + i) * REFLUX_PHASES + j], per
   mole of the phase except the fraction, which is of the feed's moles. j is
   the phase's label, REFLUX_LIQUID (0), REFLUX_VAPOR (1) or REFLUX_LIQUID2
   (2): in a split, the phase of lowest mass density is the vapour, unless
   the test of its phase identification parameter calls both liquids, and
   then the denser liquid is liquid2 (M6's D9). Each phase takes the place
   of its label, and a place with no phase has NaN. ABI 1 had two places. */
#define REFLUX_PHASE_FRACTION 0
#define REFLUX_PHASE_V 1      /* m3/mol */
#define REFLUX_PHASE_H 2      /* J/mol */
#define REFLUX_PHASE_S 3      /* J/(mol K) */
#define REFLUX_PHASE_VALUES 4 /* how many there are */

/* reflux_flash flashes n feeds of mole amounts z (nc per point), each at
   its two values a and b, whose meaning spec gives (REFLUX_FLASH_*). For
   each point it writes the REFLUX_FLASH_VALUES values to out, the
   REFLUX_PHASE_VALUES values of each phase to phase (REFLUX_PHASE_VALUES *
   n * REFLUX_PHASES), each phase's composition to x, as mole fractions
   (x[(i * REFLUX_PHASES + j) * nc + c]), and the number of phases, 1, 2 or
   3, to n_phases. A flash that fails at a point gives that point the status
   of its kind: no convergence, no volume root, more phases than the flash
   takes (a fourth, or a third liquid), and for the vapour-fraction flashes
   phases that came out swapped or a point outside the phase envelope. A TV
   or UV flash of a fluid without F(T, V, n), a γ–φ fluid or IF97's, is
   REFLUX_BAD_ARGUMENT. A value it can't reach, such as an H no temperature
   from 10 K to 10000 K gives, is REFLUX_POINT_BAD_INPUT. A vapour-fraction
   flash gives both phases, even one with no moles at a vapour fraction of 0
   or 1: its composition is the incipient phase's. */
int32_t reflux_flash(int64_t fluid, int32_t spec, int64_t n, double *a, int64_t a_len, double *b,
                     int64_t b_len, double *z, int64_t z_rows, double *out, double *phase,
                     double *x, int32_t *n_phases, int32_t *status, char *err, int32_t err_len);

/* ---- Transport (M5b) ---- */

/* reflux_transport's values per point, out[k * n + i], each with its own
   status, status[k * n + i]. */
#define REFLUX_TRANSPORT_VISCOSITY 0       /* Pa s */
#define REFLUX_TRANSPORT_CONDUCTIVITY 1    /* thermal conductivity, W/(m K) */
#define REFLUX_TRANSPORT_SURFACE_TENSION 2 /* N/m, a liquid's */
#define REFLUX_TRANSPORT_VALUES 3          /* how many there are */

/* reflux_transport evaluates one phase's viscosity, thermal conductivity and
   surface tension at n points (T in K, P in Pa, and the mole amounts z, nc
   per point, normalised by their sum). The phase is label's, REFLUX_LIQUID,
   REFLUX_VAPOR or REFLUX_LIQUID2, at its volume root: the smallest volume
   for a liquid, the largest for a vapour. It writes the
   REFLUX_TRANSPORT_VALUES values to out and each value's status to status
   (REFLUX_TRANSPORT_VALUES * n each).
   - A cubic fluid's are its compounds' correlations by mixing rules, each
     pair's Grunberg-Nissan G 0 (docs/design.md, "Transport of mixtures");
     IAPWS-95 water's are IAPWS's (R12-08, R15-11 and R1-76).
   - A point with no phase there (a bad input, no volume root) has every
     status that failure's, and NaN.
   - A property with no value has REFLUX_POINT_NO_VALUE and NaN: a compound
     without its correlation, a method beyond its range, a liquid whose
     compounds above their Tc are more than 10% of it. A vapour's surface
     tension always has.
   - err gets the first point's reasons, each once with the properties it's
     for, among points lacking a value but a vapour's surface tension.
   A γ–φ fluid's are its compounds' correlations, as a cubic's. Since ABI 2
   label may be REFLUX_LIQUID2, a liquid at the smallest volume, as
   REFLUX_LIQUID is. */
int32_t reflux_transport(int64_t fluid, int32_t label, int64_t n, double *t, int64_t t_len,
                         double *p, int64_t p_len, double *z, int64_t z_rows, double *out,
                         int32_t *status, char *err, int32_t err_len);

/* ---- Flowsheets (M10b) ----

   A flowsheet crosses as a flowsheet file's text, formats 1 to 10
   (docs/flowsheet-format.md), read by the file's own reader with every
   unit type the command line knows, and its results cross as the command
   line's reports, JSON (docs/report-format.md): `reflux solve`'s, and
   `reflux study`'s, `reflux optimize`'s and `reflux fit`'s. A flowsheet's
   handle holds it and its last two solutions. It's used by one thread at a
   time: a call while another thread's call on it runs is REFLUX_BUSY, never
   a race. Different flowsheets solve on different threads at once. */

/* reflux_unit_fn is a `python` unit's calculate (file format 7), called
   for each of its unit's calculations with the context its class was
   registered with (reflux_flowsheet_load), from whichever thread solves:
   a study's workers among them, so it must be safe to call from any thread.
   unit is the unit's name. inlets holds n_in rows, each nc +
   REFLUX_FLASH_VALUES + REFLUX_PHASES * (REFLUX_PHASE_VALUES + nc) doubles:
   the inlet's molar flows (mol/s), then a point of reflux_flash's (the
   whole's β, T, P, H, S, V, then each place's fraction, V, H, S and
   composition, liquid, vapour, liquid2, NaN for a place with no phase). Its
   n_params parameters are names[k] = params[k], in SI, in the file's order.
   It writes, for each of its n_out outlets, nc + 2 doubles to outlets, the
   molar flows and two values of the state, and specs[j], how they're
   given: REFLUX_FLASH_PT (T in K, P in Pa) or REFLUX_FLASH_PH (P in Pa,
   molar H in J/mol, H on the fluid's basis, as an inlet's); and *duty, the
   heat into the unit (W), or leaves it NaN for the energy balance's. It
   returns 0, with any warnings in text (text_len bytes with the NUL, one a
   line), or else its failure, the reason in text (a traceback, say).
   Everything it writes is checked: outlets, specs (both come NaN and -1)
   and the text's UTF-8. reflux flashes each outlet, on an inlet's
   composition where its flows are that inlet's, bit for bit, and checks the
   unit's balances, on its elements if its file says it reacts. */
typedef int32_t (*reflux_unit_fn)(int64_t context, char *unit, int32_t nc, int32_t n_in,
                                  double *inlets, int32_t n_params, char **names, double *params,
                                  int32_t n_out, double *outlets, int32_t *specs, double *duty,
                                  char *text, int32_t text_len);

/* reflux_flowsheet_load reads a flowsheet from its text and writes its
   handle to *flowsheet. Its data directories are relative to dir (NULL or
   "" for the working directory), its compounds db's, a database's handle,
   or the data root's for 0 (reflux_data_root), and file is the name its
   reports give it (the path, as the command line's do), NULL or "" for
   none. Its `python` units' classes are classes[k], each called through
   unit_fn with contexts[k] (ABI 2): unit_fn NULL with n_classes 0 for none,
   which refuses a file with a `python` unit, as the command line does. A
   text the reader refuses is REFLUX_FLOWSHEET_ERROR with the reason in err,
   and its failure report goes to buf as text out does (nothing is written
   there when it loads, and *needed is 0): REFLUX_TOO_SMALL if it doesn't
   fit, so call again with *needed bytes. */
int32_t reflux_flowsheet_load(int64_t db, char *text, char *dir, char *file,
                              reflux_unit_fn unit_fn, char **classes, int64_t *contexts,
                              int32_t n_classes, int64_t *flowsheet, char *buf, int32_t len,
                              int32_t *needed, char *err, int32_t err_len);

/* reflux_jacobian_fn is a `python` unit's own derivatives (M13's D15, new in
   ABI 2), asked for by Newton's method, a study's derivatives, an
   optimisation's and a reconciliation's. context, unit, nc, n_in, inlets,
   n_params, names and params are what its reflux_unit_fn was called with, and
   n_out, outlets, specs and duty what that call gave (duty NaN where it gave
   none). It writes jacobian, row by row: a row for each outlet's nc molar
   flows and its state's two values, as specs gives them, in the outlets'
   order, then one for the duty, n_out * (nc + 2) + 1 rows; and a column for
   each inlet's nc molar flows, T, P and molar H, each moving alone, then one
   for each parameter, n_in * (nc + 3) + n_params columns. It comes all NaN. The
   duty's row is read only where duty is given, and a parameter whose whole
   column is left NaN is differenced by reflux. It returns 0, or else its
   failure, the reason in text, which is the unit's failure. The first one of
   each unit is checked against differences of its reflux_unit_fn, and one that
   isn't its derivative is the unit's failure too, saying where. */
typedef int32_t (*reflux_jacobian_fn)(int64_t context, char *unit, int32_t nc, int32_t n_in,
                                      double *inlets, int32_t n_params, char **names,
                                      double *params, int32_t n_out, double *outlets,
                                      int32_t *specs, double duty, double *jacobian, char *text,
                                      int32_t text_len);

/* reflux_flowsheet_jacobians says which of the classes a flowsheet was loaded
   with have derivatives of their own: jacobian_fn is called for classes[k], n
   of them, with the context each was registered with, and the others are
   differenced, as they all are before this is called. It replaces what an
   earlier call said; n_classes 0 is none. A class that wasn't registered is
   REFLUX_BAD_ARGUMENT. New in ABI 2. */
int32_t reflux_flowsheet_jacobians(int64_t flowsheet, reflux_jacobian_fn jacobian_fn,
                                   char **classes, int32_t n_classes, char *err,
                                   int32_t err_len);

/* reflux_flowsheet_solve solves a flowsheet with its file's solver and
   specs. warm 1 starts it from its last solution, and the one before for a
   secant predictor through the two, as a study's next point starts (M8's
   D6): the answer is checked as a cold one is, and agrees with it to the
   solver's tolerance. warm 0, or a flowsheet with no solution to start
   from, solves cold, the same bits as the command line's on the same
   build. A solve that fails is REFLUX_FLOWSHEET_ERROR with its reason in
   err, and reflux_flowsheet_report then gives its failure report; the next
   warm solve starts cold. */
int32_t reflux_flowsheet_solve(int64_t flowsheet, int32_t warm, char *err, int32_t err_len);

/* reflux_flowsheet_report writes the last solve's report, `reflux solve
   --json`'s: the solution's, or the failure's. Before any solve it's
   REFLUX_BAD_ARGUMENT. */
int32_t reflux_flowsheet_report(int64_t flowsheet, char *buf, int32_t len, int32_t *needed,
                                char *err, int32_t err_len);

/* reflux_flowsheet_layout writes the shape of the flowsheet's stream table,
   which no solve or input changes, as JSON: "components", the compounds as
   the file names them, and "streams", each one's "name", "from" and "to"
   (the units at its ends, null for a feed's start or a product's end), in
   the report's order: the feeds, then each unit's outlets. */
int32_t reflux_flowsheet_layout(int64_t flowsheet, char *buf, int32_t len, int32_t *needed,
                                char *err, int32_t err_len);

/* A stream's values in reflux_flowsheet_streams' row, in this order: T (K),
   P (Pa), β, the molar flow (mol/s), mass flow (kg/s), volume flow (m³/s),
   and molar H (J/mol), S (J/(mol K)) and V (m³/mol). */
#define REFLUX_STREAM_VALUES 9
/* A phase's: its fraction of the stream's moles, its molar H, S and V, its
   viscosity (Pa s), thermal conductivity (W/(m K)) and surface tension
   (N/m), NaN where the report has none. */
#define REFLUX_STREAM_PHASE_VALUES 7

/* reflux_flowsheet_streams writes the last solution's stream table, every
   number the report's own, without making the rest of the report: for a
   loop of solves, where a PFR's profile makes each report large (M10b step
   12). Each stream, in the layout's order, is a row of REFLUX_STREAM_VALUES
   + 4 * nc + REFLUX_PHASES * (REFLUX_STREAM_PHASE_VALUES + nc) doubles: its
   values, its molar flows, mass flows, mole fractions and mass fractions,
   then each place's values and composition, liquid, vapour, liquid2, NaN
   for a place with no phase. len and *needed count doubles: room for fewer
   than the table is REFLUX_TOO_SMALL. Before a solve, or after one that
   failed, it's REFLUX_BAD_ARGUMENT. */
int32_t reflux_flowsheet_streams(int64_t flowsheet, double *out, int64_t len, int64_t *needed,
                                 char *err, int32_t err_len);

/* reflux_flowsheet_text writes the flowsheet as a file, which loads to the
   same flowsheet: its tables in a fixed order, its numbers and units as
   given, or as set since, without its comments. */
int32_t reflux_flowsheet_text(int64_t flowsheet, char *buf, int32_t len, int32_t *needed,
                              char *err, int32_t err_len);

/* reflux_flowsheet_inputs writes the numbers the flowsheet's feeds and
   units read, which reflux_flowsheet_set may change, as a JSON array: each
   one's key (such as "unit.cooler.outlet_T", as a study names it), value
   in SI, SI unit ("" for a pure number), text as the file writes it, and
   line in the text loaded (0 for one set since). key NULL or "" gives every
   one, the feeds' then the units', each in its file's order; a key gives
   that one, or REFLUX_FLOWSHEET_ERROR with the file's reason it isn't one,
   naming those like it. */
int32_t reflux_flowsheet_inputs(int64_t flowsheet, char *key, char *buf, int32_t len,
                                int32_t *needed, char *err, int32_t err_len);

/* reflux_flowsheet_set sets n inputs, keys[k] to values[k] in SI, each
   feed or unit they touch made again by its reader, which checks each
   value as it checks the file's. A key that isn't an input, or a value the
   reader refuses, is REFLUX_FLOWSHEET_ERROR with its reason, and changes
   nothing; a value that isn't finite, or a key twice, is
   REFLUX_BAD_ARGUMENT. The next solve may start warm, from the solutions
   before. */
int32_t reflux_flowsheet_set(int64_t flowsheet, char **keys, double *values, int32_t n,
                             char *err, int32_t err_len);

/* reflux_flowsheet_study runs a study on workers threads, and writes its
   report, `reflux study --json`'s: every point with its status and, where
   it has no value, why. The study is the file's own named name, or its
   only one for NULL or "", or else, where text isn't NULL or "", one of
   the caller's: text holds [study.NAME] tables as a file has them, read
   against this flowsheet as its own are, and name picks one. A text the
   reader refuses is REFLUX_FLOWSHEET_ERROR, its failure report to buf as
   for reflux_flowsheet_load; a name that isn't one is REFLUX_BAD_ARGUMENT,
   naming those there are. The points are the same bits on any number of
   workers. */
int32_t reflux_flowsheet_study(int64_t flowsheet, char *name, char *text, int32_t workers,
                               char *buf, int32_t len, int32_t *needed, char *err,
                               int32_t err_len);

/* reflux_flowsheet_optimize runs one of the file's optimisations, named
   name (or its only one), its gradients on workers threads, and writes its
   report, `reflux optimize --json`'s, with its optimum or why there's
   none. */
int32_t reflux_flowsheet_optimize(int64_t flowsheet, char *name, int32_t workers, char *buf,
                                  int32_t len, int32_t *needed, char *err, int32_t err_len);

/* reflux_flowsheet_reconcile runs one of the file's reconciliations (M13's
   D13), named name (or its only one), and writes its report, `reflux
   reconcile --json`'s: each reading reconciled, those that disagree with the
   rest, and each input moved, or why there's none. New in ABI 2. */
int32_t reflux_flowsheet_reconcile(int64_t flowsheet, char *name, char *buf, int32_t len,
                                   int32_t *needed, char *err, int32_t err_len);

/* reflux_flowsheet_dynamic runs one of the file's runs through time (M13's
   D22), named name (or its only one), and writes its report, `reflux dynamic
   --json`'s: every record, vessel, controller, valve and stream at each moment
   it was written, and when and why it stopped, if it did. New in ABI 2. */
int32_t reflux_flowsheet_dynamic(int64_t flowsheet, char *name, char *buf, int32_t len,
                                 int32_t *needed, char *err, int32_t err_len);

/* reflux_flowsheet_derivatives writes how n_outputs expressions, as a study's
   outputs are written, move with n_keys inputs, by their keys, at the last
   solution, as JSON: "inputs", each one's "key" and SI "unit"; "outputs", each
   one's "name", "expression" and "unit"; and "derivatives", a row for each
   output of one for each input, as a study's report writes them ("value",
   "source", "error", "note", "reason"). They're exact, with nothing solved
   again, but for what only differences can give, on workers threads. An
   expression or a key the file refuses, or an input a spec varies, is
   REFLUX_FLOWSHEET_ERROR with its reason. Before a solve, after one that failed,
   or with inputs set since, it's REFLUX_BAD_ARGUMENT. New in ABI 2. */
int32_t reflux_flowsheet_derivatives(int64_t flowsheet, char **outputs, int32_t n_outputs,
                                     char **keys, int32_t n_keys, int32_t workers, char *buf,
                                     int32_t len, int32_t *needed, char *err, int32_t err_len);

/* reflux_fit reads a file's fits from its text, as reflux_flowsheet_load
   reads a flowsheet (db, dir and file alike), runs the one named name (or
   its only one), and writes its report, `reflux fit --json`'s: each
   constant with its interval, or why there's no fit. A text the reader
   refuses is REFLUX_FLOWSHEET_ERROR, its failure report to buf. */
int32_t reflux_fit(int64_t db, char *text, char *dir, char *file, char *name, char *buf,
                   int32_t len, int32_t *needed, char *err, int32_t err_len);

/* ---- Envelopes and critical points (M12) ----

   Each writes JSON into buf, as reflux_fluid_setup writes its TOML (the room
   it takes in *needed, or REFLUX_TOO_SMALL): the objects of `reflux
   envelope`'s report (docs/report-format.md, "The envelope report"), every
   number SI. New in ABI 2. */

/* reflux_envelope traces the fluid's line of vapour fraction beta (1 for the
   dew points, through the critical point to the bubble points) at the nc
   amounts z, normalised by their sum, from p_start (Pa) back to below it:
   { points, criticals, cricondenbar, cricondentherm, ended, complete }. A
   compound z lacks is left out of the trace, its fractions 0. */
int32_t reflux_envelope(int64_t fluid, double *z, double beta, double p_start, char *buf,
                        int32_t len, int32_t *needed, char *err, int32_t err_len);

/* reflux_critical_points finds the critical points of the nc amounts z, each
   above 0, by Heidemann and Khalil's criteria on the fluid's F(T, V, n):
   { critical_points: [{ t, p, v, stable }] }. A fluid without F(T, V, n),
   LKP's, IF97's or a γ–φ fluid's, is REFLUX_DATA_ERROR. */
int32_t reflux_critical_points(int64_t fluid, double *z, char *buf, int32_t len, int32_t *needed,
                               char *err, int32_t err_len);

/* reflux_binary_diagram traces the fluid's compounds a and b (from 0), the
   others absent: kind REFLUX_PXY at the temperature at (K), or REFLUX_TXY at
   the pressure at (Pa): { components, kind, at, branches, azeotropes,
   notes }, x and y a's. */
int32_t reflux_binary_diagram(int64_t fluid, int32_t a, int32_t b, int32_t kind, double at,
                              char *buf, int32_t len, int32_t *needed, char *err, int32_t err_len);

#endif
