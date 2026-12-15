use strict ;
use warnings ;
use Test::More ;
use File::Temp qw(tempdir) ;
use Cwd        qw(abs_path) ;
my $tmp     = tempdir( CLEANUP => 1 ) ;
my $wrapper = abs_path('tests/acceptance/support/trace-rsync.sh') ;
mkdir "$tmp/bin" or die $! ;
open my $fake, '>', "$tmp/bin/strace" or die $! ;
print {$fake} <<'SH';
#!/bin/sh
printf '%s\n' "$@" > "$TRACE_ARGUMENTS"
exit 17
SH
close $fake or die $! ;
chmod 0755, "$tmp/bin/strace" ;
local $ENV{PATH}            = "$tmp/bin:$ENV{PATH}" ;
local $ENV{TRACE_ARGUMENTS} = "$tmp/arguments" ;
local $ENV{TRACE_ROOT}      = "$tmp/traces" ;

for my $mode (qw(processes full)) {
  local $ENV{TRACE_MODE} = $mode ;
  system( 'sh', $wrapper, '-rt', 'path with spaces', 'user@host::data/file' ) ;
  is( $? >> 8, 17, "$mode preserves traced exit code" ) ;
  open my $args, '<', "$tmp/arguments" or die $! ;
  my @args = map { chomp ; $_ } <$args> ; close $args ;
  is_deeply( [ @args[ -4 .. -1 ] ], [ '/usr/bin/rsync', '-rt', 'path with spaces', 'user@host::data/file' ], 'target and arguments preserved' ) ;
  is( scalar( grep { $_ eq '-ff' } @args ), $mode eq 'full' ? 1 : 0, 'only full mode follows SSH children' ) ;
  my ($selection) = grep {/^trace=/} @args ;
  unlike( $selection, qr/(?:^|,)read(?:,|$)/, 'private-key reads are excluded' ) ;
}
done_testing ;
