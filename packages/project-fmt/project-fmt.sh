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

root=$dir
while [ ! -e "$root/flake.nix" ]; do
	if [ "$root" = / ]; then
		echo "project-fmt: no flake.nix above $file" >&2
		exit 1
	fi
	root=$(dirname -- "$root")
done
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
		program=$(nix --extra-experimental-features 'nix-command flakes' \
			formatter build --out-link "$state/result" </dev/null)
		printf '%s\n' "$program" >"$state/program"
		printf '%s\n' "$key" >"$state/key"
	fi
	exec 9>&-
fi
program=$(<"$state/program")

if $stdin; then
	# treefmt formats stdin through a temporary file in $TMPDIR, and prettier
	# and markdownlint look for their config upwards from that file. Beside the
	# real file they find what `nix fmt` finds; from /tmp they find nothing and
	# silently use defaults. Node's compile cache follows $TMPDIR too, so it is
	# sent elsewhere.
	export TMPDIR=$dir
	export NODE_COMPILE_CACHE=$cache/node
	exec "$program" --stdin "${file#"$root"/}"
fi
exec "$program" "$file"
