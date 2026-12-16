#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
# Treat the existing --output-dir option as the parent of this invocation's output.
expect_output=false
for arg in "$@"; do
    if [ "$expect_output" = true ]; then
        [ -n "$arg" ] || { echo 'Empty --output-dir' >&2; exit 2; }
        export ACCEPTANCE_OUTPUT_DIR=$arg
        expect_output=false
    else
        case "$arg" in
            --output-dir) expect_output=true;;
            --output-dir=*)
                value=${arg#--output-dir=}
                [ -n "$value" ] || { echo 'Empty --output-dir' >&2; exit 2; }
                export ACCEPTANCE_OUTPUT_DIR=$value;;
            --) break;;
        esac
    fi
done
[ "$expect_output" = false ] || { echo '--output-dir needs a directory' >&2; exit 2; }
exec "$here/client.sh" sh -c '
    script=$1; shift
    cd "$ACCEPTANCE_RUN_DIR"
    exec perl -e '\''
        my $script = shift @ARGV;
        my $end = 0;
        $end++ while $end < @ARGV && $ARGV[$end] ne "--";
        splice @ARGV, $end, 0, "--client", "native", "--output-dir", $ENV{ACCEPTANCE_RUN_DIR};
        exec $^X, $script, @ARGV or die "Cannot execute acceptance harness: $!";
    '\'' "$script" "$@"
' acceptance "$here/ssh-transferd-acceptance.pl" "$@"
