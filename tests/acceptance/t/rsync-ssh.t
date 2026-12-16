use strict ;
use warnings ;
use Test::More ;
use File::Temp qw(tempdir) ;
use Cwd        qw(abs_path) ;

open my $source, '<', 'tests/acceptance/ssh-transferd-acceptance.pl' or die $! ;
my $text = do { local $/ ; <$source>  } ;
close $source or die $! ;
my ($definition) = $text =~ /^(sub rsync_ssh_script \{.*?^\})/ms ;
BAIL_OUT('Missing rsync SSH wrapper') unless defined $definition ;
eval $definition ;    ## no critic (BuiltinFunctions::ProhibitStringyEval) -- Exercise the standalone harness's actual wrapper
die $@ if $@ ;
my $tmp = tempdir( CLEANUP => 1 ) ;

sub write_file {
  my ( $path, $body ) = @_ ;
  open my $f, '>', $path or die $! ;
  print {$f} $body or die $! ;
  close $f         or die $! ;
  chmod 0700, $path or die $! ;
}
write_file( "$tmp/wrapper", rsync_ssh_script() ) ;
write_file( "$tmp/ssh",     '#!' . $^X . "\n" . <<'PERL' ) ;
use strict;
use warnings;
$| = 1;
if ($ARGV[0] eq 'term') {
    print "ready\n";
    sleep 10;
    exit 99;
}
my $input = <STDIN>;
kill 'USR1', $$ or die $!;
print STDERR "ERROR: module is read only\n";
print join('|', @ARGV), ":$input";
exit 23;
PERL
local $ENV{PATH} = abs_path($tmp) . ":$ENV{PATH}" ;
write_file( "$tmp/input", "payload\n" ) ;
my $pid = fork() ;
die $! unless defined $pid ;
if ( !$pid ) {
  open STDIN,  '<', "$tmp/input" or die $! ;
  open STDOUT, '>', "$tmp/out"   or die $! ;
  open STDERR, '>', "$tmp/err"   or die $! ;
  exec 'sh', "$tmp/wrapper", 'argument with spaces', 'second' ;
  die $! ;
}
local $SIG{ALRM} = sub { kill 'KILL', $pid ; die "SSH wrapper timed out\n"  } ;
alarm 5 ;
waitpid( $pid, 0 ) ;
my $status = $? ;
alarm 0 ;
is( $status >> 8, 23, 'SSH exit status survives SIGUSR1' ) ;

sub read_file {
  open my $f, '<', $_[0] or die $! ;
  my $value = do { local $/ ; <$f>  } ;
  close $f or die $! ;
  return $value ;
}
is( read_file("$tmp/out"), "argument with spaces|second:payload\n", 'arguments and stdin preserved' ) ;
like( read_file("$tmp/err"), qr/ERROR: module is read only/, 'remote refusal diagnostic preserved' ) ;
pipe( my $reader, my $writer ) or die $! ;
$pid = fork() ;
die $! unless defined $pid ;
if ( !$pid ) {
  close $reader ;
  open STDOUT, '>&', $writer or die $! ;
  close $writer ;
  exec 'sh', "$tmp/wrapper", 'term' ;
  die $! ;
}
close $writer ;
alarm 5 ;
is( scalar <$reader>, "ready\n", 'SSH reached cancellation checkpoint' ) ;
kill 'TERM', $pid or die $! ;
waitpid( $pid, 0 ) ;
is( $? & 127, 15, 'TERM still cancels SSH without a lingering wrapper' ) ;
alarm 0 ;
close $reader ;
done_testing ;
