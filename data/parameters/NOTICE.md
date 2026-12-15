# M12's parameter files

`tools/gen_m12_parameters.py` writes these four files (M12 step 12). Each
value names its source; nothing here is to be edited by hand. Run it again
only to check or redo the transcription:

```bash
python -I tools/gen_m12_parameters.py FEOS_DIR ESPER_SI_DIR CLAPEYRON_DIR [PAPERS_DIR]
```

It must then write the same bytes (`cmp`).

| File | Model | Values from | Second copy, held by the generator |
|---|---|---|---|
| `pcsaft.toml` | PC-SAFT (D7) | Gross and Sadowski 2001 and 2002, as FeOS's `gross2001.json`, `gross2002.json` and `gross2002_binary.json`; then Esper et al. 2023, as FeOS's `esper2023.json`, for the 339 compounds Esper fitted without a dipole. The 143 of reflux's compounds Esper fitted with one are `[[refused]]`. | Clapeyron.jl's `PCSAFT_like.csv` and `PCSAFT_assoc.csv` (Gross and Sadowski's: 87 of 90 the same; the three settled as the papers'); Esper et al.'s supporting information (the owner's copy, kept out of the repository), FeOS's JSON record for record, and its CSV for the fits' T ranges and deviations |
| `cpa.toml` | CPA (D8) | Kontogeorgis et al. 2006, "Ten years with CPA", Part 1's Tables 4, A1 and A2, Part 2's kᵢⱼ: typed, and checked by the generator against the papers' text | none: Clapeyron's CPA CSVs aren't these papers' values (step 0) |
| `lkp.toml` | LKP (D5) | Plöcker, Knapp and Prausnitz 1978, Table I, all 142 pairs, typed from the page image | Clapeyron.jl's `LKP_unlike.csv`, every pair to the printed digit |
| `psrk.toml` | PSRK (D11) | thermo 0.6.1's PSRK table (`PSRKSG`, `PSRKMG`, `PSRKIP`) with Holderbaum and Gmehling 1991's and Horstmann et al. 2005's digits put back (step 7's `testdata/m12_psrk_table.json`) | Clapeyron.jl's `PSRK_like.csv`, `PSRK_unlike.csv` and `PSRK_groups.csv`; each difference in the file's `[[differences]]` |

The papers stay out of the repository. The numbers in them are facts
transcribed, as ChemSep's banks were (`data/vendor/chemsep/`).

## Licences

The files derived from other projects' data keep their licences, in
`licenses/`:

- FeOS's parameter files: Apache License 2.0 (`feos-LICENSE-APACHE`),
  copyright feos-org and contributors. `pcsaft.toml` is derived from them:
  their records, flattened, with the sources' names and the supporting
  information's fits added.
- thermo: MIT (`thermo-LICENSE.txt`), copyright Caleb Bell. `psrk.toml`'s
  table is derived from thermo's.
- Clapeyron.jl: MIT (`clapeyron-LICENSE.md`), copyright Hon Wa Yew and
  Pierre Walker. Its CSVs are compared, and copied only where a pair's
  value settles a difference (`psrk.toml`'s `[[differences]]`).

DWSIM's `lkp_ip.dat` (GPL) and ThermoC's files (no licence) were compared
in step 0, and nothing of them is here.

## The inputs

The generator's inputs, by SHA-256, as fetched for M12 step 0 (FeOS's
`parameters/pcsaft/` files, Clapeyron.jl's `database/` CSVs):

| File | SHA-256 |
|---|---|
| FeOS `esper2023.json` | `87fdcd8733245d90cd6ad9e9d7d0583bd3f7ffb3c4d67a25197190f289e2a679` |
| FeOS `gross2001.json` | `f4b4018c7f02341b937c086cbb38626b72c1f3f3d9677a26b463112e16dfd404` |
| FeOS `gross2002.json` | `9680ae8998565feabf6b3808bc2f11df288f55db049677ccebe08a937332c491` |
| FeOS `gross2002_binary.json` | `1093a489fe6b98e2bdb3ece7280fbc4d10570d32d427cf51b4cfbe0f0a10d64f` |
| Clapeyron `LKP_unlike.csv` | `d13432be5d51d3f754c634f17c28225dfc4a54479e5800b4dd139de8a4396933` |
| Clapeyron `PCSAFT_like.csv` | `c9d8987451437e0afbeddc457f38cae581a58febc2441bd7f78a2611bdbe5970` |
| Clapeyron `PCSAFT_assoc.csv` | `20b560a1f63830937f75c0213e71e1e59ae7d2281dc6ec7714f24520350a3bdc` |
| Clapeyron `PCSAFT_unlike.csv` | `b2a813ca8ae8c67055bc357b04a87c4f77414a062955a20198cac4daa404c9d1` |
| Clapeyron `PSRK_like.csv` | `98e8859d41e77ff7d36f8462da07ac86f0f2ca966a6598c099cc3c599988ee9f` |
| Clapeyron `PSRK_unlike.csv` | `c3b577bf30ab2c5ae296f90a7be88c742103672d0c8cca61e283df917a322f37` |
| Clapeyron `PSRK_groups.csv` | `76c8882205b202518b3d4f2b6f4b780cbd0ccd3bcf6f05fae471fd7be38bc874` |

thermo's table comes through `testdata/m12_psrk_table.json`
(`tools/gen_m12_psrk.py`, thermo 0.6.1 pinned).
