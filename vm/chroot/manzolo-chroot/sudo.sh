# Function to run a command with sudo, preserving environment
run_with_privileges() {
    local cmd_string="$*"
    
    # Log del comando che sta per essere eseguito
    debug "EXECUTING: $cmd_string"
    
    if [[ $EUID -eq 0 ]]; then
        # The output goes to who called, as below: it used to end in the debug
        # log, so that as root "blkid" always answered nothing, and an
        # encrypted disk or a btrfs one was taken for a plain one.
        local root_log root_status=0
        root_log=$(mktemp)
        "$@" 2>"$root_log" || root_status=$?
        while IFS= read -r line; do
            debug "STDERR: $line"
        done < "$root_log"
        rm -f "$root_log"
        return "$root_status"
    fi
    
    # Preserva il log file e gestisce l'output senza interferire con stdout
    local temp_log=$(mktemp)
    local temp_out=$(mktemp)
    local exit_code
    
    debug "Running with sudo: $cmd_string"
    
    # Esegui il comando catturando sia stdout che stderr separatamente
    sudo -E "$@" >"$temp_out" 2>"$temp_log" && exit_code=0 || exit_code=$?
    
    # Log dell'output se presente
    if [[ -s "$temp_out" ]]; then
        while IFS= read -r line; do
            debug "STDOUT: $line"
        done < "$temp_out"
        # Passa stdout alla funzione chiamante
        cat "$temp_out"
    fi
    
    # Log degli errori se presenti
    if [[ -s "$temp_log" ]]; then
        while IFS= read -r line; do
            debug "STDERR: $line"
        done < "$temp_log"
    fi
    
    # Cleanup
    rm -f "$temp_log" "$temp_out"
    
    if [[ $exit_code -ne 0 ]]; then
        debug "Command failed with exit code: $exit_code"
    else
        debug "Command completed successfully"
    fi
    
    return $exit_code
}
