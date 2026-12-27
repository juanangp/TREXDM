#!/usr/bin/env python3
"""Generate the TREX-DM geometry for restG4 from the pyg4ometry generator of trexdm-geometry.

Runs generator/trexdm.py of a clone of https://github.com/TREX-DM/trexdm-geometry (with its default options,
in a temporary folder: the clone is not modified) and rewrites the GDML it writes for restG4:

- the materials of the generator are replaced by those of rest-common-materials (entity `materials`, a
  versioned URL): the NIST materials keep their name (Material_G4_Cu -> G4_Cu);
- the gas becomes the entity `gas` (default its material in the generator), a parameter of the restG4
  configurations (`restG4 file.yaml --set gas=Neon2%Isobutane2.0bar`, with `--update-gdml` if needed).

Usage (with the Python of the environment where pyg4ometry is installed):
    <venv>/bin/python geometry/generate.py <trexdm-geometry folder> [-o geometry/trexdm.gdml]
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

MATERIALS_URL = ("https://github.com/rest-for-physics-toolkit/rest-common-materials/releases/download/"
                 "v1.2/materials.xml")

# Generator options (module constants of trexdm.py), written in the header of the output
GENERATOR_OPTIONS = ["LEFT_CALIBRATION_OPEN", "RIGHT_CALIBRATION_OPEN", "OPEN_CALIBRATION_LEAD_BLOCKS",
                     "GAS", "CATHODE_TYPE", "SIMPLIFY_MM_GEOMETRY"]

# Volumes the simulations need (the active gas volumes)
REQUIRED_VOLUMES = ["driftGasLeft", "transferGasLeft", "driftGasRight"]

XSI = "http://www.w3.org/2001/XMLSchema-instance"


def git_description(folder):
    """Commit of the clone (short hash and date), with a warning if the generator has local changes."""
    def git(*args):
        return subprocess.run(["git", "-C", folder, *args], check=True, capture_output=True,
                              text=True).stdout.strip()

    commit = git("log", "-1", "--format=%h %ad", "--date=short")
    if git("status", "--porcelain", "--untracked-files=no", "--", "generator"):
        print("Warning: generator/ of the clone has local changes", file=sys.stderr)
        commit += " (with local changes)"
    return commit


def generator_options(script):
    """The values of GENERATOR_OPTIONS in trexdm.py."""
    with open(script) as f:
        source = f.read()
    options = {}
    for name in GENERATOR_OPTIONS:
        match = re.search(rf"^{name}\s*=\s*(.+?)\s*(#.*)?$", source, re.MULTILINE)
        options[name] = match.group(1) if match else "?"
    return options


def run_generator(script, output):
    """Run trexdm.py writing the GDML to output (bytecode not written into the clone)."""
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    subprocess.run([sys.executable, script, "-f", output], check=True, env=env,
                   cwd=os.path.dirname(output))


def rewrite(generated):
    """The generated GDML with the materials entity and the gas entity; returns (text, gas name)."""
    ET.register_namespace("xsi", XSI)
    tree = ET.parse(generated)
    root = tree.getroot()

    materials = root.find("materials")
    defined = {m.get("name") for m in materials.iter("material")}

    # The gas: the only referenced material that is not a NIST one
    refs = {r.get("ref") for r in root.iter("materialref")}
    gases = sorted(r for r in refs if not r.startswith(("G4_", "Material_G4_")))
    if len(gases) != 1:
        sys.exit(f"Error: expected one gas among the materials of the volumes, found {gases}")
    gas = gases[0]
    for name in refs - defined:
        print(f"Warning: material {name} referenced but not defined in the generated GDML", file=sys.stderr)

    for ref in root.iter("materialref"):
        name = ref.get("ref")
        if name == gas:
            ref.set("ref", "@GAS@")
        elif name.startswith("Material_G4_"):
            ref.set("ref", name[len("Material_"):])

    names = {p.get("name") for p in root.iter("physvol")}
    missing = [v for v in REQUIRED_VOLUMES if v not in names]
    if missing:
        sys.exit(f"Error: volumes {missing} not found in the generated GDML")

    # The materials block replaced by the entity (placeholders: ElementTree escapes &)
    index = list(root).index(materials)
    root.remove(materials)
    root.insert(index, ET.Element("MATERIALS_ENTITY"))
    ET.indent(tree, space="    ")
    text = ET.tostring(root, encoding="unicode")
    text = text.replace("<MATERIALS_ENTITY />", "&materials;").replace('ref="@GAS@"', 'ref="&gas;"')
    return text, gas


def header(gas, commit, options):
    """XML declaration, entities and the description of the file."""
    option_lines = "\n".join(f"       {name} = {value}" for name, value in options.items())
    return f"""<?xml version="1.0" encoding="UTF-8" standalone="no" ?>

<!DOCTYPE gdml [
<!ENTITY materials SYSTEM "{MATERIALS_URL}">
<!-- Parameter of the restG4 configurations (or the option set of restG4):
       gas: material of the gas of the vessel (rest-common-materials), e.g. Neon2%Isobutane1.1bar,
            Neon2%Isobutane2.0bar, Neon1%Isobutane10bar -->
<!ENTITY gas "{gas}">
]>

<!-- TREX-DM at the LSC: vessel, field cage with the cathode at z = 0, a Micromegas readout at each end
     (z = +-179.8 mm, the GEM stage only on the left side, +z), copper and lead shielding. The drift is
     along z; +y is up.
     Active gas volumes: driftGasLeft (z 0 to 170.9 mm, up to the GEM), transferGasLeft (GEM to Micromegas,
     z 171.0 to 177.5 mm) and driftGasRight (z -177.5 to 0 mm).

     Do not edit: generated by geometry/generate.py from github.com/TREX-DM/trexdm-geometry
     (generator/trexdm.py, commit {commit}) with the options
{option_lines}
     and the materials of rest-common-materials instead of those of the generator. -->

"""


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("trexdm_geometry", help="folder of the clone of trexdm-geometry")
    parser.add_argument("-o", "--output", default=os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                               "trexdm.gdml"),
                        help="output GDML (default: trexdm.gdml beside this script)")
    args = parser.parse_args()

    folder = os.path.abspath(args.trexdm_geometry)
    script = os.path.join(folder, "generator", "trexdm.py")
    if not os.path.isfile(script):
        sys.exit(f"Error: {script} not found")

    commit = git_description(folder)
    options = generator_options(script)
    with tempfile.TemporaryDirectory() as tmp:
        generated = os.path.join(tmp, "trexdm_generated.gdml")
        run_generator(script, generated)
        text, gas = rewrite(generated)

    with open(args.output, "w") as f:
        f.write(header(gas, commit, options) + text + "\n")
    print(f"Written {args.output} (trexdm-geometry {commit}, gas {gas})")


if __name__ == "__main__":
    main()
