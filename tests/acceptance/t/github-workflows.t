use strict ;
use warnings ;
use Test::More ;
use File::Temp qw(tempdir) ;
use JSON::PP   qw(decode_json) ;
sub read_file { my ($path) = @_ ; open my $f, '<', $path or die $! ; my $body = do { local $/ ; <$f>  } ; close $f or die $! ; return $body ; }
sub write_file { my ( $path, $body ) = @_ ; open my $f, '>', $path or die $! ; print {$f} $body or die $! ; close $f or die $! ; }
for my $workflow (qw(ci acceptance release client-release)) {
  my $source = read_file(".github/workflows/$workflow.yml") ;
  my ($jobs) = $source =~ /^jobs:\n(.*)\z/ms ; die 'Missing jobs' unless defined $jobs ;
  for my $job ( grep {/\S/} split /(?=^  [A-Za-z][A-Za-z0-9_-]*:\n)/m, $jobs ) {
    my ($name) = $job =~ /^  ([^:]+):/ ;
    my ($body) = $job =~ /^      - name: Isolate Docker registry configuration\n        run: \|\n((?:          [^\n]*\n)+)/m ;
    ok( defined $body, "$workflow/$name isolates Docker config" ) ; next unless defined $body ;
    my ($steps) = $job =~ /^    steps:\n(.*)\z/ms ;
    my @steps   = grep {/\S/} split /(?=^      - )/m, $steps ;
    like( $steps[1], qr/^      - name: Isolate Docker registry configuration/m, 'isolation precedes any Docker build/login/test' ) ;
    $body =~ s/^          //gm ;
    my $tmp      = tempdir( CLEANUP => 1 ) ; mkdir "$tmp/runner temp" or die $! ; mkdir "$tmp/original" or die $! ;
    my $original = '{"auths":{"https://index.docker.io/v1/":{"auth":"synthetic-runner-credential"}},"credsStore":"fixture"}' ;
    write_file( "$tmp/original/config.json", $original ) ; write_file( "$tmp/env", '' ) ; write_file( "$tmp/setup.sh", $body ) ;
    local $ENV{DOCKER_CONFIG} = "$tmp/original" ; local $ENV{RUNNER_TEMP} = "$tmp/runner temp" ; local $ENV{GITHUB_ENV} = "$tmp/env" ;
    is( system( 'sh', '-e', "$tmp/setup.sh" ), 0, 'configuration setup succeeds' ) ;
    my ($selected) = read_file("$tmp/env") =~ /^DOCKER_CONFIG=(.+)$/m ;
    ok( defined $selected && $selected ne $ENV{DOCKER_CONFIG}, 'exports a new config to subsequent job steps' ) ; next unless defined $selected ;
    is_deeply( decode_json( read_file("$selected/config.json") ), { auths => {} }, 'no inherited credentials or helpers' ) ;
    is( ( stat($selected) )[2] & oct('0777'),               oct('0700'), 'private config directory' ) ;
    is( ( stat("$selected/config.json") )[2] & oct('0777'), oct('0600'), 'private config file' ) ;
    is( read_file("$tmp/original/config.json"),             $original,   'original runner credentials are unchanged' ) ;
  }
}
done_testing ;
