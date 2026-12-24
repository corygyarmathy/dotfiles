# Format one file with the formatter its own project declares.
#
#   project-fmt FILE           format FILE in place
#   project-fmt --stdin FILE   format stdin as if it were FILE, to stdout
#
# The same program `nix fmt` runs, without `nix fmt`'s evaluation: that is
# repeated after every edit, because an edit changes the flake's source, and
# costs seconds. The built formatter is kept per project instead, and rebuilt
# when a file that normally defines it changes. A formatter defined in some
# other .nix file is picked up at the next such change; CI runs the real
# `nix fmt` either way.

stdin=false
if [ "${1:-}" = "--stdin" ]; then
	stdin=true
	shift
fi
if [ $# -ne 1 ]; then
	echo "usage: project-fmt [--stdin] FILE" >&2
	exit 2
fi

file=$(realpath -- "$1")
dir=$(dirname -- "$file")

# The nearest flake with a treefmt.toml beside it, as project_fmt.lua looks for,
# so a nested flake without one does not hide it. Failing that, the nearest flake.
root=
up=$dir
while true; do
	if [ -e "$up/flake.nix" ]; then
		if [ -e "$up/treefmt.toml" ]; then
			root=$up
			break
		fi
		root=${root:-$up}
	fi
	if [ "$up" = / ]; then break; fi
	up=$(dirname -- "$up")
done
if [ -z "$root" ]; then
	echo "project-fmt: no flake.nix above $file" >&2
	exit 1
fi
cd "$root"

cache=${XDG_CACHE_HOME:-$HOME/.cache}/project-fmt
state=$cache/$(printf '%s' "$root" | sha256sum | cut -d' ' -f1)
mkdir -p "$state"

inputs=()
for f in flake.nix flake.lock treefmt.toml treefmt.nix; do
	if [ -e "$f" ]; then inputs+=("$f"); fi
done
key=$(sha256sum -- "${inputs[@]}")

current() {
	[ -e "$state/key" ] && [ "$(<"$state/key")" = "$key" ] && [ -x "$(<"$state/program")" ]
}

if ! current; then
	exec 9>"$state/lock"
	flock 9
	# Another save may have built it while this one waited.
	if ! current; then
		# The out-link is a GC root, so the cached path outlives a collection.
		if program=$(nix --extra-experimental-features 'nix-command flakes' \
			formatter build --out-link "$state/result" </dev/null); then
			printf '%s\n' "$program" >"$state/program"
			printf '%s\n' "$key" >"$state/key"
		elif [ -e "$state/program" ] && [ -x "$(<"$state/program")" ]; then
			# A half-edited flake.nix must not stop every other file from being
			# formatted. The key is left alone, so the next call tries again.
			echo "project-fmt: build failed, using the previous formatter" >&2
		else
			exit 1
		fi
	fi
	exec 9>&-
fi
program=$(<"$state/program")

if $stdin; then
	# Prettier picks a different parser for these exact names, and treefmt would
	# hand it a temporary one. Unformatted is better than formatted wrongly.
	case ${file##*/} in
	package.json | package-lock.json | composer.json)
		echo "project-fmt: ${file##*/} can only be formatted in place" >&2
		exec cat
		;;
	esac

	# Files rather than pipes: if the caller goes away, treefmt would die writing
	# to it and leave its temporary file in the project.
	tmp=$(mktemp -d "$cache/run.XXXXXX")
	trap 'rm -rf -- "$tmp"' EXIT
	cat >"$tmp/in"

	# treefmt formats stdin through a temporary file in $TMPDIR, and prettier
	# and markdownlint look for their config upwards from that file. Beside the
	# real file they find what `nix fmt` finds; from /tmp they find nothing and
	# silently use defaults. Node's compile cache follows $TMPDIR too, so it is
	# sent elsewhere.
	export TMPDIR=$dir
	export NODE_COMPILE_CACHE=$cache/node
	status=0
	"$program" --stdin "${file#"$root"/}" <"$tmp/in" >"$tmp/out" 2>"$tmp/err" || status=$?
	cat "$tmp/err" >&2 || true
	# markdownlint fails when it leaves a problem it cannot fix, with everything
	# else formatted. `nix fmt` keeps that result, so it is passed on here too.
	if [ "$status" -ne 0 ] && { [ ! -s "$tmp/out" ] || cmp -s "$tmp/in" "$tmp/out"; }; then
		exit "$status"
	fi
	cat "$tmp/out"
	exit 0
fi
exec "$program" "$file"
