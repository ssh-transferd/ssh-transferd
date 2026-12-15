use strict ;
use warnings ;
use Test::More ;
use File::Temp qw(tempdir) ;
use Cwd        qw(abs_path) ;
use JSON::PP ;
my $script = abs_path('tests/acceptance/ssh-transferd-acceptance.pl') ;
my $tmp    = tempdir( CLEANUP => 1 ) ;
mkdir "$tmp/bin" or die $! ;
sub write_file { my ( $path, $text ) = @_ ; open my $f, '>', $path or die $! ; print {$f} $text ; close $f or die $! ; }
write_file( "$tmp/bin/docker", <<'DOCKER' ) ;
#!/usr/bin/env perl
use JSON::PP;
open my $f,'>>',$ENV{COMMAND_LOG} or die $!; print {$f} join(' ',@ARGV),"\n"; close $f;
if ($ARGV[0] eq 'version') { print "Docker test daemon\n"; exit 0; }
if ($ARGV[0] eq 'info') { print "aarch64\n"; exit 0; }
if ($ARGV[0] eq 'image' && $ARGV[1] eq 'inspect') {
  exit 1 if $ENV{IMAGE_CASE} eq 'missing';
  print encode_json([{Id=>'sha256:'.('a'x64),Os=>$ENV{IMAGE_CASE} eq 'os'?'windows':'linux',Architecture=>$ENV{IMAGE_CASE} eq 'arch'?'amd64':'arm64',RepoDigests=>[],Config=>{Labels=>{}}}]); exit 0;
}
if ($ARGV[0] eq 'pull') { exit 0; }
if ($ARGV[0] eq 'buildx') { print encode_json({manifests=>[map {{platform=>{os=>'linux',architecture=>$_}}} qw(amd64 arm64)]}); exit 0; }
die "Unexpected Docker command: @ARGV";
DOCKER
write_file( "$tmp/bin/ssh",     "#!/bin/sh\necho OpenSSH_9.9 >&2\n" ) ;
write_file( "$tmp/bin/rsync",   "#!/bin/sh\necho 'rsync version 3.2.8'\n" ) ;
write_file( "$tmp/bin/openssl", "#!/bin/sh\necho OpenSSL\n" ) ;
chmod 0755, map {"$tmp/bin/$_"} qw(docker ssh rsync openssl) ;
local $ENV{PATH}        = "$tmp/bin:$ENV{PATH}" ;
local $ENV{COMMAND_LOG} = "$tmp/commands" ;

sub execute {
  my (@args) = @_ ;
  unlink "$tmp/commands" ;
  my $pid = fork() ; die $! unless defined $pid ;
  if ( !$pid ) { open STDOUT, '>', "$tmp/stdout" or die $! ; open STDERR, '>&', \*STDOUT or die $! ; exec $^X, $script, '--client', 'native', '--output-dir', $tmp, @args ; die $! ; }
  waitpid( $pid, 0 ) ; my $rc = $? >> 8 ;
  my $log = '' ; if ( open my $f, '<', "$tmp/commands" ) { local $/ ; $log = <$f> ; close $f ; }
  my @reports = sort glob "$tmp/ssh-transferd-acceptance-*/results.json" ;
  my $data ;
  if (@reports) { open my $f, '<', $reports[-1] or die $! ; local $/ ; $data = decode_json(<$f>) ; close $f ; }
  return ( $rc, $log, $data ) ;
}
for my $case (qw(present missing os arch)) {
  local $ENV{IMAGE_CASE} = $case ;
  my ( $rc, $log ) = execute( '--local-image', 'test:local', '--preflight-only' ) ;
  is( $rc, $case eq 'present' ? 0 : 1, "local $case result" ) ;
  unlike( $log, qr/^pull /m,   "local $case never pulls target" ) ;
  unlike( $log, qr/^buildx /m, "local $case never reads registry index" ) ;
}
local $ENV{IMAGE_CASE} = 'present' ;
my ( $rc, $log ) = execute( '--image', 'registry.example/test:1', '--preflight-only' ) ;
is( $rc, 0, 'registry preflight succeeds' ) ; like( $log, qr/^pull registry.example\/test:1$/m, 'registry mode still pulls' ) ;
for my $selector ( [ '--tag', '1' ], [ '--image', 'x:y' ], ['1'] ) {
  ($rc) = execute( '--local-image', 'test:local', @$selector, '--list-tests' ) ; is( $rc, 2, 'conflicting selector rejected' ) ;
}
( $rc, $log ) = execute( '--local-image', 'test:local', '--platform', 'linux/arm64', '--preflight-only' ) ; is( $rc, 0, 'explicit matching platform accepted' ) ;
( $rc, $log ) = execute( '--local-image', 'test:local', '--filter', '^IMG-02$' ) ; is( $rc, 0, 'explicit local index check is inapplicable' ) ; unlike( $log, qr/^buildx /m, 'inapplicable check never queries registry' ) ;
( $rc, $log ) = execute( '--local-image', 'test:local', '--client', 'docker', '--list-tests', '--suite', 'smoke' ) ;
is( $rc, 0, 'offline listing does not invoke Linux-only client launcher' ) ; is( $log, '', 'offline listing never contacts Docker' ) ;
write_file( "$tmp/failed.json", encode_json( { tests => [ { id => 'DATA-11-rsync-put-single', status => 'FAIL' } ] } ) ) ;
( $rc, $log ) = execute( '--local-image', 'test:local', '--failed-from', "$tmp/failed.json", '--list-tests' ) ;
is( $rc, 0, 'failed-from remains an offline selection' ) ;
done_testing ;
