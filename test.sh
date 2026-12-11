#!/bin/sh
# Runs install.sh against a release directory made here, with a shell script standing in for
# the binary: a good release installs and runs, and a wrong checksum, a missing checksum and a
# version that is not a tag or holds a path are each refused with nothing installed.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

release=$tmp/releases/v0.0.1
mkdir -p "$release"
printf '#!/bin/sh\necho "goalwrighte stand-in $*"\n' > "$release/goalwrighte_linux_amd64"
for t in linux_arm64 darwin_amd64 darwin_arm64; do
	cp "$release/goalwrighte_linux_amd64" "$release/goalwrighte_$t"
done
sums() {
	if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}
(cd "$release" && sums goalwrighte_* > checksums.txt)

install() {
	GOALWRIGHTE_RELEASES="file://$tmp/releases" GOALWRIGHTE_VERSION=$1 GOALWRIGHTE_BIN_DIR=$2 sh "$here/install.sh"
}
refused() {
	if install "$1" "$tmp/refused" 2>"$tmp/err"; then
		echo "FAIL: $2 was installed" >&2
		exit 1
	fi
	if [ -e "$tmp/refused/goalwrighte" ]; then
		echo "FAIL: $2 left a file behind" >&2
		exit 1
	fi
	echo "ok: $2 is refused: $(cat "$tmp/err")"
}

install v0.0.1 "$tmp/bin"
out=$("$tmp/bin/goalwrighte" version)
[ "$out" = "goalwrighte stand-in version" ] || { echo "FAIL: the installed file printed: $out" >&2; exit 1; }
echo "ok: the installed file runs"

refused latest 'the version "latest"'
refused '' 'an empty version'
refused v0.0.2 'a release that does not exist'
refused v0.0.1/../v0.0.1 'a version that holds a path'

sed 's/^[0-9a-f]\{8\}/00000000/' "$release/checksums.txt" > "$tmp/sums" && mv "$tmp/sums" "$release/checksums.txt"
refused v0.0.1 'a binary that does not match its checksum'

: > "$release/checksums.txt"
refused v0.0.1 'a binary checksums.txt does not list'

# GitHub Marketplace lists the action from action.yml: a name, a short description and
# branding with a color it accepts (#358).
action=$here/action.yml
grep -q '^name: ..*' "$action" || { echo "FAIL: action.yml has no name" >&2; exit 1; }
desc=$(sed -n 's/^description: //p' "$action")
[ -n "$desc" ] && [ ${#desc} -le 125 ] || { echo "FAIL: action.yml's description is empty or over 125 characters" >&2; exit 1; }
grep -q '^branding:' "$action" && grep -q '^  icon: ..*' "$action" &&
	grep -Eq '^  color: (white|black|yellow|blue|green|orange|red|purple|gray-dark)$' "$action" ||
	{ echo "FAIL: action.yml has no Marketplace branding" >&2; exit 1; }
echo "ok: action.yml has a name, a short description and branding"

# An input expanded into a run: script would run as shell, so every input reaches the script
# through env:.
for f in "$action" "$here"/.github/workflows/*.yml; do
	awk '/^ *(- *)?run: /{ind = index($0, "run:"); inrun = 1; if (/\$\{\{ *inputs[.[]/) bad = 1; next}
		inrun && NF && match($0, /^ */) && RLENGTH < ind {inrun = 0}
		inrun && /\$\{\{ *inputs[.[]/ {bad = 1}
		END {exit bad}' "$f" || { echo "FAIL: a run: script in $f expands an input" >&2; exit 1; }
done
for input in $(sed -n '/^inputs:/,/^outputs:/s/^  \([a-z-]*\):$/\1/p' "$action"); do
	grep -q "^        [A-Z_]*: \${{ inputs\.$input }}$" "$action" ||
		{ echo "FAIL: the input $input does not reach the script through env:" >&2; exit 1; }
done
echo "ok: every input reaches the action's script through env: and none is expanded in a run: script"

# These triggers run a workflow with secrets on code or events from outside the repository.
if grep -rqE --exclude=test.sh 'deployment_status|pull_request_target' "$here"; then
	echo "FAIL: ci/ names deployment_status or pull_request_target" >&2
	exit 1
fi
if grep -rE --exclude=test.sh 'uses:.*Nemesisesq/goalwrighte-cli@' "$here" |
	grep -vE 'goalwrighte-cli@([[:xdigit:]]{40}|<commit SHA of the v[0-9]+\.[0-9]+\.[0-9]+ tag>)([[:space:]]|$)'; then
	echo "FAIL: ci/ must pin the action by a 40-hex commit SHA" >&2
	exit 1
fi
echo "ok: ci/ uses neither trigger and pins the action by commit SHA"

# RWX caches a task by default, and a cache hit satisfies after:, so every RWX task in the
# README that deploys sets cache: false: a cached deploy would let Goalwrighte check without
# deploying.
awk '/^  - key: |^```/{if (deploy && !nocache) bad = 1; deploy = 0; nocache = 0}
	/^    run: \.\/deploy\.sh$/ {deploy = 1}
	/^    cache: false$/ {nocache = 1}
	END {exit bad}' "$here/README.md" || { echo "FAIL: an RWX deploy task in README.md does not set cache: false" >&2; exit 1; }
echo "ok: every RWX deploy task in README.md sets cache: false"

echo "ci/test.sh: all passed"
