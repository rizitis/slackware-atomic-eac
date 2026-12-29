# images.sh: the images atomic-build made, for the tools in tools/.
# Sourced; needs REPO.
#
# Each build is in its own folder, output_*/<date>-<time>-<kind>/, with
# output_*/latest-<kind> pointing to the newest (see tools/build). An
# image left by a build from before (straight in output_*/) is listed
# too.

# ai_find DIR/NAME...: the files NAME in the build folders of the output
# directories DIR (relative to REPO), all together newest first.
# DIR::SUB/NAME for a file inside a folder of the build (e.g. netboot/).
ai_find() {
    local p d name f b
    for p in "$@"; do
        case "$p" in
            *::*) d=${p%%::*}; name=${p#*::} ;;
            *) d=${p%/*}; name=${p##*/} ;;
        esac
        for f in "$REPO/$d"/*/"$name" "$REPO/$d/$name"; do
            [ -f "$f" ] || continue
            # skip latest-* (a link to a build folder)
            b=${f#"$REPO/$d/"}; b=${b%%/*}
            [ -L "$REPO/$d/$b" ] && continue
            echo "$(stat -c %Y "$f") $f"
        done
    done | sort -rn | cut -d ' ' -f 2-
}

# ai_shown FILE: how an image is shown in a list
ai_shown() {
    echo "${1#$REPO/}   ($(du -h "$1" | cut -f 1), $(date -r "$1" '+%F %T'))"
}

# ai_pick WHAT FILE...: one of the files, asked when there is more than
# one (newest first). Prints the chosen file.
ai_pick() {
    local what=$1 i n ans
    shift
    n=$#
    [ $n -gt 0 ] || return 1
    if [ $n -eq 1 ]; then
        echo "$what: $(ai_shown "$1")" >&2
        echo "$1"
        return 0
    fi
    echo "$n $what (newest first):" >&2
    i=1
    for f in "$@"; do
        echo "  $i) $(ai_shown "$f")" >&2
        i=$((i + 1))
    done
    while :; do
        printf "Which one? [1-%d]: " "$n" >&2
        read -r ans || return 1
        case "$ans" in
            ''|*[!0-9]*) ;;
            *) if [ "$ans" -ge 1 ] && [ "$ans" -le $n ]; then shift $((ans - 1)); echo "$1"; return 0; fi ;;
        esac
    done
}
