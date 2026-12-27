cleanup() {
    log "🧹 Cleaning up resources..."
    cleanup_resources
    # the notes of a run without menus, a folder of its own made by mktemp: only here, at the very
    # end, because the run reads them after its operation to tell a question from a failure
    # what a VHD was being read through, if the run ended in the middle of a comparison
    if [ -n "${VEIL_DIR:-}" ] && [ -d "$VEIL_DIR" ]; then
        rm -f -- "$VEIL_DIR/veil.qcow2"; rmdir -- "$VEIL_DIR" 2>/dev/null
    fi
    if [ -n "${BATCH_STATE:-}" ] && [ -d "$BATCH_STATE" ]; then
        rm -rf -- "$BATCH_STATE"
    fi
}

# Lets go of what this run has: its loop device and its unfinished images. Nothing is looked for by
# name: a glob on the number of the process took the files of other runs too (1234 is the beginning
# of 12345).
cleanup_resources() {
    if declare -F p2v_release >/dev/null; then
        p2v_release
    fi
    sync 2>/dev/null || true
}
