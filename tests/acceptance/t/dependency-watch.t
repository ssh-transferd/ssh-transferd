use strict ;
use warnings ;
use Test::More ;
use File::Temp qw(tempdir) ;
use File::Path qw(make_path) ;
use File::Copy qw(copy) ;
use JSON::PP   qw(decode_json encode_json) ;
use Cwd        qw(abs_path) ;
my $repo = abs_path('.') ;
my $tmp  = tempdir( CLEANUP => 1 ) ;
sub write_file { my ( $path, $body ) = @_ ; open my $f, '>', $path or die $! ; print {$f} $body or die $! ; close $f or die $! ; }
sub read_file { my ($path) = @_ ; open my $f, '<', $path or die $! ; my $body = do { local $/ ; <$f>  } ; close $f or die $! ; return $body ; }
make_path( "$tmp/repo/tools/maintenance", "$tmp/repo/clients/openssh-client", "$tmp/fixtures", "$tmp/bin" ) ;

for my $file (qw(check-updates.sh update-report.jq)) {
  ok( -f "$repo/tools/maintenance/$file", "$file exists" ) ;
  BAIL_OUT('Collector not implemented') unless -f "$repo/tools/maintenance/$file" ;
  copy( "$repo/tools/maintenance/$file", "$tmp/repo/tools/maintenance/$file" ) or die $! ;
}
write_file( "$tmp/repo/Dockerfile",                        'ARG ALPINE_VERSION=3.25.0@sha256:' . ( 'a' x 64 ) . "\nFROM alpine:\${ALPINE_VERSION}\n" ) ;
write_file( "$tmp/repo/clients/openssh-client/Dockerfile", 'FROM alpine:3.25.0@sha256:' . ( 'a' x 64 ) . "\n" ) ;
write_file( "$tmp/fixtures/releases.json", encode_json( { latest_stable => 'v3.26', release_branches => [
        { rel_branch => 'edge' },
        { rel_branch => 'v3.25', releases => [ { version => '3.25.9' },     { version => '3.25.10' } ] },
        { rel_branch => 'v3.26', releases => [ { version => '3.26.0_rc1' }, { version => '3.26.0' } ] }
] } ) ) ;
write_file( "$tmp/fixtures/openssh.html", '<a href="openssh-10.6p2.tar.gz">old</a><a href="openssh-10.6p12.tar.gz">new</a><a href="openssh-99.0p1.tar.gz.asc">signature</a>' ) ;
write_file( "$tmp/fixtures/rsync.html", '<a href="rsync-3.9.9.tar.gz">old</a><a href="rsync-3.10.0.tar.gz">new</a><a href="rsync-99.0.0rc1.tar.gz">prerelease</a>' ) ;
write_file( "$tmp/fixtures/busybox.html", '<a href="busybox-1.38.1.tar.bz2">release</a>' ) ;
write_file( "$tmp/fixtures/openssl.html", q{<a href='https://example.test/openssl-4.1.1.tar.gz'>release</a><a href="openssl-5.0.0-beta1.tar.gz">beta</a>} ) ;
for my $branch (qw(v3.25 v3.26)) {
  for my $arch (qw(x86_64 aarch64)) {
    my $rev = $arch eq 'x86_64' ? 2 : 3 ;
    write_file( "$tmp/fixtures/APKINDEX", join( "\n\n", map {"P:$_->[0]\nV:$_->[1]\nA:$arch"} (
          [ 'openssh-server', "10.6_p2-r$rev" ], [ 'rsync', "3.5.2-r$rev" ], [ 'busybox', "1.38.1-r$rev" ], [ 'openssl', "3.5.10-r$rev" ]
    ) ) . "\n" ) ;
    is( system( 'tar', '-czf', "$tmp/fixtures/$branch-$arch.tar.gz", '-C', "$tmp/fixtures", 'APKINDEX' ), 0, 'creates package metadata fixture' ) ;
  }
}
write_file( "$tmp/bin/curl", <<'SH' ) ;
#!/bin/sh
while [ "$#" -gt 0 ]; do
  case "$1" in --output) out=$2; shift 2;; https://*) url=$1; shift;; *) shift;; esac
done
[ "${FIXTURE_FAIL:-}" != yes ] || exit 22
case "$url" in
  */releases.json) name=releases.json;;
  */OpenSSH/portable/) name=openssh.html;;
  */pub/rsync/) name=rsync.html;;
  */busybox.net/downloads/) name=busybox.html;;
  */openssl-library.org/source/) name=openssl.html;;
  */main/*/APKINDEX.tar.gz) arch=${url%/APKINDEX.tar.gz}; arch=${arch##*/}; branch=${url%/main/*}; branch=${branch##*/}; name=$branch-$arch.tar.gz;;
  *) exit 99;;
esac
cp "$FIXTURE_DIR/$name" "$out"
SH
chmod oct('0755'), "$tmp/bin/curl" or die $! ;
local $ENV{PATH} = "$tmp/bin:$ENV{PATH}" ; local $ENV{FIXTURE_DIR} = "$tmp/fixtures" ;
local $ENV{FIXTURE_FAIL} ; delete $ENV{FIXTURE_FAIL} ;
my $script = "$tmp/repo/tools/maintenance/check-updates.sh" ;

sub run_watch {
  my ($output) = @_ ;
  return system( 'sh', '-c', 'exec sh "$1" "$2" > "$3" 2>&1', 'dependency-watch-fixture', $script, $output, "$tmp/collector.log" ) ;
}

is( run_watch("$tmp/report with spaces"), 0, 'collects a complete report without network access' ) ;
my $report = decode_json( read_file("$tmp/report with spaces/report.json") ) ;
is( $report->{alpine}{latest_stable},                  '3.26.0',  'ignores Alpine prereleases' ) ;
is( $report->{alpine}{pins}{server}{latest_in_branch}, '3.25.10', 'orders patch versions numerically' ) ;
ok( $report->{alpine}{update_available}, 'reports a newer Alpine base' ) ;
is_deeply( [ map { $_->{upstream}{version} } @{ $report->{components} } ], [ '10.6p12', '3.10.0', '1.38.1', '4.1.1' ], 'finds upstream stable versions without signatures/prereleases' ) ;
my @packages = @{ $report->{components}[0]{packages} } ;
is( scalar @packages, 4, 'records both branches and architectures' ) ;
isnt( $packages[0]{version}, $packages[1]{version}, 'does not assume matching APK revisions across architectures' ) ;
like( read_file("$tmp/report with spaces/report.md"), qr/upstream.*not.*vulnerabilit/is, 'report explains the security interpretation limit' ) ;
{
  local $ENV{FIXTURE_FAIL} = 'yes' ;
  isnt( run_watch("$tmp/network-failure"), 0, 'fetch failure is not reported as success' ) ;
  ok( !-e "$tmp/network-failure/report.json", 'does not emit a successful report after fetch failure' ) ;
}
my $archive = "$tmp/fixtures/v3.25-aarch64.tar.gz" ;
my $saved   = read_file($archive) ;
make_path("$tmp/missing-package") ;
write_file( "$tmp/missing-package/APKINDEX", "P:rsync\nV:3.5.2-r0\n" ) ;
system( 'tar', '-czf', $archive, '-C', "$tmp/missing-package", 'APKINDEX' ) == 0 or die 'Cannot create missing-package fixture' ;
isnt( run_watch("$tmp/missing-package-report"), 0, 'missing critical APK fails explicitly' ) ;
ok( !-e "$tmp/missing-package-report/report.json", 'does not publish an incomplete package report' ) ;
write_file( $archive,                     $saved ) ;
write_file( "$tmp/fixtures/openssh.html", '<html>changed layout without releases</html>' ) ;
isnt( run_watch("$tmp/invalid-source"), 0, 'unrecognized upstream content fails explicitly' ) ;
write_file( "$tmp/fixtures/releases.json", '{broken json' ) ;
isnt( run_watch("$tmp/invalid-json"), 0, 'invalid release metadata fails explicitly' ) ;
done_testing ;
