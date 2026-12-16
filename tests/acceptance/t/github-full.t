use strict ;
use warnings ;
use Test::More ;
use File::Temp qw(tempdir) ;
use Cwd        qw(abs_path) ;
use JSON::PP   qw(decode_json) ;
my $tmp    = tempdir( CLEANUP => 1 ) ;
my $script = abs_path('.') . '/tests/acceptance/github-full.sh' ;

sub write_file {
  my ( $path, $body ) = @_ ;
  open my $f, '>', $path or die $! ; print {$f} $body or die $! ; close $f or die $! ;
  chmod 0755, $path or die $! ;
}
mkdir "$tmp/bin" or die $! ; mkdir "$tmp/original" or die $! ; mkdir "$tmp/runner temp" or die $! ;
mkdir "$tmp/tests" or die $! ; mkdir "$tmp/tests/acceptance" or die $! ;
write_file( "$tmp/original/config.json", '{"auths":{"https://index.docker.io/v1/":{"auth":"synthetic-invalid-credential"}},"credsStore":"fixture"}' ) ;
write_file( "$tmp/bin/docker",           <<'SH' ) ;
#!/bin/sh
printf '%s\n' "$DOCKER_CONFIG" > "$FIXTURE_DIR/selected-config"
cp "$DOCKER_CONFIG/config.json" "$FIXTURE_DIR/selected.json"
printf '%s\n' "$@" > "$FIXTURE_DIR/build-args"
exit "${FIXTURE_BUILD_STATUS:-0}"
SH
write_file( "$tmp/tests/acceptance/run.sh", <<'SH' ) ;
#!/bin/sh
printf '%s\n' "$DOCKER_CONFIG" > "$FIXTURE_DIR/selected-config"
cp "$DOCKER_CONFIG/config.json" "$FIXTURE_DIR/selected.json"
printf '%s\n' "$@" > "$FIXTURE_DIR/acceptance-args"
test "$ACCEPTANCE_GHCR_PASSWORD" = fixture-ghcr-secret || exit 99
exit "$FIXTURE_STATUS"
SH
local $ENV{PATH}                     = "$tmp/bin:$ENV{PATH}" ;
local $ENV{FIXTURE_DIR}              = $tmp ;
local $ENV{RUNNER_TEMP}              = "$tmp/runner temp" ;
local $ENV{DOCKER_CONFIG}            = "$tmp/original" ;
local $ENV{STORAGE}                  = 'bind' ; local $ENV{FILTER} = '^RO-05-concurrent$' ; local $ENV{DEBUG} = 'true' ;
local $ENV{ACCEPTANCE_GHCR_PASSWORD} = 'fixture-ghcr-secret' ;

for my $image ( 'local', 'ghcr.io/ssh-transferd/ssh-transferd:1.0.1' ) {
  local $ENV{IMAGE} = $image ; local $ENV{FIXTURE_STATUS} = $image eq 'local' ? 0 : 17 ;
  unlink "$tmp/build-args" if -e "$tmp/build-args" ;
  my $pid = fork() ; die $! unless defined $pid ;
  if ( !$pid ) { chdir $tmp or die $! ; exec 'sh', $script ; die $! ; }
  waitpid( $pid, 0 ) ; is( $? >> 8, $ENV{FIXTURE_STATUS}, 'preserves acceptance status' ) ;
  open my $f, '<', "$tmp/selected-config" or die $! ; chomp( my $selected = <$f> ) ; close $f or die $! ;
  isnt( $selected, $ENV{DOCKER_CONFIG}, 'uses private Docker configuration' ) ;
  ok( !-e $selected, 'removes private config after success or failure' ) ;
  open $f, '<', "$tmp/selected.json" or die $! ; my $config = do { local $/ ; <$f>  } ; close $f or die $! ;
  is_deeply( decode_json($config), { auths => {} }, 'public pulls do not inherit credentials or helpers' ) ;
  open $f, '<', "$tmp/acceptance-args" or die $! ; my $args = do { local $/ ; <$f>  } ; close $f or die $! ;
  like( $args, qr/--filter\n\^RO-05-concurrent\$\n--debug\n--archive-log\n--suite\nfull\n--storage\nbind\n/, 'preserves manual selection and diagnostics' ) ;
  if ( $image eq 'local' ) { ok( -f "$tmp/build-args", 'local mode builds candidate' ) ; like( $args, qr/^--local-image\nssh-transferd:acceptance\n/, 'uses local candidate' ) ; }
  else { ok( !-f "$tmp/build-args", 'published mode does not build server' ) ; like( $args, qr/^--image\n\Q$image\E\n/, 'uses selected published reference' ) ; }
}
{
  local $ENV{IMAGE} = 'local' ; local $ENV{FIXTURE_BUILD_STATUS} = 23 ;
  unlink "$tmp/acceptance-args" or die $! ;
  my $pid = fork() ; die $! unless defined $pid ;
  if ( !$pid ) { chdir $tmp or die $! ; exec 'sh', $script ; die $! ; }
  waitpid( $pid, 0 ) ; is( $? >> 8, 23, 'preserves public-image build failure' ) ;
  ok( !-e "$tmp/acceptance-args", 'does not run acceptance after failed build' ) ;
  open my $f, '<', "$tmp/selected-config" or die $! ; chomp( my $selected = <$f> ) ; close $f or die $! ;
  ok( !-e $selected, 'removes private config after failed build' ) ;
}
open my $f, '<', "$tmp/original/config.json" or die $! ; my $original = do { local $/ ; <$f>  } ; close $f or die $! ;
like( $original, qr/synthetic-invalid-credential/, 'original Docker credentials remain unchanged' ) ;
done_testing ;
