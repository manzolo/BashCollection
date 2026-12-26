load_config() {
    if [[ "$USE_CONFIG" == true ]]; then
        if [[ -f "$CONFIG_FILE_PATH" ]]; then
            debug "Loading configuration from $CONFIG_FILE_PATH"
            source "$CONFIG_FILE_PATH"
            
            # Check if virtual image is specified in config
            if [[ -n "${VIRTUAL_IMAGE:-}" ]]; then
                VIRTUAL_MODE=true
            fi
        else
            error "Configuration file not found: $CONFIG_FILE_PATH"
            exit 1
        fi
    elif [[ -f "$CONFIG_FILE" ]] && [[ "$QUIET_MODE" == false ]]; then
        local use=false
        screen_open
        ! ui_yes "Configuration" "There is a configuration file. Use it?" yes "$CONFIG_FILE" || use=true
        screen_close
        if [[ "$use" == true ]]; then
            debug "Loading default configuration file"
            source "$CONFIG_FILE"
            
            # Check if virtual image is specified in config
            if [[ -n "${VIRTUAL_IMAGE:-}" ]]; then
                VIRTUAL_MODE=true
            fi
        fi
    fi
}