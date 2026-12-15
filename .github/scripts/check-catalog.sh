#!/usr/bin/env bash
# Check catalog.tsv against the checkout it describes.
#
# Usage: bash .github/scripts/check-catalog.sh [ROOT]      (default: this repository)
#        bash .github/scripts/check-catalog.sh --list pkg|lint|all [ROOT]
#
# Without --list: prints one line per problem and exits 1 if there is any.
#   - every row has five columns and a known ci value (pkg, lint, -)
#   - the script exists, is executable, is not in the root, and carries PKG_NAME,
#     PKG_VERSION and PKG_DESCRIPTION
#   - the directory of modules, when given, exists and is next to the script (packages and
#     installations copy it there)
#   - PKG_NAME is the command or one of the aliases, and no script carries a PKG_ALIASES
#     header: the names of a tool are written here and nowhere else
#   - no command or alias is used twice, no script is listed twice
#   - every script with a PKG_NAME header is in the catalogue (a tool cannot hide)
#   - the ci=pkg rows and the entries of .github/smoke-tests.yaml are the same set
#
# With --list: prints "command<TAB>script" for the rows the CI job works on
# (pkg: ci=pkg; lint: ci=pkg or lint; all: every row). No checks.
set -uo pipefail

list=""
if [ "${1:-}" = "--list" ]; then
    list="${2:-}"; shift 2 || true
    case "$list" in pkg|lint|all) ;; *) echo "Usage: $0 --list pkg|lint|all [ROOT]" >&2; exit 2 ;; esac
fi
ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
CATALOG="$ROOT/catalog.tsv"
[ -f "$CATALOG" ] || { echo "catalog.tsv not found in $ROOT" >&2; exit 1; }

problems=0
problem() { echo "catalog.tsv: $1"; problems=$((problems + 1)); }

declare -A seen_name=() seen_script=() pkg_command=()
line_no=0
while read -r command script aliases modules ci rest || [ -n "${command:-}" ]; do
    line_no=$((line_no + 1))
    [ -z "${command:-}" ] && continue
    [[ "$command" == \#* ]] && continue

    if [ -n "$list" ]; then
        case "$list:$ci" in
            all:*|pkg:pkg|lint:pkg|lint:lint) printf '%s\t%s\n' "$command" "$script" ;;
        esac
        continue
    fi

    if [ -z "${ci:-}" ] || [ -n "${rest:-}" ]; then
        problem "line $line_no: five columns expected (command script aliases modules ci)"
        continue
    fi
    case "$ci" in pkg|lint|-) ;; *) problem "line $line_no ($command): unknown ci value '$ci'" ;; esac
    [ "$ci" = pkg ] && pkg_command[$command]=1

    if [ -n "${seen_script[$script]:-}" ]; then
        problem "line $line_no: $script is listed twice"
    fi
    seen_script[$script]=1
    names="$command"
    [ "$aliases" != "-" ] && names="$names ${aliases//,/ }"
    for name in $names; do
        if [ -n "${seen_name[$name]:-}" ]; then
            problem "line $line_no: the name '$name' is already taken by ${seen_name[$name]}"
        fi
        seen_name[$name]="$script"
    done

    case "$script" in */*) ;; *) problem "line $line_no ($command): the script must be in a directory, not in the root" ;; esac
    if [ ! -f "$ROOT/$script" ]; then
        problem "line $line_no ($command): no such script: $script"
        continue
    fi
    [ -x "$ROOT/$script" ] || problem "line $line_no ($command): $script is not executable"
    for field in PKG_NAME PKG_VERSION PKG_DESCRIPTION; do
        grep -q "^# ${field}:" "$ROOT/$script" || problem "line $line_no ($command): $script has no $field header"
    done
    if [ "$modules" != "-" ]; then
        if [ ! -d "$ROOT/$modules" ]; then
            problem "line $line_no ($command): no such directory of modules: $modules"
        elif [ "$(dirname "$modules")" != "$(dirname "$script")" ]; then
            problem "line $line_no ($command): the modules ($modules) must be next to the script"
        fi
    fi
    pkg_name=$(grep -m1 '^# PKG_NAME:' "$ROOT/$script" | sed 's/^# PKG_NAME:[[:space:]]*//; s/[[:space:]]*$//')
    case " $names " in
        *" $pkg_name "*) ;;
        *) [ -n "$pkg_name" ] && problem "line $line_no ($command): PKG_NAME '$pkg_name' is neither the command nor an alias" ;;
    esac
    if grep -q '^# PKG_ALIASES:' "$ROOT/$script"; then
        problem "line $line_no ($command): $script has a PKG_ALIASES header; aliases go in the catalogue"
    fi
done < "$CATALOG"

[ -n "$list" ] && exit 0

# A script that declares itself a package and is not in the catalogue
while IFS= read -r file; do
    rel="${file#"$ROOT"/}"
    [ -n "${seen_script[$rel]:-}" ] || problem "$rel has a PKG_NAME header and no row"
done < <(grep -rlE --include='*.sh' --exclude-dir=.git --exclude-dir=packages '^# PKG_NAME:' "$ROOT" | sort)

# The smoke configuration covers the ci=pkg rows, all of them and nothing else
SMOKE="$ROOT/.github/smoke-tests.yaml"
if [ -f "$SMOKE" ]; then
    declare -A smoke=()
    while IFS= read -r key; do smoke[$key]=1; done < <(grep -oE '^[A-Za-z0-9][A-Za-z0-9_.-]*:' "$SMOKE" | tr -d ':')
    for command in "${!pkg_command[@]}"; do
        [ -n "${smoke[$command]:-}" ] || problem "$command is ci=pkg and has no entry in .github/smoke-tests.yaml"
    done
    for key in "${!smoke[@]}"; do
        [ -n "${pkg_command[$key]:-}" ] || problem ".github/smoke-tests.yaml has '$key', which is not a ci=pkg command"
    done
fi

if [ "$problems" -gt 0 ]; then
    echo "catalog.tsv: $problems problem(s)"
    exit 1
fi
echo "catalog.tsv: ok ($(( ${#seen_script[@]} )) tools, ${#pkg_command[@]} with a package in CI)"
