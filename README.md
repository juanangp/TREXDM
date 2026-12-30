# TREXDM

Simulation and analysis of TREX-DM, the Micromegas TPC for low-mass WIMPs at the Canfranc Underground
Laboratory (LSC), with [rest-for-physics-toolkit](https://github.com/rest-for-physics-toolkit/rest-framework),
the new version of REST-for-Physics. Layout of AlphaCAMM and IAXO: `geometry/`, `readouts/`, `simulations/`
and `analysis/`.

| File | Content |
|---|---|
| `geometry/trexdm.gdml` | The setup: vessel, field cage, Micromegas readouts (GEM stage on the left side), shielding ([Geometry](#geometry)). Generated, do not edit. |
| `geometry/generate.py` | Generates `geometry/trexdm.gdml` from the pyg4ometry generator of [trexdm-geometry](https://github.com/TREX-DM/trexdm-geometry). |
| `readouts/TREXDM.yaml`, `TREXDM_Plane0.dec`, `TREXDM_Plane1.dec` | The two Micromegas readouts (planes at z = +-177.482 mm: plane1 on the left behind the GEM, plane0 on the right) and their decodings; `readouts/TREXDM.root` is generated from them by `readouts/generate.sh` (committed). |
| `simulations/Calibration.yaml` | restG4: decays of a calibration source (109Cd by default, or 55Fe) in the slot of the shutter of the left or right calibration port. |
| `simulations/Geant4ToRaw.yaml` | Response of a Micromegas plane (`plane` 0 or 1): from the Geant4 events to raw signals, as the data (conditions of the data with `--set`; electronics of IAXO-D1, gain and resolution to tune). |
| `simulations/physics.yaml` | Physics lists of the simulations. |
| `analysis/RawToTracks.yaml` | A Micromegas plane (`plane` 0 or 1): raw signals (data of the FEMDAQ or of feminos-daq, `input`, or simulation) to tracks and their analysis. |
| `analysis/DataChain.sh` | The runs of a file of pairs (each background with its calibration, `analysis/ReadPairs.sh`; files of the FEMDAQ or of feminos-daq): RawToTracks of both planes for each file, then per plane the dataset of each run, the gain map of the reference runs (37Ar runs in a single dataset, the source per plane) applied to every run (`gainMap_Energy`), and in the plane of the 109Cd source the energy of each run calibrated with its calibration, as IAXO (`calib_Energy`). |
| `analysis/datasets/DataSet.yaml` | Dataset of a plane from the outputs of RawToTracks (events with tracks in both projections). |
| `analysis/datasets/GainMap.yaml` | Gain map of a plane (10 x 10 segments by default) fitted on a reference run (37Ar, 2.82 keV or its L line at 0.27 keV when the K line saturates; or 109Cd, 8.0 and 22.5 keV), applied to any dataset of the plane. |
| `analysis/datasets/Calibration.yaml` | Energy calibration of a dataset of a plane with the 109Cd peaks of its calibration, on the energy corrected by the gain map. |
| `analysis/Common.sh` | Shell functions shared by `analysis/DataChain.sh` and `analysis/lowgain/LowGainChain.sh` (names of the DAQ files, runs of a data folder, options per run). |
| `analysis/lowgain/RawToAlphas.yaml` | Runs of alphas (the mesh of a plane at a low gain), as AlphaCAMM: the raw signals of a plane as RawToTracks, hits along the whole pulses, tracks and the line analysis of the main track (origin, end, length, angle, direction along the drift). |
| `analysis/lowgain/LowGainChain.sh` | The runs of alphas (tag with `AlphasRight` or `AlphasLeft`, the plane from it): RawToAlphas for each file, then per run the dataset (`analysis/lowgain/DataSet.yaml`) and the plots of its alphas (`analysis/lowgain/AlphaPlots.yaml`), then the summary of the runs (`analysis/lowgain/AlphaSummary.C`: table and plots of the rates, median energy and length, spectra and origins of the alphas of each run). |

## Geometry

The geometry of the collaboration is generated with [pyg4ometry](https://github.com/g4edge/pyg4ometry) by
`generator/trexdm.py` of [trexdm-geometry](https://github.com/TREX-DM/trexdm-geometry).
`geometry/generate.py` runs it (in a temporary folder, the clone is not modified) and adapts its GDML to
restG4:

- the materials are those of [rest-common-materials](https://github.com/rest-for-physics-toolkit/rest-common-materials)
  (entity `materials`, release v1.2);
- the gas is the entity `gas`, a parameter of the restG4 configurations (default `Neon2%Isobutane1.1bar`;
  e.g. `--set gas=Neon2%Isobutane2.0bar` or `Neon1%Isobutane10bar`).

The drift is along z with the cathode at z = 0 and +y up. Active gas volumes: `driftGasLeft` (z from 0 to
170.9 mm, up to the GEM), `transferGasLeft` (GEM to Micromegas, z from 171.0 to 177.5 mm) and
`driftGasRight` (z from -177.5 mm to 0, Micromegas without GEM).

To regenerate it (e.g. after a change of trexdm-geometry), pyg4ometry in a Python virtual environment
(pyg4ometry is not packaged by the Linux distributions):

```bash
python3 -m venv ~/venv-pyg4ometry
~/venv-pyg4ometry/bin/pip install pyg4ometry
git clone https://github.com/TREX-DM/trexdm-geometry.git
~/venv-pyg4ometry/bin/python geometry/generate.py trexdm-geometry
```

The header of `geometry/trexdm.gdml` records the commit of trexdm-geometry and the options of the generator.
