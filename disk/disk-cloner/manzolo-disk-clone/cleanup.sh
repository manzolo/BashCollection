cleanup() {
    log "🧹 Cleaning up resources..."
    cleanup_resources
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
