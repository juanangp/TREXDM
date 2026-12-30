#!/bin/bash
# Analysis of the alphas of the runs of alphas of TREX-DM (the mesh of a plane at a low gain, the alphas not
# saturated; files of the FEMDAQ or of feminos-daq, names in daqFile of ../Common.sh, e.g.
# Run01004_BkgAlphasRight_TREXDM_DAQ_001.root), as AlphaCAMM (analysis/DataChain.sh): no energy calibration,
# no pairs, run by run, apart from the chain of the nominal runs (../DataChain.sh):
#   1. each file of the runs, for the plane of its alphas: RawToAlphas.yaml
#      (R<run>_<subrun>_ALPHA_Plane<plane>.root in the folder of its run, <output dir>/<run>), several files
#      at a time; a file already processed is skipped (a marker <output>.done is written when its restManager
#      ends without error), so the script can be launched again after a stop or when new runs are taken;
#   2. for each run and plane, in <output dir>/datasets: its dataset (DataSet.yaml,
#      Dataset_Alphas<run>_Plane<plane>.root) and its plots (AlphaPlots.yaml,
#      AlphaPlots_Alphas<run>_Plane<plane>.pdf: origins, spectra, lengths, angles and rates of the alphas of
#      each direction along the drift); then the summary of the runs and planes of the launch (AlphaSummary.C:
#      table of the alphas of each direction, their rates and median energy and length, in logs/summary.log,
#      and AlphaSummary.pdf).
# The runs of alphas: those with AlphasRight or AlphasLeft in their tag (e.g. BkgAlphasRight,
# BkgLeftAlphasRight, BkgAlphasRightAllCh), the plane of the alphas from it: Right, plane 0 (without GEM),
# Left, plane 1 (behind the GEM).
# Usage, from any folder (rest-for-physics-toolkit set up, e.g. source <install>/thisREST.sh):
#   TREXDM/analysis/lowgain/LowGainChain.sh <data dir> <output dir> <runs> [jobs]
#   e.g. RUN_OPTIONS=/scratch/trexdm/runOptions.txt TREXDM/analysis/lowgain/LowGainChain.sh /data/trexdm \
#       /scratch/trexdm/alphas 1004-1010,1012 16 2>&1 | tee alphas.log
# runs: a run, or a list separated by commas of runs and ranges first-last, or all (every run of alphas of
#   the data dir); a run of a range that is not a run of alphas is skipped, a single run that is not is an
#   error.
# jobs: restManager processes at a time in step 1 (8 by default).
# Environment variables (optional):
#   PLANES: the planes of every run (e.g. "0 1"), instead of the plane of its tag;
#   STEP: all (default), files (step 1 only) or datasets (step 2 only);
#   RAW_TO_TRACKS_OPTIONS: options of RawToAlphas.yaml for every run (as for ../DataChain.sh);
#   ALPHA_OPTIONS: options of RawToAlphas.yaml for every run after those, e.g. "--set hitThreshold=80" or
#     the reconstruction velocity of the alphas, "--set recoDriftVelocity=20mm/us" (RawToAlphas.yaml);
#   RUN_OPTIONS: a file of options per run (after the others; format in ../DataChain.sh, the same file:
#     RawToAlphas.yaml has the parameters of ../RawToTracks.yaml);
#   REDO=1: the files already processed again (their .done ignored; after a stop, launch without it);
#   PLOT_OPTIONS: options of AlphaPlots.yaml, e.g. "--set maxEnergy=500000";
#   DRY_RUN=1: the commands are written (with the folder where each one runs), not launched; nothing is
#     created, and the files already processed (.done) are skipped as in a real launch.
# Needs bash 4.3 or later (wait -n).

usage="Usage: LowGainChain.sh <data dir> <output dir> <runs, e.g. 1004-1010,1012 or all> [jobs]"
dataDir=${1:?$usage}
outputDir=${2:?$usage}
runSelection=${3:?$usage}
jobs=${4:-8}
config=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
analysis=$(dirname "$config")
step=${STEP:-all}
dryRun=${DRY_RUN:-0}
runOptionsFile=${RUN_OPTIONS:-}
redo=${REDO:-0}
source "$analysis/Common.sh"

readoutFile=$(cd "$analysis/../readouts" && pwd)/TREXDM.root
dataDir=$(realpath -m "$dataDir")
outputDir=$(realpath -m "$outputDir")
logs=$outputDir/logs
if [ -n "$runOptionsFile" ]; then
    runOptionsFile=$(realpath -m "$runOptionsFile")
    if [ ! -f "$runOptionsFile" ]; then
        echo "No file of options per run $runOptionsFile (RUN_OPTIONS)"
        exit 1
    fi
fi

# The runs of alphas given (scanDataDir and selectRuns of ../Common.sh) and the plane of each one
scanDataDir "$dataDir" || exit 1
selectRuns "$runSelection" "Alphas(Right|Left)" || exit 1
declare -A planesOf=()
for run in $runs; do
    if [ -n "${PLANES:-}" ]; then
        planesOf[$run]=$PLANES
    elif [[ ${runTag[$run]} == *AlphasRight* ]]; then
        planesOf[$run]=0
    else
        planesOf[$run]=1
    fi
    echo "# Run $run (${runTag[$run]}): plane ${planesOf[$run]}"
done

if [ "$dryRun" = "1" ]; then
    echo "# Dry run: the commands are not launched"
else
    mkdir -p "$logs" "$outputDir/datasets"
    if ! restManager --version 2>&1 | grep -q "rest-for-physics-toolkit"; then
        echo "restManager is not that of rest-for-physics-toolkit (source <install>/thisREST.sh)"
        exit 1
    fi
fi

# Step 1: a file through RawToAlphas.yaml for a plane with the input of its format and the options of its
# run, in the folder of its run, the output named here (R<run>_<subrun>_ALPHA_Plane<plane>.root, whatever
# the format); the output of restManager only to its log (several at a time), the screen says when each one
# starts and ends
processFile() {
    local file=$1 folder=$2 plane=$3 base=${1##*/} output options log
    daqFile "$file"
    base=${base%.root}
    output=$folder/R${fileRun5}_${fileSubrun}_ALPHA_Plane${plane}.root
    log=$logs/${base}_Plane${plane}_ALPHA.log
    [ "$redo" = "1" ] || [ ! -f "$output.done" ] || return 0
    options=$(runOptions "$fileRun")
    [ "$dryRun" = "1" ] || rm -f "$output.done"
    [ "$dryRun" = "1" ] || echo "Start RawToAlphas $base plane $plane $options (log $log)"
    if execute "$log" 1 restManager --c "$config/RawToAlphas.yaml" --i "$file" --o "$output" \
        --set "readoutFile=$readoutFile" --set "plane=$plane" --set "input=$fileFormat" \
        $RAW_TO_TRACKS_OPTIONS $ALPHA_OPTIONS $options; then
        [ "$dryRun" = "1" ] || [ ! -f "$output" ] || touch "$output.done"
        [ "$dryRun" = "1" ] || echo "Done $base plane $plane"
    else
        echo "FAILED RawToAlphas: $file plane $plane (log $log)"
    fi
}

if [ "$step" = "all" ] || [ "$step" = "files" ]; then
    running=0
    for run in $runs; do
        folder=$outputDir/$run
        doCommand mkdir -p "$folder"
        mapfile -t files <<<"${runFiles[$run]%$'\n'}"
        for file in "${files[@]}"; do
            for plane in ${planesOf[$run]}; do
                if [ "$dryRun" = "1" ]; then
                    processFile "$file" "$folder" "$plane"
                    continue
                fi
                processFile "$file" "$folder" "$plane" &
                running=$((running + 1))
                if [ "$running" -ge "$jobs" ]; then
                    wait -n
                    running=$((running - 1))
                fi
            done
        done
    done
    wait
fi

# Step 2: the dataset and the plots of each run and plane
if [ "$step" = "all" ] || [ "$step" = "datasets" ]; then
    changeTo "$outputDir/datasets" || exit 1
    failed=0
    samples=""
    for run in $runs; do
        printf -v run5 "%05d" "$run"
        for plane in ${planesOf[$run]}; do
            sample=Alphas${run}_Plane$plane
            execute "$logs/dataset_$sample.log" 0 restManager --c "$config/DataSet.yaml" \
                --i "$outputDir/$run/R${run5}_*_ALPHA_Plane$plane.root" --o "Dataset_$sample.root" ||
                { failed=1; continue; }
            samples+="$sample "
            execute "$logs/plots_$sample.log" 0 restManager --c "$config/AlphaPlots.yaml" \
                --set sample="$sample" --set plane="$plane" $PLOT_OPTIONS || failed=1
        done
    done
    # Summary of the runs with a dataset: table and AlphaSummary.pdf (AlphaSummary.C, interpreted)
    if [ -n "$samples" ]; then
        execute "$logs/summary.log" 0 restRoot -l -b -q -e \
            ".x $config/AlphaSummary.C(\".\", \"${samples% }\")" || failed=1
    fi
    [ "$failed" = "0" ] || echo "FAILED datasets, plots or summary of some runs (logs in $logs)"
    [ "$dryRun" = "1" ] ||
        echo "Datasets, AlphaPlots_Alphas<run>_Plane<plane>.pdf and AlphaSummary.pdf in $outputDir/datasets"
fi
