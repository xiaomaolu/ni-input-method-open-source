#!/usr/bin/env bash
set -euo pipefail

# Read-only audit: no credentials, network, installation or Git mutations.
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"
CHECK_HISTORY=false
case "${1:-}" in
    "") ;;
    --history) CHECK_HISTORY=true ;;
    *) echo "Usage: bash script/check_repository_safety.sh [--history]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo "Too many arguments" >&2; exit 2; }
command -v gitleaks >/dev/null 2>&1 || {
    echo "Install Gitleaks first: https://github.com/gitleaks/gitleaks" >&2
    exit 2
}

AUDIT_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/ni-repository-audit.XXXXXX")"
cleanup() {
    # The exact target is the unique directory created above, never the repo.
    if [[ -n "$AUDIT_ROOT" && -d "$AUDIT_ROOT" ]]; then
        rm -rf -- "$AUDIT_ROOT"
    fi
}
trap cleanup EXIT
mkdir "$AUDIT_ROOT/files"

invalid=0
while IFS= read -r -d '' file; do
    case "$file" in
        *.dmg|*.pkg|*.p8|*.p12|*.pfx|*.key|*.pem|*.keychain|*.keychain-db|.env|*/.env|.env.*|*/.env.*)
            case "$file" in
                .env.example|.env.*.example|*/.env.example|*/.env.*.example) ;;
                *) printf 'Review forbidden publication file: %s\n' "$file" >&2; invalid=1 ;;
            esac
            ;;
    esac
    # A locally deleted tracked file is absent from the working-tree snapshot.
    [[ -e "$file" || -L "$file" ]] || continue
    mkdir -p "$AUDIT_ROOT/files/$(dirname "$file")"
    cp -P "$file" "$AUDIT_ROOT/files/$file"
done < <(git ls-files --cached --others --exclude-standard -z)
[[ "$invalid" -eq 0 ]] || exit 1

# Only filenames are printed; do not print matching private paths or values.
if [[ -d "$AUDIT_ROOT/files/docs" ]]; then
    set +e
    (
        cd "$AUDIT_ROOT/files"
        grep -RIlE '/Users/[[:alnum:]_.-]+/|/var/folders/' docs
    )
    path_status=$?
    set -e
    if [[ "$path_status" -eq 0 ]]; then
        echo "Personal or machine-specific paths found in documentation." >&2
        exit 1
    elif [[ "$path_status" -ne 1 ]]; then
        echo "Documentation path check could not complete." >&2
        exit 2
    fi
fi

gitleaks dir --redact=100 --no-banner "$AUDIT_ROOT/files"
if [[ "$CHECK_HISTORY" == true ]]; then
    [[ "$(git rev-parse --is-shallow-repository)" == false ]] || {
        echo "History check requires a non-shallow checkout." >&2
        exit 2
    }
    gitleaks git --redact=100 --no-banner --log-opts=--all "$PROJECT_ROOT"
    # Checking HEAD alone misses personal paths in old commits and tags.
    historical_paths=0
    while IFS= read -r revision; do
        set +e
        git grep -IlE '/Users/[[:alnum:]_.-]+/|/var/folders/' "$revision" -- docs
        history_status=$?
        set -e
        if [[ "$history_status" -eq 0 ]]; then
            historical_paths=1
        elif [[ "$history_status" -ne 1 ]]; then
            echo "Historical documentation check could not complete." >&2
            exit 2
        fi
    done < <(git rev-list --all -- docs)
    if [[ "$historical_paths" -ne 0 ]]; then
        echo "Personal paths remain in historical documentation; do not publish these refs." >&2
        exit 1
    fi
fi
echo "Repository safety checks passed (not a complete privacy or license audit)."
