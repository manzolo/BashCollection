#!/bin/bash

# Codici ANSI per i colori
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# Destination directories
# (both can be pointed elsewhere, which is how tests/installer/test.sh runs without root)
INSTALL_DIR="${BASHCOLLECTION_BIN_DIR:-/usr/local/bin}"                # For main script symlinks
SCRIPT_BASE_DIR="${BASHCOLLECTION_SHARE_DIR:-/usr/local/share/scripts}"  # For script directories and subdirectories

# Determina la directory base dello script
# Se lo script è installato come symlink, trova la directory originale
if [ -L "${BASH_SOURCE[0]}" ]; then
    SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
else
    SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
fi

# The catalogue of the tools, in the root of the checkout
CATALOG_FILE="$SCRIPT_DIR/catalog.tsv"
SCRIPT_NAME="manage_scripts"

# Check if the script is run with root permissions (only for install/uninstall)
check_root_permissions() {
    # root is needed to write the destinations, not in itself
    if [ "$(id -u)" -ne 0 ] && { [ ! -w "$INSTALL_DIR" ] || [ ! -w "$(dirname "$SCRIPT_BASE_DIR")" ]; }; then
        echo -e "${RED}This operation requires root permissions. Please use 'sudo'.${NC}"
        exit 1
    fi
}

# The catalogue: one row per tool (command, script, aliases, modules, ci). It is the only
# definition of what a tool is: a script that is not in it is not installed, listed or built.
declare -a INCLUDED_FILES      # entry points, absolute paths, in catalogue order
declare -A CATALOG_COMMAND     # script (relative path) -> the command it is installed as
declare -A CATALOG_ALIASES     # script -> its other names, space separated
declare -A CATALOG_MODULES     # script -> directory of the files it sources (relative), or empty
declare -A CATALOG_CI          # script -> pkg | lint | -

load_catalog() {
    local debug_mode="${1:-false}"
    local command script aliases modules ci rest name line_no=0 errors=0
    local -A seen_name=() seen_script=()
    INCLUDED_FILES=(); CATALOG_COMMAND=(); CATALOG_ALIASES=(); CATALOG_MODULES=(); CATALOG_CI=()

    if [ ! -f "$CATALOG_FILE" ]; then
        echo -e "${RED}✖ Catalogue not found: $CATALOG_FILE${NC}" >&2
        exit 1
    fi
    while read -r command script aliases modules ci rest || [ -n "$command" ]; do
        line_no=$((line_no + 1))
        [ -z "$command" ] && continue
        [[ "$command" == \#* ]] && continue
        if [ -z "$ci" ] || [ -n "$rest" ]; then
            echo -e "${RED}✖ $CATALOG_FILE:$line_no: five columns expected (command script aliases modules ci)${NC}" >&2
            errors=1; continue
        fi
        if [ ! -f "$SCRIPT_DIR/$script" ]; then
            echo -e "${RED}✖ $CATALOG_FILE:$line_no: no such script: $script${NC}" >&2
            errors=1; continue
        fi
        if [ -n "${seen_script[$script]:-}" ]; then
            echo -e "${RED}✖ $CATALOG_FILE:$line_no: $script is listed twice${NC}" >&2
            errors=1; continue
        fi
        seen_script[$script]=1
        [ "$aliases" = "-" ] && aliases=""
        [ "$modules" = "-" ] && modules=""
        aliases="${aliases//,/ }"
        for name in $command $aliases; do
            if [ -n "${seen_name[$name]:-}" ]; then
                echo -e "${RED}✖ $CATALOG_FILE:$line_no: the name '$name' is already taken by ${seen_name[$name]}${NC}" >&2
                errors=1
            fi
            seen_name[$name]="$script"
        done
        INCLUDED_FILES+=("$SCRIPT_DIR/$script")
        CATALOG_COMMAND[$script]="$command"
        CATALOG_ALIASES[$script]="$aliases"
        CATALOG_MODULES[$script]="$modules"
        CATALOG_CI[$script]="$ci"
        if [ "$debug_mode" = "true" ]; then
            echo -e "   ${GREEN}✔${NC} ${YELLOW}$command${NC}${aliases:+ (also: $aliases)} ${BLUE}$script${NC}  ci=$ci"
        fi
    done < "$CATALOG_FILE"
    if [ "$errors" -ne 0 ]; then
        echo -e "${RED}✖ The catalogue has errors: nothing done.${NC}" >&2
        exit 1
    fi
    if [ "$debug_mode" = "true" ]; then
        echo -e "${YELLOW}>> ${#INCLUDED_FILES[@]} tools in the catalogue${NC}"
    fi
}

# The command a script is installed as
get_command_name() {
    local script_path="$1"
    echo "${CATALOG_COMMAND[${script_path#$SCRIPT_DIR/}]}"
}

# Its other names, one per line
get_alias_names() {
    local script_path="$1" name
    for name in ${CATALOG_ALIASES[${script_path#$SCRIPT_DIR/}]}; do
        echo "$name"
    done
}

# Copies what a tool is made of into TARGET_DIR: its entry point and, next to it, its
# directory of modules. Nothing else from the directory the script lives in.
copy_tool_files() {
    local script_path="$1" target_dir="$2"
    local modules="${CATALOG_MODULES[${script_path#$SCRIPT_DIR/}]}"
    mkdir -p "$target_dir" || return 1
    cp "$script_path" "$target_dir/" || return 1
    chmod 755 "$target_dir/$(basename "$script_path")"
    if [ -n "$modules" ]; then
        rm -rf "${target_dir:?}/$(basename "$modules")"
        cp -r "$SCRIPT_DIR/$modules" "$target_dir/" || return 1
        chmod -R 755 "$target_dir/$(basename "$modules")"
    fi
}

# Looks a tool up by command or alias, exact match only.
# Sets FOUND_SCRIPT (absolute path) and FOUND_NAME (its command); returns 1 when there is none.
find_script_by_name() {
    local wanted="$1" script_path name
    FOUND_SCRIPT=""; FOUND_NAME=""
    for script_path in "${INCLUDED_FILES[@]}"; do
        for name in $(get_command_name "$script_path") $(get_alias_names "$script_path"); do
            if [ "$name" = "$wanted" ]; then
                FOUND_SCRIPT="$script_path"
                FOUND_NAME=$(get_command_name "$script_path")
                return 0
            fi
        done
    done
    return 1
}

# Nuova funzione per il menu interattivo
show_interactive_menu() {
    clear
    echo -e "${BOLD}${BLUE}╔══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}${BLUE}║              📜 SCRIPT MANAGER MENU                      ║${NC}"
    echo -e "${BOLD}${BLUE}╚══════════════════════════════════════════════════════════╝${NC}"
    echo ""
    
    local options=(
        "🔧 Install Scripts"
        "🗑️  Uninstall Scripts"
        "📋 List Available Scripts"
        "🚀 Run a Script"
        "📦 Build & Publish to Repository"
        "🔍 Debug Information"
        "🔄 Update Scripts from Git"
        "❌ Exit"
    )

    local commands=(
        "install_menu"
        "uninstall_menu"
        "list_menu"
        "run_script_menu"
        "publish_menu"
        "debug_menu"
        "update_menu"
        "exit"
    )
    
    while true; do
        echo -e "${CYAN}Choose an option:${NC}"
        echo ""
        
        for i in "${!options[@]}"; do
            echo -e "  ${YELLOW}$((i+1)).${NC} ${options[i]}"
        done
        echo ""
        
        read -p "$(echo -e "${BOLD}Enter your choice [1-${#options[@]}]:${NC} ")" choice
        
        if [[ "$choice" =~ ^[1-9][0-9]*$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#options[@]}" ]; then
            echo ""
            case "${commands[$((choice-1))]}" in
                "install_menu")
                    install_menu
                    ;;
                "uninstall_menu")
                    uninstall_menu
                    ;;
                "list_menu")
                    list_menu
                    ;;
                "run_script_menu")
                    run_script_menu
                    ;;
                "debug_menu")
                    debug_menu
                    ;;
                "update_menu")
                    update_menu
                    ;;
                "exit")
                    echo -e "${GREEN}Goodbye! 👋${NC}"
                    exit 0
                    ;;
            esac
        else
            echo -e "${RED}Invalid choice. Please enter a number between 1 and ${#options[@]}.${NC}"
        fi
        
        echo ""
        read -p "$(echo -e "${CYAN}Press Enter to continue...${NC}")" 
        clear
        echo -e "${BOLD}${BLUE}╔══════════════════════════════════════════════════════════╗${NC}"
        echo -e "${BOLD}${BLUE}║              📜 SCRIPT MANAGER MENU                      ║${NC}"
        echo -e "${BOLD}${BLUE}╚══════════════════════════════════════════════════════════╝${NC}"
        echo ""
    done
}

# Menu per l'installazione
install_menu() {
    echo -e "${BLUE}🔧 Install Scripts${NC}"
    echo -e "${YELLOW}This will install all the tools of the catalogue to your system PATH.${NC}"
    echo ""
    
    read -p "$(echo -e "Do you want ${CYAN}debug output${NC}? [y/N]: ")" debug_choice
    
    if [[ "$debug_choice" =~ ^[Yy]$ ]]; then
        check_root_permissions
        install_scripts "--debug"
    else
        check_root_permissions
        install_scripts
    fi
}

# Menu per la disinstallazione
uninstall_menu() {
    echo -e "${RED}🗑️  Uninstall Scripts${NC}"
    echo -e "${YELLOW}This will remove all installed scripts from your system.${NC}"
    echo ""
    
    read -p "$(echo -e "${RED}Are you sure you want to uninstall all scripts? [y/N]:${NC} ")" confirm
    
    if [[ "$confirm" =~ ^[Yy]$ ]]; then
        read -p "$(echo -e "Do you want ${CYAN}debug output${NC}? [y/N]: ")" debug_choice
        
        if [[ "$debug_choice" =~ ^[Yy]$ ]]; then
            check_root_permissions
            uninstall_scripts "--debug"
        else
            check_root_permissions
            uninstall_scripts
        fi
    else
        echo -e "${GREEN}Operation cancelled.${NC}"
    fi
}

# Menu per listare gli script
list_menu() {
    echo -e "${CYAN}📋 Available Scripts${NC}"
    echo ""
    
    read -p "$(echo -e "Do you want ${CYAN}detailed debug output${NC}? [y/N]: ")" debug_choice
    
    if [[ "$debug_choice" =~ ^[Yy]$ ]]; then
        list_scripts "--debug"
    else
        list_scripts
    fi
}

# Nuovo menu per eseguire script
run_script_menu() {
    echo -e "${GREEN}🚀 Run a Script${NC}"
    echo ""
    
    # Carica i dati degli script
    load_catalog
    
    if [ ${#INCLUDED_FILES[@]} -eq 0 ]; then
        echo -e "${RED}The catalogue lists no tool.${NC}"
        return
    fi
    
    # Crea array di script disponibili con nomi e percorsi
    declare -a script_names
    declare -a script_paths
    
    for script_path in "${INCLUDED_FILES[@]}"; do
        local script_name=$(get_command_name "$script_path")
        local relative_path="${script_path#$SCRIPT_DIR/}"
        
        script_names+=("$script_name")
        script_paths+=("$script_path")
    done
    
    echo -e "${CYAN}Available scripts:${NC}"
    echo ""
    
    for i in "${!script_names[@]}"; do
        local relative_path="${script_paths[i]#$SCRIPT_DIR/}"
        echo -e "  ${YELLOW}$((i+1)).${NC} ${GREEN}${script_names[i]}${NC} ${BLUE}($relative_path)${NC}"
    done
    
    echo ""
    read -p "$(echo -e "${BOLD}Select script to run [1-${#script_names[@]}] or 'q' to quit:${NC} ")" choice
    
    if [[ "$choice" = "q" ]] || [[ "$choice" = "Q" ]]; then
        echo -e "${GREEN}Operation cancelled.${NC}"
        return
    fi
    
    if [[ "$choice" =~ ^[1-9][0-9]*$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#script_names[@]}" ]; then
        local selected_script="${script_paths[$((choice-1))]}"
        local script_name="${script_names[$((choice-1))]}"
        
        echo ""
        echo -e "${GREEN}Running: ${BOLD}$script_name${NC}"
        echo -e "${CYAN}Script path: ${selected_script#$SCRIPT_DIR/}${NC}"
        echo -e "${YELLOW}─────────────────────────────────────────${NC}"
        echo ""
        
        # Chiedi se passare argomenti
        read -p "$(echo -e "Enter arguments for the script (or press Enter for none): ")" args
        
        echo ""
        echo -e "${CYAN}Executing...${NC}"
        echo ""
        
        # Esegui lo script
        if [ -n "$args" ]; then
            bash "$selected_script" $args
        else
            bash "$selected_script"
        fi
        
        local exit_code=$?
        echo ""
        if [ $exit_code -eq 0 ]; then
            echo -e "${GREEN}Script completed successfully! (Exit code: $exit_code)${NC}"
        else
            echo -e "${RED}Script exited with code: $exit_code${NC}"
        fi
    else
        echo -e "${RED}Invalid choice.${NC}"
    fi
}

# Menu per il debug
debug_menu() {
    echo -e "${MAGENTA}🔍 Debug Information${NC}"
    echo ""
    debug_exclusions
}

# Menu per l'aggiornamento
update_menu() {
    echo -e "${BLUE}🔄 Update Scripts${NC}"
    echo -e "${YELLOW}This will pull the latest changes from git and reinstall scripts.${NC}"
    echo ""
    
    read -p "$(echo -e "Do you want to update scripts from git? [y/N]: ")" confirm
    
    if [[ "$confirm" =~ ^[Yy]$ ]]; then
        check_root_permissions
        update_scripts
    else
        echo -e "${GREEN}Operation cancelled.${NC}"
    fi
}

# Funzione per auto-installare il manager script stesso
# The top-level directories of the checkout that contain an installable script.
tool_directories() {
    local script_path relative_path
    for script_path in "${INCLUDED_FILES[@]}"; do
        relative_path="${script_path#$SCRIPT_DIR/}"
        echo "${relative_path%%/*}"
    done | sort -u
}

# What an earlier installation left and this one does not want: top-level entries of
# $SCRIPT_BASE_DIR that hold no tool (the installer used to copy .git, tests, docs, packages),
# and command links into $SCRIPT_BASE_DIR whose script is gone.
remove_stale_installation() {
    local debug_mode="${1:-false}" entry name link
    local wanted; wanted=$(tool_directories)
    while IFS= read -r entry; do
        name=$(basename "$entry")
        if ! grep -qxF "$name" <<<"$wanted"; then
            rm -rf "$entry"
            echo -e "  ${YELLOW}→ Removed from a previous installation:${NC} $name"
        fi
    done < <(find "$SCRIPT_BASE_DIR" -mindepth 1 -maxdepth 1)
    while IFS= read -r link; do
        case "$(readlink "$link")" in
            "$SCRIPT_BASE_DIR"/*)
                if [ ! -e "$link" ]; then
                    rm -f "$link"
                    echo -e "  ${YELLOW}→ Removed command without a script:${NC} $(basename "$link")"
                fi ;;
        esac
    done < <(find "$INSTALL_DIR" -maxdepth 1 -type l)
}

# installed | outdated | missing: a command of the catalogue compared with what is installed
install_state() {
    local script_path="$1" cmd_name="$2"
    local target="$SCRIPT_BASE_DIR/${script_path#$SCRIPT_DIR/}"
    if [ "$(readlink "$INSTALL_DIR/$cmd_name" 2>/dev/null)" != "$target" ] || [ ! -f "$target" ]; then
        echo missing; return
    fi
    # the script and, when it has one, the directory of modules next to it
    local modules="${CATALOG_MODULES[${script_path#$SCRIPT_DIR/}]}"
    if ! cmp -s "$script_path" "$target" ||
       { [ -n "$modules" ] && ! diff -rq "$SCRIPT_DIR/$modules" "$SCRIPT_BASE_DIR/$modules" >/dev/null 2>&1; }; then
        echo outdated; return
    fi
    echo installed
}

install_self() {
    echo -e "${BLUE}🔧 Installing script manager...${NC}"
    
    # Copia questo script nella directory di sistema
    local self_script="$SCRIPT_DIR/manage_scripts.sh"
    local target_script="$INSTALL_DIR/$SCRIPT_NAME"
    
    if [ -f "$self_script" ]; then
        # Crea il symlink per il manager stesso
        ln -sf "$self_script" "$target_script"
        chmod +x "$target_script"
        echo -e "${GREEN}✔ Script manager installed as '${SCRIPT_NAME}'${NC}"
        echo -e "${CYAN}You can now run '${SCRIPT_NAME}' from anywhere to access the menu.${NC}"
    else
        echo -e "${RED}✖ Could not find script file for installation.${NC}"
    fi
}

install_single_script() {
    local script_name="$1"
    local debug_mode="${2:-false}"

    if [ -z "$script_name" ]; then
        echo -e "${RED}✖ No script name provided${NC}"
        return 1
    fi

    echo -e "${BLUE}>>> Installing single script: ${YELLOW}$script_name${NC}"

    load_catalog "$debug_mode"

    if ! find_script_by_name "$script_name"; then
        echo -e "${RED}✖ Script not found: $script_name${NC}"
        echo -e "${YELLOW}Run './manage_scripts.sh list' to see available scripts${NC}"
        return 1
    fi
    local found_script="$FOUND_SCRIPT" found_name="$FOUND_NAME"

    echo -e "${GREEN}✔ Found: ${CYAN}$found_name${NC} ${BLUE}(${found_script#$SCRIPT_DIR/})${NC}"

    # Create directories if needed
    mkdir -p "$SCRIPT_BASE_DIR"

    # Copy the script and its modules, and nothing else of the directory it lives in
    local relative_dir="$(dirname "${found_script#$SCRIPT_DIR/}")"
    copy_tool_files "$found_script" "$SCRIPT_BASE_DIR/$relative_dir" || return 1
    if [ "$debug_mode" = "true" ]; then
        echo -e "  ${CYAN}Copied into: $relative_dir${NC}"
    fi

    # One link for the command and one for each alias
    local target_path="$SCRIPT_BASE_DIR/${found_script#$SCRIPT_DIR/}"
    local name
    for name in "$found_name" $(get_alias_names "$found_script"); do
        if command -v "$name" >/dev/null 2>&1 && [ ! -L "$INSTALL_DIR/$name" ]; then
            echo -e "  ${RED}⚠ Warning: '$name' conflicts with system command. Skipping.${NC}"
        else
            ln -sf "$target_path" "$INSTALL_DIR/$name"
            echo -e "  ${GREEN}✔ Symlink created:${NC} ${YELLOW}$name${NC}"
        fi
    done

    echo -e "\n${GREEN}Installation complete!${NC} ${YELLOW}$script_name${NC} is now available in your PATH."
    echo -e "Run '${BOLD}$found_name --help${NC}' to get started."
}

uninstall_single_script() {
    local script_name="$1"
    local debug_mode="${2:-false}"

    if [ -z "$script_name" ]; then
        echo -e "${RED}✖ No script name provided${NC}"
        return 1
    fi

    echo -e "${BLUE}>>> Uninstalling single script: ${YELLOW}$script_name${NC}"

    load_catalog "$debug_mode"

    if ! find_script_by_name "$script_name"; then
        echo -e "${RED}✖ Script not found: $script_name${NC}"
        return 1
    fi
    local found_script="$FOUND_SCRIPT" found_name="$FOUND_NAME"

    echo -e "${GREEN}✔ Found: ${CYAN}$found_name${NC} ${BLUE}(${found_script#$SCRIPT_DIR/})${NC}"

    # The link of the command and the one of each alias
    local name
    for name in "$found_name" $(get_alias_names "$found_script"); do
        if [ -L "$INSTALL_DIR/$name" ]; then
            rm "$INSTALL_DIR/$name"
            echo -e "  ${RED}✖ Symlink removed:${NC} ${YELLOW}$name${NC}"
        else
            echo -e "  ${YELLOW}→ Symlink not found:${NC} ${YELLOW}$name${NC}"
        fi
    done

    # The installed copy of the script and of its modules
    local relative_path="${found_script#$SCRIPT_DIR/}"
    local modules="${CATALOG_MODULES[$relative_path]}"
    rm -f "$SCRIPT_BASE_DIR/$relative_path"
    [ -n "$modules" ] && rm -rf "${SCRIPT_BASE_DIR:?}/$modules"

    echo -e "\n${GREEN}Uninstallation complete!${NC} ${YELLOW}$script_name${NC} has been removed."
}

install_scripts() {
    local debug_mode="false"
    local package_name=""

    # Parse arguments
    while [ $# -gt 0 ]; do
        case "$1" in
            --debug)
                debug_mode="true"
                shift
                ;;
            *)
                package_name="$1"
                shift
                ;;
        esac
    done

    # If a specific package is requested, install only that
    if [ -n "$package_name" ]; then
        install_single_script "$package_name" "$debug_mode"
        return $?
    fi

    # Otherwise, install all scripts (original behavior)
    if [ "$debug_mode" = "true" ]; then
        echo -e "${BLUE}>>> Installing scripts with debug output${NC}"
    else
        echo -e "${BLUE}>>> Installing the tools of the catalogue into: $SCRIPT_BASE_DIR and $INSTALL_DIR${NC}"
    fi
    
    mkdir -p "$SCRIPT_BASE_DIR"

    # Carica i pattern di esclusione, mappature e trova i file
    load_catalog "$debug_mode"
    
    if [ "$debug_mode" = "true" ]; then
        print_file_summary
    fi
    
    # Each tool gets its script and its modules, and nothing else: tests, docs, built packages
    # and the git history are not an installation. The new copy is made complete in a directory
    # of its own, next to the installed one; only then it takes its place, one top-level
    # directory at a time, so that a file removed upstream does not stay behind. A copy that
    # fails leaves the installation that was there, whole.
    local relative_dir script_path staging
    staging=$(mktemp -d "$SCRIPT_BASE_DIR/.install.XXXXXX") || {
        echo -e "${RED}✖ Could not create a directory in $SCRIPT_BASE_DIR${NC}" >&2
        return 1
    }
    for script_path in "${INCLUDED_FILES[@]}"; do
        relative_dir="$(dirname "${script_path#$SCRIPT_DIR/}")"
        if [ "$debug_mode" = "true" ]; then
            echo -e "${YELLOW}>> Copying: ${script_path#$SCRIPT_DIR/}${NC}"
        fi
        if ! copy_tool_files "$script_path" "$staging/$relative_dir"; then
            rm -rf "$staging"
            echo -e "${RED}✖ Could not copy ${script_path#$SCRIPT_DIR/}: nothing was installed, what was there is untouched${NC}" >&2
            return 1
        fi
    done
    while IFS= read -r relative_dir; do
        rm -rf "${SCRIPT_BASE_DIR:?}/$relative_dir"
        mv "$staging/$relative_dir" "$SCRIPT_BASE_DIR/$relative_dir" || {
            echo -e "${RED}✖ Could not put $relative_dir in place: the new copy is in $staging${NC}" >&2
            return 1
        }
    done < <(tool_directories)
    rmdir "$staging" 2>/dev/null || true
    remove_stale_installation "$debug_mode"
    
    # One link for the command of each tool and one for each of its aliases
    local name target_path
    for script_path in "${INCLUDED_FILES[@]}"; do
        target_path="$SCRIPT_BASE_DIR/${script_path#$SCRIPT_DIR/}"
        for name in $(get_command_name "$script_path") $(get_alias_names "$script_path"); do
            # A command of the system with the same name is left alone
            if command -v "$name" >/dev/null 2>&1 && [ ! -L "$INSTALL_DIR/$name" ]; then
                echo -e "  ${RED}⚠ Warning: '$name' conflicts with system command. Skipping.${NC}"
            else
                ln -sf "$target_path" "$INSTALL_DIR/$name"
                if [ "$debug_mode" = "true" ]; then
                    echo -e "  ${GREEN}✔ Symlink created:${NC} ${YELLOW}$name${NC} -> ${BLUE}${script_path#$SCRIPT_DIR/}${NC}"
                fi
            fi
        done
    done

    # Auto-installa il manager script stesso
    install_self
    
    echo -e "\n${GREEN}Installation complete!${NC} ${#INCLUDED_FILES[@]} scripts are now available in your PATH."
    if [ "$debug_mode" = "false" ]; then
        echo -e "You may need to restart your shell for changes to take effect."
        echo -e "Run '${BOLD}${SCRIPT_NAME}${NC}' to access the interactive menu."
    fi
}

uninstall_scripts() {
    local debug_mode="false"
    local package_name=""

    # Parse arguments
    while [ $# -gt 0 ]; do
        case "$1" in
            --debug)
                debug_mode="true"
                shift
                ;;
            *)
                package_name="$1"
                shift
                ;;
        esac
    done

    # If a specific package is requested, uninstall only that
    if [ -n "$package_name" ]; then
        uninstall_single_script "$package_name" "$debug_mode"
        return $?
    fi

    # Otherwise, uninstall all scripts (original behavior)
    if [ "$debug_mode" = "true" ]; then
        echo -e "${BLUE}>>> Uninstalling scripts with debug output${NC}"
    else
        echo -e "${BLUE}>>> Uninstalling scripts from: $INSTALL_DIR and $SCRIPT_BASE_DIR${NC}"
    fi
    
    # Carica i pattern di esclusione, mappature e trova i file
    load_catalog "$debug_mode"
    
    if [ "$debug_mode" = "true" ]; then
        print_file_summary
    fi
    
    # The link of the command of each tool and the one of each of its aliases
    local script_path name
    for script_path in "${INCLUDED_FILES[@]}"; do
        for name in $(get_command_name "$script_path") $(get_alias_names "$script_path"); do
            if [ -L "$INSTALL_DIR/$name" ]; then
                rm "$INSTALL_DIR/$name"
                if [ "$debug_mode" = "true" ]; then
                    echo -e "  ${RED}✖ Symlink removed:${NC} ${YELLOW}$name${NC}"
                fi
            elif [ "$debug_mode" = "true" ]; then
                echo -e "  ${YELLOW}→ Symlink not found:${NC} ${YELLOW}$name${NC}. Skipping."
            fi
        done
    done

    # Rimuovi il symlink del manager script
    if [ -L "$INSTALL_DIR/$SCRIPT_NAME" ]; then
        rm "$INSTALL_DIR/$SCRIPT_NAME"
        if [ "$debug_mode" = "true" ]; then
            echo -e "  ${RED}✖ Script manager removed:${NC} ${YELLOW}$SCRIPT_NAME${NC}"
        fi
    fi
    
    # Rimuovi la directory base
    if [ -d "$SCRIPT_BASE_DIR" ]; then
        rm -rf "$SCRIPT_BASE_DIR"
        if [ "$debug_mode" = "true" ]; then
            echo -e "  ${RED}✖ Directory removed:${NC} ${YELLOW}$SCRIPT_BASE_DIR${NC}"
        fi
    fi
    
    echo -e "\n${GREEN}Uninstallation complete!${NC}"
}

list_scripts() {
    local debug_mode="false"
    if [ "$1" = "--debug" ]; then
        debug_mode="true"
    fi
    
    # Carica i pattern di esclusione, mappature e trova i file
    load_catalog "$debug_mode"
    
    if [ "$debug_mode" = "true" ]; then
        print_file_summary
    fi
    
    echo -e "${BLUE}>>> Commands of this checkout, and whether they are installed:${NC}"

    if [ ${#INCLUDED_FILES[@]} -eq 0 ]; then
        echo -e "  ${YELLOW}The catalogue lists no tool.${NC}"
        return
    fi

    local n_installed=0 n_outdated=0 n_missing=0 total_commands=0
    local script_path script_name default_name relative_path state mark names
    while IFS= read -r script_path; do
        script_name=$(get_command_name "$script_path")
        relative_path="${script_path#$SCRIPT_DIR/}"
        names="$script_name"
        total_commands=$((total_commands + 1))
        for default_name in $(get_alias_names "$script_path"); do
            names="$names, $default_name"
            total_commands=$((total_commands + 1))
        done
        state=$(install_state "$script_path" "$script_name")
        case "$state" in
            installed) mark="${GREEN}✔ installed${NC}";      n_installed=$((n_installed + 1)) ;;
            outdated)  mark="${YELLOW}↻ differs from here${NC}"; n_outdated=$((n_outdated + 1)) ;;
            *)         mark="${CYAN}· not installed${NC}";   n_missing=$((n_missing + 1)) ;;
        esac
        echo -e "  ${YELLOW}$names${NC} ${BLUE}($relative_path)${NC}  $mark"
    done < <(printf '%s\n' "${INCLUDED_FILES[@]}" | sort)

    echo -e "\n${GREEN}Total:${NC} ${YELLOW}$total_commands commands${NC} (${#INCLUDED_FILES[@]} unique scripts): $n_installed installed, $n_outdated installed but different from this checkout, $n_missing not installed."
    [ "$n_outdated" -gt 0 ] && echo -e "Run '${BOLD}sudo ./manage_scripts.sh install${NC}' to bring the installed ones up to date."
    return 0
}

# Funzione per stampare il riepilogo dei file in modalità debug
print_file_summary() {
    echo -e "\n${CYAN}=== TOOLS OF THE CATALOGUE (${#INCLUDED_FILES[@]}) ===${NC}"
    local file
    for file in "${INCLUDED_FILES[@]}"; do
        echo -e "  ${GREEN}✔${NC} ${file#$SCRIPT_DIR/}"
    done
    echo -e "${CYAN}=====================${NC}\n"
}

# Funzione per debug completo
debug_exclusions() {
    echo -e "${BLUE}>>> Debug: the catalogue as it is read ($CATALOG_FILE)${NC}"
    load_catalog "true"
    echo ""
    echo -e "${CYAN}>>> Scripts with a PKG_NAME header that the catalogue does not list:${NC}"
    local script_path orphans=0
    while IFS= read -r script_path; do
        if [ -z "${CATALOG_COMMAND[${script_path#$SCRIPT_DIR/}]:-}" ]; then
            echo -e "  ${YELLOW}⚠${NC} ${script_path#$SCRIPT_DIR/}"
            orphans=$((orphans + 1))
        fi
    done < <(grep -rlE --include='*.sh' --exclude-dir=.git --exclude-dir=packages '^# PKG_NAME:' "$SCRIPT_DIR" | sort)
    [ "$orphans" -eq 0 ] && echo -e "  ${GREEN}none${NC}"
}

update_scripts() {
    echo -e "${BLUE}>>> Updating scripts...${NC}"

    if [ "$(id -u)" -eq 0 ]; then
        USER_NAME=$(logname)
        echo -e "${YELLOW}>> Running git pull as user: ${USER_NAME}...${NC}"
        sudo -u "$USER_NAME" git -C "$SCRIPT_DIR" pull
        PULL_RESULT=$?
    else
        echo -e "${YELLOW}>> Running git pull as your user...${NC}"
        git -C "$SCRIPT_DIR" pull
        PULL_RESULT=$?
    fi

    if [ $PULL_RESULT -eq 0 ]; then
        echo -e "${GREEN}✔ Git pull successful!${NC}"
        echo -e "${YELLOW}>> Re-running installation to update scripts...${NC}"
        install_scripts
    else
        echo -e "${RED}✖ Git pull failed. Please check your network connection or repository status.${NC}"
        exit 1
    fi
}

# Funzione per pubblicare uno script specifico per nome
publish_specific_script() {
    local script_name="$1"

    if [ -z "$script_name" ]; then
        echo -e "${RED}✖ No script name provided${NC}"
        return 1
    fi

    # Two separate steps: the build, which knows nothing of the repository, and the
    # deployment of exactly the file the build produced.
    local deb_file
    if ! deb_file=$(build_specific_script "$script_name"); then
        echo -e "${RED}✖ Nothing published: the build of '$script_name' failed${NC}"
        echo -e "${YELLOW}Run './manage_scripts.sh list' to see the tools of the catalogue${NC}"
        return 1
    fi
    echo -e "${GREEN}✔ Package built: ${BOLD}$deb_file${NC}"
    echo ""

    deploy_packages_to_remote "$deb_file"
}

# Builds the package of one tool, and does nothing else with it.
# stdout: one line, the path of the .deb (in packages/, or in $BASHCOLLECTION_PACKAGES_DIR).
# stderr: everything a person wants to read. Exit status: 0 only if that file is there.
# The CI and "publish" both take the path from here.
build_specific_script() {
    local script_name="$1"

    if [ -z "$script_name" ]; then
        echo -e "${RED}✖ No script name provided${NC}" >&2
        echo "Usage: $0 build <pkg-name>" >&2
        return 1
    fi

    load_catalog

    if ! find_script_by_name "$script_name"; then
        echo -e "${RED}✖ Script not found: $script_name${NC}" >&2
        return 1
    fi
    local found_script="$FOUND_SCRIPT" found_name="$FOUND_NAME"

    local build_dir out_dir built_deb
    build_dir=$(mktemp -d) || return 1
    out_dir="${BASHCOLLECTION_PACKAGES_DIR:-$SCRIPT_DIR/packages}"

    if ! build_script_package "$found_script" "$found_name" "$build_dir" >&2; then
        echo -e "${RED}✖ Package build failed${NC}" >&2
        rm -rf "$build_dir"
        return 1
    fi
    built_deb=$(find "$build_dir" -name "*.deb" -print -quit)
    if [ -z "$built_deb" ] || ! mkdir -p "$out_dir" || ! cp "$built_deb" "$out_dir/"; then
        echo -e "${RED}✖ No .deb file produced in $out_dir${NC}" >&2
        rm -rf "$build_dir"
        return 1
    fi
    rm -rf "$build_dir"
    echo -e "${GREEN}✔ Built${NC}" >&2
    echo "$out_dir/$(basename "$built_deb")"
}

# Menu per la pubblicazione nel repository
publish_menu() {
    local target_script="$1"

    echo -e "${MAGENTA}📦 Build & Publish to Repository${NC}"
    echo -e "${YELLOW}This will build .deb packages and publish them to your Ubuntu repository.${NC}"
    echo ""

    # "publish NAME" builds that package and deploys it; without a name, the packages are
    # built and staged in packages/, and a menu asks whether to deploy them.

    # If a target script is specified, publish it directly
    if [ -n "$target_script" ]; then
        publish_specific_script "$target_script"
        return $?
    fi

    # Otherwise, show interactive menu
    echo -e "${CYAN}Select publish mode:${NC}"
    echo "  1) Publish all scripts"
    echo "  2) Select specific scripts to publish"
    echo "  3) Cancel"
    echo ""

    read -p "$(echo -e "${BOLD}Enter your choice [1-3]:${NC} ")" choice

    case "$choice" in
        1)
            publish_all_scripts
            return $?
            ;;
        2)
            publish_selected_scripts
            return $?
            ;;
        3)
            echo -e "${GREEN}Operation cancelled.${NC}"
            ;;
        *)
            echo -e "${RED}Invalid choice.${NC}"
            ;;
    esac
}

# Funzione per pubblicare tutti gli script
publish_all_scripts() {
    echo -e "${CYAN}Building and publishing all scripts...${NC}"
    echo ""

    # Carica gli script disponibili
    load_catalog

    if [ ${#INCLUDED_FILES[@]} -eq 0 ]; then
        echo -e "${RED}The catalogue lists no tool.${NC}"
        return 1
    fi

    # Crea directory temporanea per i pacchetti
    PACKAGE_BUILD_DIR=$(mktemp -d)
    echo -e "${YELLOW}Build directory: $PACKAGE_BUILD_DIR${NC}"

    local success_count=0
    local fail_count=0

    for script_path in "${INCLUDED_FILES[@]}"; do
        local script_name=$(get_command_name "$script_path")
        local relative_path="${script_path#$SCRIPT_DIR/}"

        echo -e "${CYAN}Building package for: ${YELLOW}$script_name${NC} ${BLUE}($relative_path)${NC}"

        if build_script_package "$script_path" "$script_name" "$PACKAGE_BUILD_DIR"; then
            success_count=$((success_count + 1))
        else
            fail_count=$((fail_count + 1))
        fi
        echo ""
    done

    echo -e "${GREEN}✔ Built $success_count package(s)${NC}"
    if [ $fail_count -gt 0 ]; then
        echo -e "${RED}✖ Failed: $fail_count package(s)${NC}"
    fi

    # A build that failed, a copy to the staging area that failed, a deployment that failed:
    # each of them is the answer of this command, not the "rm" that follows
    local publish_status=0
    [ $fail_count -eq 0 ] || publish_status=1

    # Pubblica nel repository
    if [ $success_count -gt 0 ]; then
        publish_to_repository "$PACKAGE_BUILD_DIR" || publish_status=1
    fi

    # Cleanup
    rm -rf "$PACKAGE_BUILD_DIR"
    return $publish_status
}

# Funzione per pubblicare script selezionati
publish_selected_scripts() {
    echo -e "${CYAN}Select scripts to publish:${NC}"
    echo ""

    # Carica gli script disponibili
    load_catalog

    if [ ${#INCLUDED_FILES[@]} -eq 0 ]; then
        echo -e "${RED}The catalogue lists no tool.${NC}"
        return 1
    fi

    # Mostra lista script
    declare -a script_names
    declare -a script_paths

    for script_path in "${INCLUDED_FILES[@]}"; do
        local script_name=$(get_command_name "$script_path")
        local relative_path="${script_path#$SCRIPT_DIR/}"

        script_names+=("$script_name")
        script_paths+=("$script_path")
    done

    for i in "${!script_names[@]}"; do
        local relative_path="${script_paths[i]#$SCRIPT_DIR/}"
        echo -e "  ${YELLOW}$((i+1)).${NC} ${GREEN}${script_names[i]}${NC} ${BLUE}($relative_path)${NC}"
    done

    echo ""
    read -p "$(echo -e "${BOLD}Enter script numbers separated by spaces (e.g., 1 3 5):${NC} ")" selection

    if [ -z "$selection" ]; then
        echo -e "${YELLOW}No scripts selected.${NC}"
        return
    fi

    # Crea directory temporanea per i pacchetti
    PACKAGE_BUILD_DIR=$(mktemp -d)
    echo -e "${YELLOW}Build directory: $PACKAGE_BUILD_DIR${NC}"
    echo ""

    local success_count=0
    local fail_count=0

    for num in $selection; do
        if [[ "$num" =~ ^[0-9]+$ ]] && [ "$num" -ge 1 ] && [ "$num" -le "${#script_names[@]}" ]; then
            local idx=$((num-1))
            local script_path="${script_paths[idx]}"
            local script_name="${script_names[idx]}"
            local relative_path="${script_path#$SCRIPT_DIR/}"

            echo -e "${CYAN}Building package for: ${YELLOW}$script_name${NC} ${BLUE}($relative_path)${NC}"

            if build_script_package "$script_path" "$script_name" "$PACKAGE_BUILD_DIR"; then
                success_count=$((success_count + 1))
            else
                fail_count=$((fail_count + 1))
            fi
            echo ""
        else
            echo -e "${RED}Invalid selection: $num${NC}"
            fail_count=$((fail_count + 1))
        fi
    done

    echo -e "${GREEN}✔ Built $success_count package(s)${NC}"
    if [ $fail_count -gt 0 ]; then
        echo -e "${RED}✖ Failed: $fail_count package(s)${NC}"
    fi

    # A build that failed, a copy to the staging area that failed, a deployment that failed:
    # each of them is the answer of this command, not the "rm" that follows
    local publish_status=0
    [ $fail_count -eq 0 ] || publish_status=1

    # Pubblica nel repository
    if [ $success_count -gt 0 ]; then
        publish_to_repository "$PACKAGE_BUILD_DIR" || publish_status=1
    fi

    # Cleanup
    rm -rf "$PACKAGE_BUILD_DIR"
    return $publish_status
}

# Parse package metadata from script comments
# Usage: parse_package_metadata <script_path>
# Returns: Associative array with metadata fields
parse_package_metadata() {
    local script_path="$1"

    # Initialize metadata with defaults
    declare -gA PKG_META=(
        [NAME]=""
        [VERSION]=""
        [SECTION]="utils"
        [PRIORITY]="optional"
        [ARCHITECTURE]="all"
        [DEPENDS]="bash (>= 4.0)"
        [RECOMMENDS]=""
        [SUGGESTS]=""
        [MAINTAINER]="BashCollection <manzolo@libero.it>"
        [DESCRIPTION]=""
        [LONG_DESCRIPTION]=""
        [HOMEPAGE]="https://github.com/manzolo/BashCollection"
    )

    if [ ! -f "$script_path" ]; then
        return 1
    fi

    # Parse metadata from script comments
    local in_long_desc=false
    local long_desc=""

    while IFS= read -r line; do
        # Stop at first non-comment line (after shebang)
        if [[ ! "$line" =~ ^#.*$ ]] && [[ "$line" =~ [^[:space:]] ]]; then
            break
        fi

        # Parse PKG_* fields
        if [[ "$line" =~ ^#[[:space:]]*PKG_([A-Z_]+):[[:space:]]*(.+)$ ]]; then
            local key="${BASH_REMATCH[1]}"
            local value="${BASH_REMATCH[2]}"

            case "$key" in
                LONG_DESCRIPTION)
                    in_long_desc=true
                    long_desc="$value"
                    ;;
                *)
                    PKG_META[$key]="$value"
                    in_long_desc=false
                    ;;
            esac
        # Handle multi-line LONG_DESCRIPTION
        elif $in_long_desc && [[ "$line" =~ ^#[[:space:]]+(.+)$ ]]; then
            long_desc="${long_desc}"$'\n'"${BASH_REMATCH[1]}"
        else
            in_long_desc=false
        fi
    done < "$script_path"

    # Store multi-line description
    if [ -n "$long_desc" ]; then
        PKG_META[LONG_DESCRIPTION]="$long_desc"
    fi

    return 0
}

# Funzione per costruire un pacchetto .deb per uno script
build_script_package() {
    local script_path="$1"
    local script_name="$2"
    local build_dir="$3"

    # Parse metadata from script
    parse_package_metadata "$script_path"

    # Use metadata or defaults
    local package_name="${PKG_META[NAME]}"
    if [ -z "$package_name" ]; then
        package_name=$(echo "$script_name" | tr '_' '-')
    fi

    # === CHIEDE LA VERSIONE SE NON SPECIFICATA NEI METADATI ===
    local version="${PKG_META[VERSION]}"
    if [ -z "$version" ]; then
        while [ -z "$version" ]; do
            read -p "$(echo -e "${BOLD}Version for $package_name [default: 1.0.0]: ${NC}")" input_version
            version="${input_version:-1.0.0}"
            # Validazione minima (almeno x.y.z o x.y)
            if ! [[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?(-[a-zA-Z0-9]+)?$ ]]; then
                echo -e "${RED}Formato non valido! Esempi: 1.0.0, 2.1, 1.5.3-beta${NC}"
                version=""
            fi
        done
    else
        echo -e " ${CYAN}Using version from metadata: ${YELLOW}$version${NC}"
    fi
    local pkg_dir="$build_dir/${package_name}_${version}"
    local deb_file="${package_name}_${version}_all.deb"

    # Evita sovrascritture accidentali
    if [ -f "$build_dir/$deb_file" ]; then
        echo -e "${YELLOW}Avviso: $deb_file esiste già. Sovrascrivo...${NC}"
        rm -f "$build_dir/$deb_file"
    fi

    # === Crea struttura ===
    mkdir -p "$pkg_dir/DEBIAN"
    mkdir -p "$pkg_dir/usr/local/bin"
    mkdir -p "$pkg_dir/usr/share/$package_name"
    mkdir -p "$pkg_dir/usr/share/doc/$package_name"

    # === Payload: the entry point and its modules, as the catalogue gives them ===
    echo -e " ${BLUE}Payload: ${script_path#$SCRIPT_DIR/}${CATALOG_MODULES[${script_path#$SCRIPT_DIR/}]:+ + ${CATALOG_MODULES[${script_path#$SCRIPT_DIR/}]}/} → /usr/share/$package_name/${NC}"
    if ! copy_tool_files "$script_path" "$pkg_dir/usr/share/$package_name"; then
        echo -e " ${RED}Could not copy the files of $package_name${NC}"
        return 1
    fi
    find "$pkg_dir/usr/share/$package_name" -name '__pycache__' -prune -exec rm -rf {} +

    # === One wrapper for the command and one for each alias of the catalogue ===
    local wrapper_name
    for wrapper_name in "$script_name" $(get_alias_names "$script_path"); do
        cat > "$pkg_dir/usr/local/bin/$wrapper_name" << EOF
#!/bin/bash
# BashCollection wrapper - v$version
exec /usr/share/$package_name/$(basename "$script_path") "\$@"
EOF
        chmod 755 "$pkg_dir/usr/local/bin/$wrapper_name"
    done

    # === Control file with metadata ===
    local description="${PKG_META[DESCRIPTION]}"
    if [ -z "$description" ]; then
        description="$package_name - BashCollection utility"
    fi

    local long_description="${PKG_META[LONG_DESCRIPTION]}"
    if [ -z "$long_description" ]; then
        long_description="Part of the BashCollection suite."$'\n'"This package includes all libraries and functions."
    fi

    cat > "$pkg_dir/DEBIAN/control" << EOF
Package: $package_name
Version: $version
Section: ${PKG_META[SECTION]}
Priority: ${PKG_META[PRIORITY]}
Architecture: ${PKG_META[ARCHITECTURE]}
Depends: ${PKG_META[DEPENDS]}
EOF

    # Add optional fields if present
    if [ -n "${PKG_META[RECOMMENDS]}" ]; then
        echo "Recommends: ${PKG_META[RECOMMENDS]}" >> "$pkg_dir/DEBIAN/control"
    fi
    if [ -n "${PKG_META[SUGGESTS]}" ]; then
        echo "Suggests: ${PKG_META[SUGGESTS]}" >> "$pkg_dir/DEBIAN/control"
    fi

    # Write maintainer
    echo "Maintainer: ${PKG_META[MAINTAINER]}" >> "$pkg_dir/DEBIAN/control"

    # Write description (short + long)
    echo "Description: $description" >> "$pkg_dir/DEBIAN/control"

    # Write long description (ensuring each line starts with a space)
    if [ -n "$long_description" ]; then
        # Use printf to avoid echo -e issues, and ensure lines start with space
        printf "%s\n" "$long_description" | while IFS= read -r line; do
            # Each line must start with a space for Debian control format
            if [ -z "$line" ]; then
                echo " ." >> "$pkg_dir/DEBIAN/control"
            else
                echo " $line" >> "$pkg_dir/DEBIAN/control"
            fi
        done
    fi

    # Write homepage
    echo "Homepage: ${PKG_META[HOMEPAGE]}" >> "$pkg_dir/DEBIAN/control"

    # === Copyright & changelog ===
    # The text comes from LICENSE: MIT wants the notice in every copy, so without it no package.
    # "Expat" is the name Debian gives to this text.
    if ! grep -q '^Copyright (c) ' "$SCRIPT_DIR/LICENSE" 2>/dev/null; then
        echo -e " ${RED}Error: $SCRIPT_DIR/LICENSE is missing or has no copyright line${NC}"
        rm -rf "$pkg_dir"
        return 1
    fi
    {
        cat << EOF
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: $package_name
Source: https://github.com/manzolo/BashCollection

Files: *
Copyright: $(sed -n 's/^Copyright (c) //p' "$SCRIPT_DIR/LICENSE")
License: Expat
EOF
        sed -n '/^Permission is hereby/,$p' "$SCRIPT_DIR/LICENSE" | sed 's/^$/./; s/^/ /'
    } > "$pkg_dir/usr/share/doc/$package_name/copyright"

    cat > "$pkg_dir/usr/share/doc/$package_name/changelog" << EOF
$package_name ($version) noble; urgency=medium
  * Build automatico da BashCollection
  * Versione richiesta dall'utente
 -- BashCollection <manzolo@libero.it>  $(date -R)
EOF
    gzip -9 "$pkg_dir/usr/share/doc/$package_name/changelog"

    # === Build finale ===
    echo -e " ${CYAN}Building package with dpkg-deb...${NC}"
    # The status tested is dpkg-deb's own: through a pipe it would be the one of the last command
    local dpkg_log
    dpkg_log=$(mktemp)
    if dpkg-deb --build --root-owner-group "$pkg_dir" "$build_dir/$deb_file" >"$dpkg_log" 2>&1; then
        cat "$dpkg_log"; rm -f "$dpkg_log"
        echo -e " ${GREEN}Pacchetto creato: $deb_file${NC}"
        rm -rf "$pkg_dir"
        return 0
    else
        echo -e " ${RED}Errore durante dpkg-deb:${NC}"
        cat "$dpkg_log"; rm -f "$dpkg_log"
        echo -e " ${YELLOW}Control file contents:${NC}"
        cat "$pkg_dir/DEBIAN/control" 2>/dev/null || echo "Control file not found"
        rm -f "$build_dir/$deb_file"
        return 1
    fi
}

# Function to run SSH commands with the original user's credentials
run_ssh_as_user() {
    if [ -n "${SUDO_USER:-}" ]; then
        # Running under sudo, use the original user's SSH credentials
        sudo -u "$SUDO_USER" "$@"
    else
        # Not running under sudo, execute normally
        "$@"
    fi
}

# Function to deploy packages to remote repository
# Uploads the given .deb files to the remote repository and rebuilds its index.
# Returns 0 only if every file was uploaded and the import succeeded.
deploy_packages_to_remote() {
    local deb_files=("$@")

    if [ ${#deb_files[@]} -eq 0 ]; then
        echo -e "${RED}No packages specified for deployment${NC}"
        return 1
    fi

    # Load deploy configuration
    local REMOTE_SERVER="${REMOTE_SERVER:-root@home-server.lan}"
    local REMOTE_REPO_PATH="${REMOTE_REPO_PATH:-/root/ubuntu-repo}"
    local REMOTE_PACKAGES_DIR=""

    # Load custom config if exists
    if [ -f "$SCRIPT_DIR/.deploy-config" ]; then
        source "$SCRIPT_DIR/.deploy-config"
    fi
    REMOTE_PACKAGES_DIR="${REMOTE_PACKAGES_DIR:-$REMOTE_REPO_PATH/packages}"

    echo -e "${CYAN}Deploying to remote repository...${NC}"
    echo -e "${CYAN}Server: ${YELLOW}$REMOTE_SERVER${NC}"
    [ -n "${SUDO_USER:-}" ] && echo -e "${CYAN}Using SSH keys from user: ${YELLOW}$SUDO_USER${NC}"
    echo ""

    # Test connection
    if ! run_ssh_as_user ssh -o ConnectTimeout=5 -o BatchMode=yes "$REMOTE_SERVER" "echo 'Connected'" &>/dev/null; then
        echo -e "${RED}✖ Cannot connect to $REMOTE_SERVER${NC}"
        echo -e "${YELLOW}Make sure SSH key authentication is set up${NC}"
        if [ -n "${SUDO_USER:-}" ]; then
            echo -e "${YELLOW}Trying to connect as user: $SUDO_USER${NC}"
        fi
        return 1
    fi

    echo -e "${GREEN}✔ Connection successful${NC}"
    echo ""

    local deployed=0 failed=0 deb_file import_output
    for deb_file in "${deb_files[@]}"; do
        echo -e "${BLUE}Deploying: ${YELLOW}$(basename "$deb_file")${NC}"

        if [ ! -f "$deb_file" ]; then
            echo -e "${RED}  ✖ Package file not found: $deb_file${NC}"
            failed=$((failed + 1))
            continue
        fi

        # Copy to remote (using original user's SSH keys)
        if run_ssh_as_user scp "$deb_file" "$REMOTE_SERVER:$REMOTE_PACKAGES_DIR/" &>/dev/null; then
            echo -e "${GREEN}  ✔ Uploaded to remote server${NC}"
            deployed=$((deployed + 1))
        else
            echo -e "${RED}  ✖ Upload failed${NC}"
            failed=$((failed + 1))
        fi
    done

    echo ""

    # Import packages on remote (using original user's SSH keys)
    if [ "$deployed" -gt 0 ]; then
        echo -e "${CYAN}Importing packages on remote repository...${NC}"
        if import_output=$(run_ssh_as_user ssh "$REMOTE_SERVER" "cd '$REMOTE_REPO_PATH' && ./repo.sh import" 2>&1); then
            echo -e "${GREEN}✔ Repository index updated${NC}"
        else
            echo -e "${RED}✖ The import on $REMOTE_SERVER failed: the uploaded packages are not in the index${NC}"
            echo "$import_output"
            failed=$((failed + 1))
        fi
    fi

    echo ""
    echo -e "${GREEN}✔ Uploaded $deployed package(s)${NC}"
    if [ "$failed" -gt 0 ]; then
        echo -e "${RED}✖ Failed steps: $failed${NC}"
        return 1
    fi
    return 0
}

# Function to unpublish packages from remote repository
unpublish_packages_from_remote() {
    local packages=("$@")

    # Load deploy configuration
    local REMOTE_SERVER="${REMOTE_SERVER:-root@home-server.lan}"
    local REMOTE_REPO_PATH="${REMOTE_REPO_PATH:-/root/ubuntu-repo}"

    # Load custom config if exists
    if [ -f "$SCRIPT_DIR/.deploy-config" ]; then
        source "$SCRIPT_DIR/.deploy-config"
    fi

    echo -e "${CYAN}Unpublishing from remote repository...${NC}"
    echo -e "${CYAN}Server: ${YELLOW}$REMOTE_SERVER${NC}"
    [ -n "${SUDO_USER:-}" ] && echo -e "${CYAN}Using SSH keys from user: ${YELLOW}$SUDO_USER${NC}"
    echo ""

    # Test connection (using original user's SSH keys)
    if ! run_ssh_as_user ssh -o ConnectTimeout=5 -o BatchMode=yes "$REMOTE_SERVER" "echo 'Connected'" &>/dev/null; then
        echo -e "${RED}✖ Cannot connect to $REMOTE_SERVER${NC}"
        return 1
    fi

    echo -e "${GREEN}✔ Connection successful${NC}"
    echo ""

    # Remove each package (using original user's SSH keys)
    local removed=0
    local failed=0

    for pkg in "${packages[@]}"; do
        echo -e "${BLUE}Removing: ${YELLOW}$pkg${NC}"

        # The name goes into a command line on the server: only what a package can be called
        if [[ ! "$pkg" =~ ^[a-z0-9][a-z0-9.+-]*$ ]]; then
            echo -e "${RED}  ✖ Not a package name: nothing was asked to the server${NC}"
            failed=$((failed + 1))
            continue
        fi

        # Out of the index, and its files out of the directory the server imports from: every
        # publish ends with an import of that whole directory, and a file left there would put
        # the package back. A package name has no "_", so NAME_*.deb is this package only.
        local remove_output
        if remove_output=$(run_ssh_as_user ssh "$REMOTE_SERVER" "cd '$REMOTE_REPO_PATH' && ./repo.sh remove '$pkg' && rm -f -- packages/'$pkg'_*.deb" 2>&1); then
            echo -e "${GREEN}  ✔ Removed from repository${NC}"
            removed=$((removed + 1))
        else
            echo -e "${RED}  ✖ Not removed (the package may not exist). The server said:${NC}"
            echo "$remove_output" | sed 's/^/    /'
            failed=$((failed + 1))
        fi
    done

    echo ""
    echo -e "${GREEN}✔ Removed $removed package(s)${NC}"
    if [ $failed -gt 0 ]; then
        echo -e "${RED}✖ Failed: $failed package(s)${NC}"
        return 1
    fi

    return 0
}

# Funzione per pubblicare nel repository
publish_to_repository() {
    local package_dir="$1"

    echo -e "${CYAN}Publishing packages to repository...${NC}"
    echo ""

    # Conta pacchetti .deb
    local deb_count=$(find "$package_dir" -name "*.deb" | wc -l)

    if [ $deb_count -eq 0 ]; then
        echo -e "${YELLOW}No packages to publish.${NC}"
        return
    fi

    echo -e "${YELLOW}Found $deb_count package(s) to publish${NC}"
    echo ""

    # Always copy packages to local staging area
    local local_packages_dir="${BASHCOLLECTION_PACKAGES_DIR:-$SCRIPT_DIR/packages}"
    mkdir -p "$local_packages_dir"
    echo -e "${CYAN}Copying packages to staging area: ${BOLD}$local_packages_dir${NC}"

    # The staged copies of the packages just built: these files, not whatever else
    # the staging area holds under the same name. A copy that fails stops everything:
    # the file of that name in the staging area would be an older build.
    local packages=() deb_file
    while IFS= read -r deb_file; do
        if ! cp -v "$deb_file" "$local_packages_dir/"; then
            echo -e "${RED}✖ Could not copy $(basename "$deb_file") to $local_packages_dir: nothing was published${NC}" >&2
            return 1
        fi
        packages+=("$local_packages_dir/$(basename "$deb_file")")
    done < <(find "$package_dir" -name "*.deb" | sort)
    echo ""

    echo -e "${GREEN}✔ Package build complete!${NC}"
    echo -e "${CYAN}Packages available at: ${BOLD}$local_packages_dir${NC}"

    # Show list of built packages
    echo ""
    echo -e "${CYAN}Built packages:${NC}"
    find "$local_packages_dir" -name "*.deb" -type f -printf "  • %f (%s bytes)\n" 2>/dev/null | sort
    echo ""

    # Check if auto-deploy is requested (non-interactive mode)
    local auto_deploy="${AUTO_DEPLOY:-false}"

    if [ "$auto_deploy" = "true" ]; then
        # Non-interactive mode - automatically deploy
        echo -e "${CYAN}Auto-deploying to remote repository...${NC}"
        echo ""
        deploy_packages_to_remote "${packages[@]}"
        return $?
    else
        # Interactive deployment menu
        local deploy_status=0
        while true; do
            choice=$(whiptail --title "📦 Package Deployment" \
                --menu "Package(s) built successfully!\n\nChoose an action:" \
                18 70 4 \
                "1" "🚀 Deploy to remote repository" \
                "2" "💾 Keep local only (done)" \
                "3" "🗑️  Unpublish from remote" \
                "4" "❌ Exit" \
                3>&1 1>&2 2>&3) || choice=2

            case "$choice" in
                1)
                    # Deploy to remote
                    clear
                    deploy_status=0
                    deploy_packages_to_remote "${packages[@]}" || deploy_status=1
                    echo ""
                    read -p "Press Enter to continue..."
                    ;;
                2)
                    # Keep local only
                    echo -e "${GREEN}Packages are available at: $local_packages_dir${NC}"
                    break
                    ;;
                3)
                    # Unpublish menu
                    unpublish_menu
                    ;;
                4)
                    break
                    ;;
            esac
        done
        return $deploy_status
    fi
}

# Menu to unpublish packages
unpublish_menu() {
    local packages=("$@")

    # Load deploy configuration
    local REMOTE_SERVER="${REMOTE_SERVER:-root@home-server.lan}"
    local REMOTE_REPO_PATH="${REMOTE_REPO_PATH:-/root/ubuntu-repo}"

    # Load custom config if exists
    if [ -f "$SCRIPT_DIR/.deploy-config" ]; then
        source "$SCRIPT_DIR/.deploy-config"
    fi

    # If specific packages provided, unpublish them directly (non-interactive)
    if [ ${#packages[@]} -gt 0 ]; then
        echo -e "${CYAN}Unpublishing package(s): ${YELLOW}${packages[*]}${NC}"
        echo ""
        unpublish_packages_from_remote "${packages[@]}"
        return $?
    fi

    # Interactive mode - show checklist
    # Test connection (using original user's SSH keys)
    if ! run_ssh_as_user ssh -o ConnectTimeout=5 -o BatchMode=yes "$REMOTE_SERVER" "echo 'Connected'" &>/dev/null; then
        whiptail --title "Connection Error" \
            --msgbox "Cannot connect to $REMOTE_SERVER\n\nMake sure SSH key authentication is set up." \
            10 60
        return 1
    fi

    # Get list of packages from remote repository (using original user's SSH keys)
    local package_list
    package_list=$(run_ssh_as_user ssh "$REMOTE_SERVER" "cd '$REMOTE_REPO_PATH' && ./repo.sh list" 2>/dev/null)

    if [ -z "$package_list" ]; then
        whiptail --title "No Packages" \
            --msgbox "No packages found in remote repository or repository is not accessible." \
            10 60
        return 1
    fi

    # Build menu from package list
    local menu_items=()
    while IFS= read -r pkg; do
        # Extract package name (remove version and architecture)
        local pkg_name=$(echo "$pkg" | cut -d'_' -f1)
        [ -n "$pkg_name" ] && menu_items+=("$pkg_name" "$pkg" "OFF")
    done <<< "$package_list"

    if [ ${#menu_items[@]} -eq 0 ]; then
        whiptail --title "No Packages" \
            --msgbox "No packages available to unpublish." \
            10 60
        return 1
    fi

    # Show checklist for package selection
    local selected
    selected=$(whiptail --title "🗑️  Unpublish Packages" \
        --checklist "Select packages to remove from remote repository:\n\nServer: $REMOTE_SERVER" \
        20 70 12 \
        "${menu_items[@]}" \
        3>&1 1>&2 2>&3) || return 0

    if [ -z "$selected" ]; then
        return 0
    fi

    # Remove quotes and convert to array
    selected=$(echo "$selected" | tr -d '"')
    local packages_to_remove=($selected)

    # Confirm removal
    if ! whiptail --title "Confirm Removal" \
        --yesno "Remove ${#packages_to_remove[@]} package(s) from remote repository?\n\n$(printf '%s\n' "${packages_to_remove[@]}")\n\nThis will update the repository index." \
        15 70; then
        return 0
    fi

    # Unpublish packages
    clear
    unpublish_packages_from_remote "${packages_to_remove[@]}"
    echo ""
    read -p "Press Enter to continue..."
}

# Funzione principale per gestire gli argomenti
main() {
    case "$1" in
        install)
            check_root_permissions
            install_scripts "$2"
            ;;
        uninstall)
            check_root_permissions
            uninstall_scripts "$2"
            ;;
        list)
            list_scripts "$2"
            ;;
        run)
            if [ -n "$2" ]; then
                # Modalità diretta: esegui lo script specificato
                run_script_direct "$2" "${@:3}"
            else
                # Modalità interattiva: mostra menu di selezione
                run_script_menu
            fi
            ;;
        debug)
            debug_exclusions
            ;;
        publish)
            publish_menu "$2"
            ;;
        build)
            build_specific_script "$2"
            ;;
        unpublish)
            shift  # Remove 'unpublish' from arguments
            unpublish_menu "$@"  # Pass all remaining arguments as package names
            ;;
        update)
            check_root_permissions
            update_scripts
            ;;
        menu|"")
            # Modalità menu interattivo (default)
            show_interactive_menu
            ;;
        *)
            show_help
            exit 1
            ;;
    esac
}

# Funzione per eseguire direttamente uno script by name
run_script_direct() {
    local target_name="$1"
    shift
    local args="$@"
    
    # Carica i dati degli script
    load_catalog
    
    if [ ${#INCLUDED_FILES[@]} -eq 0 ]; then
        echo -e "${RED}The catalogue lists no tool.${NC}"
        return 1
    fi
    
    find_script_by_name "$target_name"
    local found_script="$FOUND_SCRIPT"
    
    if [ -n "$found_script" ]; then
        echo -e "${GREEN}Running: ${BOLD}$target_name${NC}"
        echo -e "${CYAN}Script path: ${found_script#$SCRIPT_DIR/}${NC}"
        echo ""
        
        # Esegui lo script
        if [ -n "$args" ]; then
            bash "$found_script" $args
        else
            bash "$found_script"
        fi
        
        local exit_code=$?
        if [ $exit_code -eq 0 ]; then
            echo -e "${GREEN}Script completed successfully! (Exit code: $exit_code)${NC}"
        else
            echo -e "${RED}Script exited with code: $exit_code${NC}"
        fi
        return $exit_code
    else
        echo -e "${RED}Script '$target_name' not found.${NC}"
        echo ""
        echo -e "${CYAN}Available scripts:${NC}"
        for script_path in "${INCLUDED_FILES[@]}"; do
            local script_name=$(get_command_name "$script_path")
            local relative_path="${script_path#$SCRIPT_DIR/}"
            echo -e "  ${GREEN}•${NC} ${YELLOW}$script_name${NC} ${BLUE}($relative_path)${NC}"
        done
        return 1
    fi
}

# Funzione per mostrare l'help
show_help() {
    echo -e "${BOLD}${BLUE}📜 Script Manager Help${NC}"
    echo ""
    echo "Usage: $SCRIPT_NAME [COMMAND] [OPTIONS] [ARGUMENTS]"
    echo ""
    echo -e "${CYAN}COMMANDS:${NC}"
    echo "  menu                 Show interactive menu (default if no command given)"
    echo "  install [SCRIPT]     Install scripts to system PATH"
    echo "                       - Without SCRIPT: installs all scripts"
    echo "                       - With SCRIPT: installs only that specific script"
    echo "  uninstall [SCRIPT]   Remove installed scripts"
    echo "                       - Without SCRIPT: removes all scripts"
    echo "                       - With SCRIPT: removes only that specific script"
    echo "  list                 Show the scripts of this checkout and which are installed"
    echo "  run [SCRIPT]         Run a specific script or show selection menu"
    echo "  build SCRIPT         Build the .deb of one script into packages/ and print its path"
    echo "  publish [SCRIPT]     Build .deb packages and deploy to remote repository"
    echo "                       - Without SCRIPT: shows interactive menu"
    echo "                       - With SCRIPT: builds and auto-deploys to remote"
    echo "  unpublish [PACKAGE]  Remove packages from remote repository"
    echo "                       - Without PACKAGE: shows interactive checklist"
    echo "                       - With PACKAGE: auto-removes specified package(s)"
    echo "  debug                Show detailed debug information"
    echo "  update               Update scripts from git and reinstall"
    echo "  help                 Show this help message"
    echo ""
    echo -e "${CYAN}OPTIONS:${NC}"
    echo "  --debug              Show detailed output for install/uninstall/list commands"
    echo ""
    echo -e "${CYAN}EXAMPLES:${NC}"
    echo "  $SCRIPT_NAME                       # Show interactive menu"
    echo "  $SCRIPT_NAME menu                  # Show interactive menu"
    echo "  $SCRIPT_NAME install               # Install all scripts"
    echo "  $SCRIPT_NAME install mchroot       # Install only mchroot"
    echo "  $SCRIPT_NAME install mchroot --debug  # Install mchroot with debug output"
    echo "  $SCRIPT_NAME uninstall             # Uninstall all scripts"
    echo "  $SCRIPT_NAME uninstall mchroot     # Uninstall only mchroot"
    echo "  $SCRIPT_NAME list                  # List available scripts"
    echo "  $SCRIPT_NAME run                   # Show script selection menu"
    echo "  $SCRIPT_NAME run myscript          # Run 'myscript' directly"
    echo "  $SCRIPT_NAME run backup --help     # Run 'backup' script with --help"
    echo "  $SCRIPT_NAME publish               # Show publish menu (interactive)"
    echo "  $SCRIPT_NAME publish vm-iso-manager  # Build and auto-deploy vm-iso-manager"
    echo "  $SCRIPT_NAME unpublish             # Show unpublish menu (interactive)"
    echo "  $SCRIPT_NAME unpublish vm-iso-manager  # Auto-remove vm-iso-manager from remote"
    echo "  $SCRIPT_NAME unpublish pkg1 pkg2   # Auto-remove multiple packages"
    echo ""
    echo -e "${CYAN}WHICH SCRIPTS ARE TOOLS:${NC}"
    echo "  • catalog.tsv, in the root of the checkout, has one row per tool:"
    echo "      command  script  aliases  modules  ci"
    echo "  • A script that is not in the catalogue is not installed, listed or built"
    echo "  • The command and each alias get a link in $INSTALL_DIR"
    echo "  • SCRIPT arguments match a command or an alias exactly"
}

# Esegui la funzione principale con tutti gli argomenti
main "$@"