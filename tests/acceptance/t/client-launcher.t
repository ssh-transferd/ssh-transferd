use strict ;
use warnings ;
use Test::More ;
use File::Temp qw(tempdir) ;
use IO::Socket::UNIX ;
use Socket qw(SOCK_STREAM) ;
use Cwd    qw(abs_path) ;
my $tmp      = tempdir( DIR => '/tmp', CLEANUP => 1 ) ;
my $socket   = IO::Socket::UNIX->new( Type => SOCK_STREAM, Local => "$tmp/socket", Listen => 1 ) or die $! ;
my $launcher = abs_path('tests/acceptance/client.sh') ;
mkdir "$tmp/bin" or die $! ;
sub write_file { my ( $path, $body ) = @_ ; open my $f, '>', $path or die $! ; print {$f} $body ; close $f or die $! ; chmod 0755, $path ; }
write_file( "$tmp/bin/docker", <<'SH' ) ;
#!/bin/sh
printf '%s\n' "$@" >> "$CALL_LOG"
case "$1" in
 context) printf 'unix://%s/socket\n' "$FIXTURE_DIR";;
 build) while [ "$1" != --iidfile ]; do shift; done; printf 'sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' > "$2";;
 run) printf '%s\n' "$@" > "$RUN_ARGS"; exit 17;;
 *) exit 99;;
esac
SH
write_file( "$tmp/bin/uname", "#!/bin/sh\nprintf '%s\\n' \"\$FIXTURE_OS\"\n" ) ;
local $ENV{PATH}                  = "$tmp/bin:$ENV{PATH}" ;
local $ENV{ACCEPTANCE_OUTPUT_DIR} = "$tmp/output" ;
local $ENV{FIXTURE_DIR}           = $tmp ;
local $ENV{CALL_LOG}              = "$tmp/calls" ;
local $ENV{RUN_ARGS}              = "$tmp/args" ;
local $ENV{DOCKER_CONTEXT} ; delete $ENV{DOCKER_CONTEXT} ;
local $ENV{DOCKER_HOST} ;    delete $ENV{DOCKER_HOST} ;

sub launch {
  my $pid = fork() ; die $! unless defined $pid ;
  if ( !$pid ) { open STDOUT, '>', "$tmp/stdout" or die $! ; open STDERR, '>&', \*STDOUT or die $! ; exec 'sh', $launcher, 'printf', 'argument with spaces' ; die $! ; }
  waitpid( $pid, 0 ) ; return $? >> 8 ;
}
for my $os (qw(Linux Darwin)) {
  local $ENV{FIXTURE_OS} = $os ;
  is( launch(), 17, "$os preserves Docker/test status" ) ;
  open my $f, '<', "$tmp/args" or die $! ; my @args = map { chomp ; $_ } <$f> ; close $f ;
  is( $args[3], $os eq 'Linux' ? 'host' : 'bridge', "$os network selection" ) ;
  like( join( "\n", @args ), qr/type=bind,src=.*?,dst=.*?,readonly/, 'checkout is read-only' ) ;
  is_deeply( [ @args[ -3 .. -1 ] ], [ 'sha256:' . ( 'a' x 64 ), 'printf', 'argument with spaces' ], 'exact client ID and arguments preserved' ) ;
}
local $ENV{DOCKER_HOST} = 'tcp://remote.example:2375' ;
unlink "$tmp/calls" ;
is( launch(), 2, 'remote daemon rejected' ) ;
ok( !-e "$tmp/calls", 'remote daemon refusal occurs before any Docker build/run' ) ;
done_testing ;
