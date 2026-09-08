#!/usr/bin/env bash
set -euo pipefail

# Exercise publication guards only in a disposable repository.
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v gitleaks >/dev/null 2>&1 || {
    echo "Gitleaks is required for this test." >&2
    exit 2
}
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/ni-safety-tests.XXXXXX")"
trap 'rm -rf -- "$TEST_ROOT"' EXIT
mkdir -p "$TEST_ROOT/repo/script" "$TEST_ROOT/repo/docs"
cp "$PROJECT_ROOT/script/check_repository_safety.sh" "$TEST_ROOT/repo/script/"
cp "$PROJECT_ROOT/.gitignore" "$TEST_ROOT/repo/.gitignore"
cd "$TEST_ROOT/repo"
git init -q
git add .gitignore script/check_repository_safety.sh
git -c core.hooksPath=/dev/null -c user.name='Ni audit test' -c user.email='audit-test@users.noreply.github.com' \
    -c commit.gpgsign=false commit -qm 'Synthetic audit fixture'

passed=0
expect_status() {
    local expected="$1" label="$2" actual=0
    shift 2
    bash script/check_repository_safety.sh "$@" > "$TEST_ROOT/output" 2>&1 || actual=$?
    if [[ "$actual" -ne "$expected" ]]; then
        printf 'FAIL %s: expected=%s actual=%s\n' "$label" "$expected" "$actual" >&2
        # These are synthetic fixtures only; no user data is read by this test.
        cat "$TEST_ROOT/output" >&2
        exit 1
    fi
    passed=$((passed + 1))
    printf 'PASS %s\n' "$label"
}

expect_status 0 clean
touch .env
expect_status 0 ignored-local-env
touch .env.example
expect_status 0 safe-example
git add -f .env
expect_status 1 tracked-env-blocked
git rm --cached -q .env
touch installer.dmg
git add -f installer.dmg
expect_status 1 tracked-installer-blocked
git rm --cached -q installer.dmg
printf '/Users/%s/Library/Logs/example\n' 'synthetic-private-user' > docs/example.md
expect_status 1 personal-path-blocked
if grep -q 'synthetic-private-user' "$TEST_ROOT/output"; then
    echo "FAIL personal path must not be echoed" >&2
    exit 1
fi
printf '~/Library/Logs/example\n' > docs/example.md
expect_status 0 anonymized-path
expect_status 0 history --history
printf '/Users/%s/Library/Logs/example\n' 'synthetic-private-user' > docs/example.md
git add docs/example.md
git -c core.hooksPath=/dev/null -c user.name='Ni audit test' -c user.email='audit-test@users.noreply.github.com' \
    -c commit.gpgsign=false commit -qm 'Synthetic historical path fixture'
printf '~/Library/Logs/example\n' > docs/example.md
git add docs/example.md
git -c core.hooksPath=/dev/null -c user.name='Ni audit test' -c user.email='audit-test@users.noreply.github.com' \
    -c commit.gpgsign=false commit -qm 'Anonymize fixture at HEAD'
expect_status 0 clean-head-after-anonymization
expect_status 1 historical-path-blocked --history
if grep -q 'synthetic-private-user' "$TEST_ROOT/output"; then
    echo "FAIL historical personal path must not be echoed" >&2
    exit 1
fi
expect_status 2 invalid-option --unknown
printf 'Repository safety regression checks passed: %s\n' "$passed"
