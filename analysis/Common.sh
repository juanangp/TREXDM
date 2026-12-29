#!/bin/bash
# Functions shared by the analysis scripts of TREX-DM (sourced by DataChain.sh and lowgain/LowGainChain.sh),
# which set dryRun (DRY_RUN=1: the commands written, not launched) and, for runOptions, runOptionsFile
# (RUN_OPTIONS).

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
    elif [[ $base =~ ^R([0-9]{5})_(.+)\.root$ ]] && [[ $base != *_ANA_* ]] && [[ $base != *_ALPHA* ]]; then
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

# The runs of a data dir from the names of their files (daqFile): scanDataDir <data dir> sets, for each run,
# runFiles (its files, one per line; a run of feminos-daq has a single file), runFormat (femdaq or feminos)
# and runTag (the tag of its first file), and dataRuns (all the runs, in order); returns 1 with a message
# for a run with a file of feminos-daq and other files, or a data dir without such files
scanDataDir() {
    local file
    declare -gA runFiles=() runFormat=() runTag=()
    for file in "$1"/*; do
        [ -f "$file" ] && daqFile "$file" || continue
        if [ -n "${runFormat[$fileRun]}" ] && { [ "$fileFormat" = "feminos" ] ||
            [ "${runFormat[$fileRun]}" = "feminos" ]; }; then
            echo "The run $fileRun has a file of feminos-daq and other files in $1: ${file##*/}"
            return 1
        fi
        runFormat[$fileRun]=$fileFormat
        runFiles[$fileRun]+=$file$'\n'
        [ -n "${runTag[$fileRun]}" ] || runTag[$fileRun]=$fileTag
    done
    if [ "${#runFiles[@]}" = "0" ]; then
        echo "No files of the FEMDAQ (Run<run>_<tag>_TREXDM_<type>_<subrun>.root) nor of feminos-daq" \
            "(R<run>_<tag>_Vm_...root) in $1"
        return 1
    fi
    dataRuns=$(printf '%s\n' "${!runFiles[@]}" | sort -n | paste -sd' ')
}

# The runs of a list that are runs of the data dir (scanDataDir before) with a tag matching a regex:
# selectRuns <list> <regex>; list: runs and ranges first-last separated by commas (runList), or all (every
# run of the data dir with such a tag). Sets runs (separated by spaces); a run of a range with another tag
# or without files is skipped, a single run is an error (returns 1 with a message, as when no run is left)
selectRuns() {
    local list=$1 pattern=$2 item run
    runs=
    if [ "$list" = "all" ]; then
        for run in $dataRuns; do
            [[ ${runTag[$run]} =~ $pattern ]] && runs+="$run "
        done
    else
        if ! runList "$list" >/dev/null; then
            echo "Wrong list of runs '$list': runs and ranges first-last separated by commas, or all"
            return 1
        fi
        for item in ${list//,/ }; do
            if [[ $item == *-* ]]; then
                for run in $(runList "$item"); do
                    [[ ${runTag[$run]:-} =~ $pattern ]] && runs+="$run "
                done
                continue
            fi
            run=$((10#$item))
            if ! [[ ${runTag[$run]:-} =~ $pattern ]]; then
                echo "The run $run has no tag matching $pattern (${runTag[$run]:-no files in the data dir})"
                return 1
            fi
            runs+="$run "
        done
        # shellcheck disable=SC2086 # the runs separated by spaces
        runs=$(printf '%s\n' $runs | sort -nu | paste -sd' ')
    fi
    runs=${runs% }
    if [ -z "$runs" ]; then
        echo "No runs with a tag matching $pattern in '$list'"
        return 1
    fi
}
