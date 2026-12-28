#!/bin/bash

# The folder of the files of this run is made by the main script. Who sources the modules alone
# (a test) and has not said where, gets one too: never a name in /tmp that can be guessed.
[ -n "${VMDM_RUN_DIR:-}" ] || VMDM_RUN_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vm-disk-manager.XXXXXXXX")

# Configurazione dell'ambiente per ridurre i warning lsof
configure_lsof_environment() {
    # Imposta variabili d'ambiente per ridurre warning lsof
    export LSOF_AVOID_WARNINGS=1
    
    # Crea un alias per lsof con opzioni silenziose se non esiste
    if ! alias lsof >/dev/null 2>&1; then
        alias lsof='lsof -w'
    fi
}