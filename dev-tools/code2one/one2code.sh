#!/bin/bash
# PKG_NAME: one2code
# PKG_VERSION: 1.1.1
# PKG_SECTION: devel
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.0)
# PKG_MAINTAINER: Manzolo <manzolo@libero.it>
# PKG_DESCRIPTION: Extract files from merged code file
# PKG_LONG_DESCRIPTION: Companion tool to code2one for extracting individual
#  files from a merged code file back to their original structure.
#  .
#  Features:
#  - Restore files from merged code file
#  - Preserves original directory structure
#  - Automatic path creation
#  - Timestamped restore directory
#  - Progress reporting
#  - Error handling and validation
# PKG_HOMEPAGE: https://github.com/manzolo/BashCollection

# Terminal colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

usage() {
    cat <<EOF
Usage: $(basename "$0") <cumulative_file>

Restores the files of a cumulative file made by code2one into a new directory,
restored_<date>_<time>, in the current directory.

Every file is written inside that directory. An entry whose path has a ".."
component is refused, a leading "/" is dropped, and the exit status is 1 when
any entry was refused or could not be written.
EOF
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
esac

# Check arguments
if [ "$#" -ne 1 ]; then
    usage >&2
    exit 1
fi

input_file="$1"
restore_dir="restored_$(date +%Y%m%d_%H%M%S)"

# Check if the file exists
if [ ! -f "$input_file" ]; then
    echo -e "${RED}Error: file '$input_file' does not exist.${NC}"
    exit 1
fi

# The restore directory must be new: in one that is already there, a link could take a file
# somewhere else. Made by this run, it holds only what this run writes
if ! mkdir "$restore_dir"; then
    echo -e "${RED}Error: cannot create '$restore_dir' (it must not exist already).${NC}"
    exit 1
fi

# Working files, out of the way of whatever is in the current directory
temp_dir=$(mktemp -d) || exit 1
trap 'rm -rf "$temp_dir"' EXIT

# The path of an entry, as it will be used under the restore directory; fails when it would leave it.
# The paths come from the input file, which may come from anyone
safe_relative_path() {
    local path="$1" part
    local -a parts
    while [[ "$path" == /* ]]; do path="${path#/}"; done
    [ -n "$path" ] || return 1
    IFS=/ read -r -a parts <<< "$path"
    for part in "${parts[@]}"; do
        [ "$part" != ".." ] || return 1
    done
    # only "." and "/" left: it names the directory, not a file
    [[ "$path" =~ ^[./]*$ ]] && return 1
    printf '%s\n' "$path"
}

echo -e "${YELLOW}Analyzing cumulative file...${NC}"

# Find all file paths and their line numbers
# The regular expression '^=== File: ' ensures it finds the start of the line
grep -n "^=== File: .* ===$" "$input_file" > "$temp_dir/file_list.txt"

restored=0
refused=0
declare -A restored_names=()

# drop_separator FILE COUNT: code2one writes a newline after each file and one before the next
# marker. They are not part of the file: taken away, the file comes back byte for byte. Only
# newlines are removed, and only if they are there (an archive edited by hand may lack them).
drop_separator() {
    local file="$1" count="$2" size
    while [ "$count" -gt 0 ]; do
        size=$(stat -c %s "$file")
        [ "$size" -gt 0 ] && [ "$(tail -c 1 "$file" | od -An -c | tr -d ' ')" = '\n' ] || return 0
        truncate -s $((size - 1)) "$file"
        count=$((count - 1))
    done
}

# Process each file
while IFS=: read -r line_num_str filepath; do
    # Remove the prefix and suffix
    filepath=$(echo "$filepath" | sed -E 's/^=== File: (.*) ===$/\1/')

    if ! target=$(safe_relative_path "$filepath"); then
        echo -e "${RED}REFUSED: $filepath (it would be written outside $restore_dir)${NC}" >&2
        refused=$((refused + 1))
        continue
    fi

    # Find the start line of the next file
    next_file_line=$(awk -F: -v n="$line_num_str" '$1 > n {print $1; exit}' "$temp_dir/file_list.txt")

    content_start=$((line_num_str + 1))

    if [ -z "$next_file_line" ]; then
        # Last file: copy everything until the end
        tail -n +"$content_start" "$input_file" > "$temp_dir/content.tmp"
        drop_separator "$temp_dir/content.tmp" 1
    else
        # Intermediate files: copy between the two marker lines
        content_end=$((next_file_line - 1))
        sed -n "${content_start},${content_end}p" "$input_file" > "$temp_dir/content.tmp"
        drop_separator "$temp_dir/content.tmp" 2
    fi

    # The same name twice in one archive: the second would replace the first
    if [ -n "${restored_names[$target]:-}" ]; then
        echo -e "${RED}REFUSED: $filepath (the archive has this name twice: the first one is kept)${NC}" >&2
        refused=$((refused + 1))
        continue
    fi
    restored_names[$target]=1

    # Recreate the directory structure and the file
    if mkdir -p "$restore_dir/$(dirname "$target")" && mv -T "$temp_dir/content.tmp" "$restore_dir/$target"; then
        echo -e "${GREEN}RESTORED: $target${NC}"
        restored=$((restored + 1))
    else
        echo -e "${RED}FAILED: $filepath${NC}" >&2
        refused=$((refused + 1))
    fi

done < "$temp_dir/file_list.txt"

# Result
echo -e "${GREEN}\nOperation completed: $restored file(s) restored.${NC}"
echo -e "Files have been restored to: ${YELLOW}$restore_dir/${NC}"
if [ "$refused" -gt 0 ]; then
    echo -e "${RED}$refused entry(ies) were not restored: see above.${NC}" >&2
    exit 1
fi
