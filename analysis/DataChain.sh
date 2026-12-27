#!/bin/bash
# Analysis of the runs of TREX-DM (files of the FEMDAQ, Run<run>_<tag>_TREXDM_<type>_<subrun>.root, e.g.
# Run01000_Calibration109Cd_TREXDM_DAQ_001.root, or of feminos-daq, a file per run R<run>_<tag>_Vm_...root,
# e.g. R01001_Calibration37Ar_Vm_<V>_Vd_<V/cm/bar>_Pr_<bar>_Gain_<g>_Shape_<s>_Clock_<c>.root) with the
# configurations of this repository, both Micromegas planes, in two steps:
#   1. every file of the runs of the file of pairs (ReadPairs.sh: each background with its 109Cd calibration)
#      and of the reference runs of the gain map, but the excluded subruns: RawToTracks.yaml of each plane
#      (R<run>_<subrun>_ANA_<tag>_TREXDM_Plane<plane>_<type>.root, R<run>_ANA_<tag>_TREXDM_Plane<plane>.root
#      for feminos-daq) in the folder of its run
#      (<output dir>/<run>), several files at a time; a file already processed is skipped (a marker
#      <output>.done is written when its restManager ends without error), so the script can be launched
#      again after a stop or when new runs are taken;
#   2. in <output dir>/datasets, for each plane (a single reference for the gain map of the plane, 37Ar runs;
#      the energy of the plane illuminated by the 109Cd source fixed run by run by its calibration as in
#      IAXO, that of the other plane by the map):
#      - the dataset of each run of the pairs from its files not excluded (links in
#        files/<sample>_Plane<plane>; datasets/DataSet.yaml: Dataset_<sample>_Plane<plane>.root, <sample>
#        Calibration<run> or Background<run>), and that of the reference (<sample> Reference<run>, or
#        Reference<first>-<last> for several runs, all their files in a single dataset; the dataset of the
#        calibration when the reference is a single calibration of the pairs);
#      - the gain map of the reference, 37Ar runs (GAIN_MAP_SOURCE) with a large statistics over the whole
#        plane, fitted on its dataset (datasets/GainMap.yaml: Dataset_<reference sample>_Plane<plane>_
#        GainMap.root), and every run corrected by it (Dataset_<sample>_Plane<plane>_GainMap.root,
#        gainMap_Energy in keV of the map; the spectra GainMap_<sample>_Plane<plane>.pdf): the energy of the
#        planes without 109Cd calibration;
#      - in the planes of CALIBRATED_PLANES (by default plane 0, illuminated by the 109Cd source), each
#        calibration calibrated with itself and each background with its calibration
#        (datasets/Calibration.yaml on gainMap_Energy: Dataset_<sample>_Plane<plane>_Calibrated.root,
#        calib_Energy; EnergySpectrum_<sample>_Plane<plane>.pdf).
# Usage, from any folder (rest-for-physics-toolkit set up, e.g. source <install>/thisREST.sh):
#   TREXDM/analysis/DataChain.sh <data dir> <output dir> <file of pairs> <reference runs> [jobs]
#   e.g. TREXDM/analysis/DataChain.sh /data/trexdm /scratch/trexdm /scratch/trexdm/pairs.txt 1001,1004-1006 \
#       16 2>&1 | tee chain.log
# jobs: restManager processes at a time in step 1 (8 by default). The reference runs: a run, or a list
# separated by commas of runs and ranges first-last (every run of a range in the data dir), not backgrounds
# of the pairs (37Ar runs taken in the same conditions, or a calibration of the pairs with
# GAIN_MAP_SOURCE=cd109); those of every plane without REFERENCE_RUNS_<plane>. A reference run not in the
# pairs is processed only in the planes of which it is the reference.
# Environment variables (optional):
#   PLANES: the planes (default "0 1");
#   REFERENCE_RUNS_<plane>: the reference runs of a plane (as <reference runs>), e.g.
#     REFERENCE_RUNS_1=1004-1006 when the K line of the plane with GEM saturates in the reference of the
#     other plane;
#   STEP: all (default), files (step 1 only) or datasets (step 2 only);
#   RAW_TO_TRACKS_OPTIONS: options of RawToTracks.yaml for every file, e.g. "--set driftField=280V/cm";
#   RUN_OPTIONS: a file of options of RawToTracks.yaml per run (after RAW_TO_TRACKS_OPTIONS), a line per run
#     or range of runs, the first line of the run used, # a comment, e.g.
#       1001       --set driftField=110V/cm
#       1002-1010  --set pressure=1.1bar --set driftField=120V/cm
#     (values with units without spaces). A file already processed is not processed again when its options
#     change: remove its .done marker;
#   GAIN_MAP_SOURCE: the peaks of the reference of the map (datasets/GainMap.yaml), ar37 (default; 2.82 keV),
#     ar37L (0.27 keV, when the K line saturates) or cd109 (8 and 22.5 keV, only the plane of the 109Cd
#     source); GAIN_MAP_SOURCE_<plane> for a plane, e.g. GAIN_MAP_SOURCE_1=ar37L (plane 1, with GEM);
#   GAIN_MAP_OPTIONS: options of GainMap.yaml for the fit of the reference, e.g. "--set minEntries=200";
#   CALIBRATED_PLANES: the planes calibrated run by run by their 109Cd calibration (default "0", the plane
#     illuminated by the source, without GEM; "" for none: the energy of every plane from the map);
#   DRY_RUN=1: the commands are written (with the folder where each one runs), not launched.
# Needs bash 4.3 or later (wait -n).

usage="Usage: DataChain.sh <data dir> <output dir> <file of pairs> <reference runs> [jobs]"
dataDir=${1:?$usage}
outputDir=${2:?$usage}
pairsFile=${3:?$usage}
referenceList=${4:?$usage}
jobs=${5:-8}
config=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
step=${STEP:-all}
dryRun=${DRY_RUN:-0}
planes=${PLANES:-0 1}
gainMapSource=${GAIN_MAP_SOURCE:-ar37}
calibratedPlanes=${CALIBRATED_PLANES-0}
runOptionsFile=${RUN_OPTIONS:-}

readoutFile=$(cd "$config/../readouts" && pwd)/TREXDM.root
dataDir=$(realpath -m "$dataDir")
outputDir=$(realpath -m "$outputDir")
pairsFile=$(realpath -m "$pairsFile")
logs=$outputDir/logs
source "$config/ReadPairs.sh"
# The runs of a list of runs and ranges (e.g. 1001,1004-1006), each once in increasing order, separated by
# spaces; returns 1 for a wrong list or a decreasing range: runList <list>
runList() {
    local range run runs=()
    [[ $1 =~ ^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$ ]] || return 1
    for range in ${1//,/ }; do
        [ $((10#${range%-*})) -le $((10#${range#*-})) ] || return 1
        for ((run = 10#${range%-*}; run <= 10#${range#*-}; run++)); do runs+=("$run"); done
    done
    printf '%s\n' "${runs[@]}" | sort -nu | paste -sd' '
}
# The reference runs of each plane: REFERENCE_RUNS_<plane>, otherwise the argument <reference runs>
declare -A referenceRunsOf=()
for plane in $planes; do
    variable=REFERENCE_RUNS_$plane
    if ! referenceRunsOf[$plane]=$(runList "${!variable:-$referenceList}"); then
        echo "$usage (the reference runs of plane $plane '${!variable:-$referenceList}': a run or a list of" \
            "runs and ranges first-last, e.g. 1001,1004-1006)"
        exit 1
    fi
done
if [ -n "$runOptionsFile" ]; then
    runOptionsFile=$(realpath -m "$runOptionsFile")
    if [ ! -f "$runOptionsFile" ]; then
        echo "No file of options per run $runOptionsFile (RUN_OPTIONS)"
        exit 1
    fi
fi

# A command with its output to a log (and to the screen unless quiet), or written with DRY_RUN=1:
#   execute <log> <quiet: 0 or 1> <command> [arguments]; returns the exit status of the command
execute() {
    local log=$1 quiet=$2
    shift 2
    if [ "$dryRun" = "1" ]; then
        printf '%q ' "$@"
        printf '2>&1 | tee %q\n' "$log"
        return 0
    fi
    if [ "$quiet" = "1" ]; then
        "$@" 2>&1 | tee "$log" >/dev/null
    else
        "$@" 2>&1 | tee "$log"
    fi
    return "${PIPESTATUS[0]}"
}

# A command without log (written with DRY_RUN=1)
doCommand() {
    if [ "$dryRun" = "1" ]; then
        printf '%q ' "$@"
        printf '\n'
    else
        "$@"
    fi
}

# Changes to a folder (written with DRY_RUN=1)
changeTo() {
    [ "$dryRun" = "1" ] && printf 'cd %q\n' "$1"
    [ "$dryRun" = "1" ] || cd "$1"
}

# The options of RawToTracks.yaml of a run in the file RUN_OPTIONS (empty if none): runOptions <run>
runOptions() {
    local run=$1 range rest first last
    [ -z "$runOptionsFile" ] && return 0
    while read -r range rest; do
        [ -z "$range" ] || [[ $range == \#* ]] && continue
        if ! [[ $range =~ ^[0-9]+(-[0-9]+)?$ ]]; then
            echo "$runOptionsFile: wrong run or range '$range'" >&2
            continue
        fi
        first=$((10#${range%-*}))
        last=$((10#${range#*-}))
        if [ "$run" -ge "$first" ] && [ "$run" -le "$last" ]; then
            echo "${rest%%#*}"
            return 0
        fi
    done <"$runOptionsFile"
}

# The run (a number), its 5 digits, tag, type and subrun of a file of the FEMDAQ or of feminos-daq from its
# name (feminos-daq: subrun 000, no type, the tag up to _Vm_): daqFile <file>, sets fileFormat (femdaq or
# feminos, the input of RawToTracks.yaml), fileRun, fileRun5, fileTag, fileType and fileSubrun; returns 1 if
# it is not such a file
daqFile() {
    local base=${1##*/}
    if [[ $base =~ ^Run([0-9]{5})_(.+)_TREXDM_([^_]+)_([0-9]{3})\.root$ ]]; then
        fileFormat=femdaq
        fileType=${BASH_REMATCH[3]}
        fileSubrun=${BASH_REMATCH[4]}
    elif [[ $base =~ ^R([0-9]{5})_(.+)\.root$ ]] && [[ $base != *_ANA_* ]]; then
        fileFormat=feminos
        fileType=
        fileSubrun=000
    else
        return 1
    fi
    fileRun5=${BASH_REMATCH[1]}
    fileRun=$((10#$fileRun5))
    fileTag=${BASH_REMATCH[2]%%_Vm_*}
}

# The files of each run of the data dir (runFiles, one per line); a run of feminos-daq has a single file
declare -A runFiles=() runFormat=()
for file in "$dataDir"/*; do
    [ -f "$file" ] && daqFile "$file" || continue
    if [ -n "${runFormat[$fileRun]}" ] && { [ "$fileFormat" = "feminos" ] ||
        [ "${runFormat[$fileRun]}" = "feminos" ]; }; then
        echo "The run $fileRun has a file of feminos-daq and other files in $dataDir: ${file##*/}"
        exit 1
    fi
    runFormat[$fileRun]=$fileFormat
    runFiles[$fileRun]+=$file$'\n'
done
if [ "${#runFiles[@]}" = "0" ]; then
    echo "No files of the FEMDAQ (Run<run>_<tag>_TREXDM_<type>_<subrun>.root) nor of feminos-daq" \
        "(R<run>_<tag>_Vm_...root) in $dataDir"
    exit 1
fi

# The pairs and the reference, checked before anything is launched: their runs in the data dir
readPairs "$pairsFile" || exit 1
pairRuns="${calibrations[*]} ${backgrounds[*]}"
# The runs processed and the planes of each one (planesOf): the runs of the pairs in every plane, the
# reference runs in the planes of which they are the reference
declare -A planesOf=() referenceSampleOf=()
runs=
for run in $pairRuns; do planesOf[$run]=$planes; done
for plane in $planes; do
    read -ra referenceRuns <<<"${referenceRunsOf[$plane]}"
    for run in "${referenceRuns[@]}"; do
        if [ -n "${calibrationOf[$run]}" ]; then
            echo "The reference run $run of plane $plane is a background of $pairsFile"
            exit 1
        fi
        [ -z "${planesOf[$run]}" ] && runs+="$run "
        [[ " ${planesOf[$run]} " == *" $plane "* ]] || planesOf[$run]+="${planesOf[$run]:+ }$plane"
    done
    # The sample of the reference of the gain map of the plane: that of a single calibration of the pairs,
    # otherwise Reference<run> or Reference<first>-<last>, a dataset of all its reference runs
    if [ "${#referenceRuns[@]}" = "1" ] && [[ " ${calibrations[*]} " == *" ${referenceRuns[0]} "* ]]; then
        referenceSampleOf[$plane]=$(sampleOf "${referenceRuns[0]}")
    elif [ "${#referenceRuns[@]}" = "1" ]; then
        referenceSampleOf[$plane]=Reference${referenceRuns[0]}
    else
        referenceSampleOf[$plane]=Reference${referenceRuns[0]}-${referenceRuns[-1]}
    fi
done
runs+=$pairRuns
for run in $runs; do
    if [ -z "${runFiles[$run]}" ]; then
        echo "The run $run has no files in $dataDir"
        exit 1
    fi
done
for background in "${backgrounds[@]}"; do
    without=${excluded[$background]:+ (without the subruns ${excluded[$background]})}
    echo "# Background $background$without: calibration ${calibrationOf[$background]}"
done
# The source of the map of a plane: GAIN_MAP_SOURCE_<plane>, otherwise GAIN_MAP_SOURCE
planeSource() {
    local variable=GAIN_MAP_SOURCE_$1
    echo "${!variable:-$gainMapSource}"
}
for plane in $planes; do
    echo "# Reference of the gain map of plane $plane: ${referenceSampleOf[$plane]}, runs" \
        "${referenceRunsOf[$plane]} ($(planeSource "$plane"))"
done
echo "# Planes calibrated by their 109Cd calibration: ${calibratedPlanes:-none}"

if [ "$dryRun" = "1" ]; then
    echo "# Dry run: the commands are not launched"
else
    mkdir -p "$logs" "$outputDir/datasets"
    if ! restManager --version 2>&1 | grep -q "rest-for-physics-toolkit"; then
        echo "restManager is not that of rest-for-physics-toolkit (source <install>/thisREST.sh)"
        exit 1
    fi
fi

# Step 1: a file of the FEMDAQ or of feminos-daq through RawToTracks.yaml for a plane, with the options of
# its run, in the folder of its run; the output of each restManager only to its log (several at a time),
# the screen says when each one starts and ends (follow one with tail -f <log>)
processFile() {
    local file=$1 folder=$2 plane=$3 base=${1##*/}
    daqFile "$file"
    base=${base%.root}
    local ana=$folder/R${fileRun5}_${fileSubrun}_ANA_${fileTag}_TREXDM_Plane${plane}_${fileType}.root
    [ "$fileFormat" = "feminos" ] && ana=$folder/R${fileRun5}_ANA_${fileTag}_TREXDM_Plane${plane}.root
    local log=$logs/${base}_Plane${plane}_ANA.log options
    [ -f "$ana.done" ] && return 0
    options=$(runOptions "$fileRun")
    [ "$dryRun" = "1" ] || echo "Start RawToTracks $base plane $plane $options (log $log)"
    if execute "$log" 1 restManager --c "$config/RawToTracks.yaml" --i "$file" --o "$ana" \
        --set "readoutFile=$readoutFile" --set "plane=$plane" --set "input=$fileFormat" \
        $RAW_TO_TRACKS_OPTIONS $options; then
        [ "$dryRun" = "1" ] || [ ! -f "$ana" ] || touch "$ana.done"
        [ "$dryRun" = "1" ] || echo "Done $base plane $plane"
    else
        echo "FAILED RawToTracks: $file plane $plane (log $log)"
    fi
}

if [ "$step" = "all" ] || [ "$step" = "files" ]; then
    running=0
    for run in $runs; do
        folder=$outputDir/$run
        doCommand mkdir -p "$folder"
        mapfile -t files <<<"${runFiles[$run]%$'\n'}"
        for file in "${files[@]}"; do
            daqFile "$file"
            isExcluded "$fileSubrun" "${excluded[$run]}" && continue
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

# The dataset of a sample for a plane from the outputs of its runs without the excluded subruns (links in
# files/<sample>_Plane<plane>): makeDataSet <sample> <plane> <run> [run...]
makeDataSet() {
    local sample=$1 plane=$2 run ana name
    shift 2
    local links=files/${sample}_Plane$plane
    doCommand mkdir -p "$links"
    # The links of a previous launch (the excluded subruns may have changed)
    doCommand find "$links" -maxdepth 1 -type l -delete
    for run in "$@"; do
        for ana in "$outputDir/$run"/R*_ANA_*_Plane${plane}{_*,}.root; do
            [ -f "$ana" ] || continue
            name=${ana##*/}
            # The subrun of the FEMDAQ (R<run>_<subrun>_ANA_...); feminos-daq, a file per run, never excluded
            if [[ $name =~ ^R[0-9]{5}_([0-9]{3})_ANA_ ]] &&
                isExcluded "${BASH_REMATCH[1]}" "${excluded[$run]}"; then
                echo "# $name excluded"
                continue
            fi
            doCommand ln -sfn "$ana" "$links/"
        done
    done
    execute "$logs/dataset_${sample}_Plane$plane.log" 0 restManager --c "$config/datasets/DataSet.yaml" \
        --i "$links/R*_ANA_*.root" --o "Dataset_${sample}_Plane$plane.root"
}

# Step 2: for each plane the datasets, the gain map of the reference and every run corrected by it, and
# the energy calibration of each run with its calibration
if [ "$step" = "all" ] || [ "$step" = "datasets" ]; then
    changeTo "$outputDir/datasets" || exit 1
    failed=0
    for plane in $planes; do
        for run in $pairRuns; do
            makeDataSet "$(sampleOf "$run")" "$plane" "$run" || failed=1
        done
        referenceSample=${referenceSampleOf[$plane]}
        if [[ $referenceSample == Reference* ]]; then
            # shellcheck disable=SC2086 # the runs separated by spaces
            makeDataSet "$referenceSample" "$plane" ${referenceRunsOf[$plane]} || failed=1
        fi
        reference=${referenceSample}_Plane$plane
        map=Dataset_${reference}_GainMap.root
        source=$(planeSource "$plane")
        plotRange=40
        [ "$source" = "ar37" ] && plotRange=10
        # ar37L: the L line corrected by the map (the K line of saturated strips is not)
        [ "$source" = "ar37L" ] && plotRange=1
        if ! execute "$logs/gainmap_$reference.log" 0 restManager --c "$config/datasets/GainMap.yaml" \
            --i "Dataset_$reference.root" --set source="$source" --set plotRange=$plotRange \
            --set save="GainMap_$reference.pdf" $GAIN_MAP_OPTIONS; then
            echo "FAILED gain map of the reference $referenceSample, plane $plane"
            failed=1
            continue
        fi
        for run in $pairRuns; do
            sample=$(sampleOf "$run")
            [ "$sample" = "$referenceSample" ] && continue
            execute "$logs/gainmap_${sample}_Plane$plane.log" 0 restManager \
                --c "$config/datasets/GainMap.yaml" --i "Dataset_${sample}_Plane$plane.root" \
                --set reference="$map" --set save="GainMap_${sample}_Plane$plane.pdf" || failed=1
        done
        [[ " $calibratedPlanes " == *" $plane "* ]] || continue
        for run in "${calibrations[@]}" "${backgrounds[@]}"; do
            sample=$(sampleOf "$run")
            calibration=Calibration${calibrationOf[$run]:-$run}
            execute "$logs/calibration_${sample}_Plane$plane.log" 0 restManager \
                --c "$config/datasets/Calibration.yaml" --i "Dataset_${sample}_Plane${plane}_GainMap.root" \
                --set calibration="Dataset_${calibration}_Plane${plane}_GainMap.root" \
                --set save="EnergySpectrum_${sample}_Plane$plane.pdf" || failed=1
        done
    done
    [ "$failed" = "0" ] || echo "FAILED some datasets (logs in $logs)"
    [ "$dryRun" = "1" ] || echo "Datasets in $outputDir/datasets:" \
        "Dataset_<sample>_Plane<plane>_GainMap.root (gainMap_Energy, keV of the map)," \
        "_Calibrated.root (calib_Energy, planes ${calibratedPlanes:-none})"
fi
