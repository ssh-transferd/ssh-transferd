#!/usr/bin/env perl
use strict ;
use warnings ;
use File::Temp qw(tempdir tempfile) ;
use File::Path qw(make_path remove_tree) ;
use File::Copy qw(copy) ;
use File::Find () ;
use File::Spec ;
use File::Basename qw(dirname) ;
use Cwd            qw(abs_path getcwd) ;
use Getopt::Long   qw(GetOptions) ;
use POSIX          qw(:sys_wait_h setsid strftime) ;
use Time::HiRes    qw(time sleep) ;
use JSON::PP ;
use Digest::SHA qw(sha256_hex) ;
use IO::Handle ;
use IO::Socket::INET ;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC) ;

# Black-box acceptance tests. No non-core Perl modules or source checkout.
my $started_mono = clock_gettime(CLOCK_MONOTONIC) ;
my @launch_args  = @ARGV ;
my $client_mode  = "auto" ;
my $client_image = "ssh-transferd-acceptance:debian12" ;
my $repo         = 'ghcr.io/ssh-transferd/ssh-transferd' ;
my ( $local_image, $tag, $image, $platform, $keep, $timeout, $pull_timeout, $large_mib, $help, $openssl, $rsync, $previous, $max_size ) ;
( $timeout, $pull_timeout, $large_mib ) = ( 90, 900, 8 ) ;
my $resume_at_percent = 10 ;
my $storage           = "volume" ;
my ( $big_file, $pace, $suite, $gap, $cooldown, $filter, $failed_from, $output_dir, $verbose, $debug, $preflight, $list_tests, $no_color, $recovery_timeout, $archive_log ) ;
$pace = 'normal' ; $recovery_timeout = 90 ;
GetOptions( 'local-image=s' => \$local_image, 'client=s' => \$client_mode, 'tag=s' => \$tag, 'image=s' => \$image, 'platform=s' => \$platform,
  'keep-on-failure!' => \$keep, 'timeout=i'              => \$timeout,           'pull-timeout=i' => \$pull_timeout,
  'large-mib=i' => \$large_mib, 'resume-at-percent=i'    => \$resume_at_percent, 'max-size-mib=i' => \$max_size, 'openssl=s' => \$openssl, 'rsync=s' => \$rsync,
  'previous-image=s'          => \$previous, 'storage=s' => \$storage,           'big-file!'      => \$big_file, 'pace=s'    => \$pace,    'suite=s' => \$suite,
  'ssh-gap=f'                 => \$gap,      'auth-cooldown=f' => \$cooldown,    'penalty-recovery-timeout=i' => \$recovery_timeout,
  'filter=s'                  => \$filter,   'failed-from=s'   => \$failed_from, 'output-dir=s'               => \$output_dir,
  'verbose!'                  => \$verbose,  'debug!'          => \$debug,       'preflight-only'             => \$preflight, 'list-tests' => \$list_tests,
  'archive-log|archive-logs!' => \$archive_log,
  'no-color'                  => \$no_color, 'help|h' => \$help ) or do { warn "Use --help\n" ; exit 2 ; } ;
if ($help) { print <<'HELP'; exit 0 ; }
Usage: perl ssh-transferd-acceptance.pl [--tag TAG | TAG | --image REF]
  --local-image REF                  inspect local target only; never pull it
  --client auto|native|docker         auto: Linux with OpenSSH <9/missing uses Debian 12 client
  --platform linux/arm64|linux/amd64   optional Docker platform
  --keep-on-failure                   retain server and test storage on failure
  --storage volume|bind               persistent fixture backend (default volume); MOUNT tests always cover both
  --timeout 90                        timeout per command, seconds
  --pull-timeout 900                   timeout for docker pull, seconds
  --large-mib 8                        interrupted-transfer fixture size (4..1024 MiB)
  --resume-at-percent 10              interrupt rsync/SFTP at >= this percent (1..90)
  --max-size-mib 64                    regular size limit; full/stress default 256
  --openssl PATH                      OpenSSL supporting passwd -6
  --rsync PATH                        rsync 3.x client
  --previous-image REF                optional prior image for upgrade scenario
  --big-file                          opt in to 4 GiB + 1 byte round trips (3 protocols)
  --pace normal|slow|fast             normal: gap 1s, auth cooldown 8s; slow: 2s/15s
  --ssh-gap SECONDS                   minimum start-to-start interval (serial clients)
  --auth-cooldown SECONDS             pause after pre-authentication failure
  --penalty-recovery-timeout 90       maximum wait in dedicated penalty scenario
  --suite normal|security|stress|full|smoke
                                     normal default; full/stress default to 256 MiB
  --filter REGEX                      select IDs plus declared prerequisites
  --failed-from RESULTS.JSON          rerun FAIL/BLOCKED IDs plus prerequisites
  --output-dir DIRECTORY              existing parent for unique private run directory
  --archive-log                       timestamped .tar.gz of logs/reports in launch directory
  --verbose                           show blocked scenarios and each pacing delay
  --debug                             enable verbose SSH client diagnostics
  --preflight-only                    only client and image checks
  --list-tests                        list selected IDs without executing tests
  --no-color                          accepted; terminal output is always plain text
  V12: integrated Linux Docker client and monotonic elapsed time; same test catalog
Default: ghcr.io/ssh-transferd/ssh-transferd:latest; always docker pull.
Exit 0 = all executed tests pass; 1 = failure/blocked/cleanup/archive error; 2 = usage.
Reports and logs retained in a unique private temporary directory.
HELP
my $explicit_suite = defined $suite ;
$suite    //= ( $filter                                 || $failed_from       ? 'full' : 'normal' ) ;
$max_size //= ( ( $explicit_suite && $suite eq 'full' ) || $suite eq 'stress' ? 256    : 64 ) ;
my %paces = ( normal => [ 1, 8 ], slow => [ 2, 15 ], fast => [ 0, 0 ] ) ;
if ( $client_mode !~ /^(auto|native|docker)$/ || $storage !~ /^(volume|bind)$/ || !exists $paces{$pace} || $suite !~ /^(normal|security|stress|full|smoke)$/ || $recovery_timeout < 15 || $recovery_timeout > 600 ) { warn "Invalid client, storage, pace, suite or recovery timeout\n" ; exit 2 ; }
$gap //= $paces{$pace}[0] ; $cooldown //= $paces{$pace}[1] ;
if ( $gap < 0 || $cooldown < 0 || $gap > 60 || $cooldown > 600 || ( $preflight && ( $filter || $failed_from ) ) ) { warn "Invalid pacing or conflicting selection\n" ; exit 2 ; }
my $filter_re ; if ( defined $filter ) { $filter_re = eval {qr/$filter/} ; if ($@) { warn "Invalid filter regex: $@" ; exit 2 ; } }
my %failed_ids ;
if ( defined $failed_from ) { my $ok = eval { open my $f, '<', $failed_from or die $! ; local $/ ; my $data = JSON::PP->new->decode(<$f>) ; close $f ; die 'missing tests array' unless ref( $data->{tests} ) eq 'ARRAY' ; for my $t ( @{ $data->{tests} } ) { $failed_ids{ $t->{id} } = 1 if ( $t->{status} // '' ) =~ /^(FAIL|BLOCKED)$/ && ( $t->{id} // '' ) ne 'CLEANUP' ; } 1  } ; if ( !$ok ) { warn "Invalid --failed-from: $@\n" ; exit 2 ; } }
if ( defined($local_image) && ( defined($tag) || defined($image) || @ARGV ) ) { warn "--local-image conflicts with registry arguments\n" ; exit 2 ; }
if ( @ARGV == 1 && !defined($tag) && !defined($image) )                       { $tag = shift @ARGV ; }
if ( @ARGV || ( defined($tag) && defined($image) ) || $timeout < 5 || $pull_timeout < 5 || $large_mib < 4 || $large_mib > 1024 || $resume_at_percent < 1 || $resume_at_percent > 90 || $max_size < 1 || $max_size > 1024 || ( defined($platform) && $platform !~ m{^linux/(?:amd64|arm64)$} ) ) { warn "Invalid arguments; use --help\n" ; exit 2 ; }
$tag //= 'latest' ;
if ( $tag !~ /^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$/ ) { warn "Invalid tag\n" ; exit 2 ; }
$image //= $local_image // "$repo:$tag" ;
if ( $image =~ /^-/ || $image =~ /\s/ || ( defined($previous) && ( $previous =~ /^-/ || $previous =~ /\s/ ) ) ) { warn "Invalid image reference\n" ; exit 2 ; }
for my $path ( \$openssl, \$rsync ) { if ( defined $$path && $$path =~ m{/} && -x $$path ) { $$path = abs_path($$path) ; } }
umask 0077 ;
$| = 1 ;
if ( defined $output_dir && !-d $output_dir ) { warn "--output-dir must be an existing directory\n" ; exit 2 ; }
my $launch_dir = getcwd() ;
die "Cannot resolve launch directory\n" unless defined $launch_dir ;

# The client container uses the host daemon, not Docker-in-Docker. Re-exec
# before creating fixtures. No project files are sent in the build context.
sub launcher_error { warn "Client launcher: $_[0]\n" ; exit 2 ; }

sub launcher_capture {
  my @cmd = @_ ; my $pid = open( my $fh, '-|' ) ; return ( 127, '' ) unless defined $pid ;
  if ( !$pid ) { open STDERR, '>&', STDOUT or POSIX::_exit(127) ; exec { $cmd[0] } @cmd or POSIX::_exit(127) ; }
  local $/ ; my $out = <$fh> // '' ; close $fh ; return ( $?, $out ) ;
}

sub within_workdir {
  my ( $path, $base ) = @_ ; my $abs = abs_path($path) ;
  return defined($abs) && ( $abs eq $base || index( $abs, "$base/" ) == 0 ) ? $abs : undef ;
}

sub duration_text {
  my $cs = int( ( $_[0] // 0 ) * 100 + .5 ) ; $cs = 0 if $cs < 0 ;
  return sprintf( '%02d:%02d:%02d.%02d', int( $cs / 360000 ), int( $cs / 6000 ) % 60, int( $cs / 100 ) % 60, $cs % 100 ) ;
}
my $selected_client = 'native' ;

# --list-tests and --help are offline operations, even when Docker is requested.
if ( !$list_tests && $client_mode ne 'native' ) {
  if    ( $client_mode eq 'docker' ) { launcher_error('--client docker is supported on Linux only') unless $^O eq 'linux' ; $selected_client = 'docker' ; }
  elsif ( $^O eq 'linux' ) {
    my ( $rc, $v ) = launcher_capture( 'ssh', '-V' ) ;
    $selected_client = 'docker' if $rc || $v !~ /OpenSSH_(\d+)/ || $1 < 9 ;
  }
}
if ( $selected_client eq 'docker' ) {
  launcher_error('custom --openssl/--rsync paths require --client native') if defined($openssl) || defined($rsync) ;
  launcher_error('run from a dedicated working directory, not /')          if $launch_dir eq '/' ;
  my $workdir = abs_path($launch_dir) ; my $script = abs_path($0) ;
  launcher_error('cannot resolve script or working directory') unless defined($script) && -f $script && defined($workdir) ;
  launcher_error('comma or newline in a mounted path') if grep {/[,\r\n]/} ( $workdir, $script ) ;
  my $socket = '/var/run/docker.sock' ;
  launcher_error('local rootful Docker socket /var/run/docker.sock required') unless -S $socket ;
  my $endpoint ;
  if ( defined( $ENV{DOCKER_HOST} ) && length( $ENV{DOCKER_HOST} ) && !( defined( $ENV{DOCKER_CONTEXT} ) && length( $ENV{DOCKER_CONTEXT} ) ) ) { $endpoint = $ENV{DOCKER_HOST} ; }
  else { my ( $rc, $out ) = launcher_capture( 'docker', 'context', 'inspect', '--format', '{{.Endpoints.docker.Host}}' ) ; launcher_error("cannot inspect Docker context: $out") if $rc ; $endpoint = $out ; $endpoint =~ s/\s+$// ; }
  launcher_error("local Docker context required (got $endpoint)") unless $endpoint eq 'unix:///var/run/docker.sock' || $endpoint eq 'unix:///run/docker.sock' ;
  if ( !defined $output_dir ) { $output_dir = "$workdir/runs" ; if ( !-e $output_dir ) { mkdir( $output_dir, 0700 ) or launcher_error("mkdir $output_dir: $!") ; } }
  my $outdir = within_workdir( $output_dir, $workdir ) ;
  launcher_error('--output-dir must be an existing directory inside the working directory in Docker client mode') unless defined($outdir) && -d $outdir ;
  if ( defined $failed_from ) { launcher_error('--failed-from must be inside the working directory in Docker client mode') unless defined( within_workdir( $failed_from, $workdir ) ) ; }
  print "Client: Docker (Linux host; Debian 12 tools, OpenSSH 9+)\n" ;
  print "Client image: $client_image\n" ;
  my ( $rc, $version ) = launcher_capture( 'docker', 'version', '--format', '{{.Server.Version}}' ) ; launcher_error("Docker daemon unavailable: $version") if $rc ;
  my ( $inspect, $detail ) = launcher_capture( 'docker', 'image', 'inspect', $client_image, '--format', '{{.Id}}' ) ;

  if ($inspect) {
    print "Building missing client image (first launch only)...\n" ;
    my $ctx = tempdir( 'ssh-transferd-client-build-XXXXXXXX', TMPDIR => 1, CLEANUP => 0 ) ;
    my $df  = File::Spec->catfile( $ctx, 'Dockerfile' ) ;
    open my $fh, '>', $df or launcher_error("write $df: $!") ; print {$fh} <<'DOCKERFILE';
FROM docker:26.1.3-cli AS dockercli
FROM debian:bookworm-slim
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends perl openssh-client openssl rsync tar gzip coreutils ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=dockercli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=dockercli /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx
ENTRYPOINT ["perl"]
DOCKERFILE
    close $fh or launcher_error("close $df: $!") ;
    my $status = system( 'docker', 'build', '--pull', '-t', $client_image, $ctx ) ; remove_tree($ctx) ;
    if ( $status != 0 ) { warn "Client image build failed (status $status)\n" ; exit 1 ; }
  }

  # Preserve original argument syntax (including positional tag and --); append
  # authoritative overrides before a literal end-of-options marker.
  my @inner = @launch_args ; my $end = 0 ; $end++ while $end < @inner && $inner[$end] ne '--' ;
  splice @inner, $end, 0, '--client', 'native', '--output-dir', $outdir ;
  print "Client setup elapsed: " . duration_text( clock_gettime(CLOCK_MONOTONIC) - $started_mono ) . " (before test container launch)\n" ;
  print "WARNING: Docker socket access grants high privileges on the host.\n" ;
  exec 'docker', 'run', '--rm', '--network', 'host',
    '--mount',      "type=bind,src=$socket,dst=$socket",
    '--mount',      "type=bind,src=$workdir,dst=$workdir",
    '--mount',      "type=bind,src=$script,dst=/opt/ssh-transferd-acceptance.pl,readonly",
    '--workdir',    $workdir, '--env', "SSH_TRANSFERD_ACCEPTANCE_CLIENT_IMAGE=$client_image",
    '--entrypoint', 'perl', $client_image, '/opt/ssh-transferd-acceptance.pl', @inner
    or launcher_error("cannot execute docker run: $!") ;
}
my $source_revision ;
{
  my ( $rc, $revision ) = launcher_capture( 'git', '-C', dirname( abs_path($0) ), 'rev-parse', 'HEAD' ) ;
  $source_revision = $revision if !$rc && $revision =~ /^[a-f0-9]{40,64}\s*$/ ;
  chomp $source_revision if defined $source_revision ;
}
my $root = abs_path( tempdir( 'ssh-transferd-acceptance-XXXXXXXX', ( defined($output_dir) ? ( DIR => abs_path($output_dir) ) : ( TMPDIR => 1 ) ), CLEANUP => 0 ) ) ;
chdir $root or die $! ;
make_path(qw(logs config/keys keys secrets out fixtures)) ;

# File::Temp may generate underscores; preserve the complete unique suffix.
my ($run_id) = $root =~ /ssh-transferd-acceptance-([A-Za-z0-9_]{8})$/ ;
die "Cannot derive unique run ID\n" unless defined $run_id ;
$run_id = lc $run_id ;
my $project       = "ssh-transferd-test-$run_id" ;
my $container     = $project ;
my @platform_args = defined($platform) ? ( '--platform', $platform ) : () ;
my ( @containers, @volumes, @bind_dirs, @results, @tests, %users, %passwords, %meta ) ;
my @refusal_diagnostics ;
my $main_hk ;
my ( $active, $serial, $pinned, $image_id, $hostkey, $port, $ready, $interrupted ) = ( undef, 0 ) ;
my $phase = 'setup' ;
my ( $next_ssh, $penalty_wait_until ) = ( 0, 0 ) ;
my ( $pace_wait, $ssh_count )         = ( 0, 0 ) ;
my $log_level = $debug ? 'DEBUG2' : 'VERBOSE' ;
sub mono { clock_gettime(CLOCK_MONOTONIC)  }
sub auth_failure { my $d = shift ; return $d =~ /Permission denied \((?:publickey|password|keyboard-interactive)|Authentication failed|Too many authentication failures|No more authentication methods/i ; }
sub connection_failure { my $d = shift ;
  return 1 if $d =~ /kex_exchange_identification|ssh_exchange_identification|Connection (?:closed|reset) by (?:remote host|[0-9])|Connection refused|Connection timed out|Operation timed out|Network is unreachable|No route to host|Could not resolve hostname|Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED/i ;

  # rsync adds secondary protocol errors to a legitimate refusal (AUTH or forced command).
  return 0 if auth_failure($d) || $d =~ /Authenticated to |Only SFTP|Unknown module|module is read only/i ;
  return $d =~ /Broken pipe|did not see server greeting|error starting client-server protocol|connection unexpectedly closed/i ;
}
sub is_ssh_client { my $c = shift ; return $c =~ m{(?:^|/)(?:ssh|sftp|scp|rsync)$} || ( defined($rsync) && $c eq $rsync ) ; }
sub wait_ssh { my ( $bypass, $parallel ) = @_ ; return if $bypass ; my $end = $parallel ? $penalty_wait_until : ( $next_ssh > $penalty_wait_until ? $next_ssh : $penalty_wait_until ) ; my $n = $end - mono() ; if ( $n > 0 ) { logline( sprintf( 'PACE %s wait %.2fs', $phase, $n ) ) ; print sprintf( "  pacing: %.2fs\n", $n ) if $verbose ; my $start = mono() ; while ( !$interrupted && mono() < $end ) { my $left = $end - mono() ; sleep( $left > .25 ? .25 : $left ) if $left > 0 ; } $pace_wait += mono() - $start ; } die "Interrupted\n" if $interrupted ; $next_ssh = mono() + $gap ; }

$meta{harness_version} = "12.1" ; $meta{source_revision} = $source_revision ; $meta{image_source} = defined($local_image) ? "local"  : "registry" ;
$meta{client_mode}     = defined( $ENV{SSH_TRANSFERD_ACCEPTANCE_CLIENT_IMAGE} )                                           ? 'docker' : 'native' ;
$meta{client_image} = $ENV{SSH_TRANSFERD_ACCEPTANCE_CLIENT_IMAGE} ; $meta{storage} = $storage ; $meta{large_mib} = $large_mib ; $meta{resume_at_percent} = $resume_at_percent ; $meta{archive_log_requested} = $archive_log ? JSON::PP::true : JSON::PP::false ; $meta{suite} = $suite ; $meta{pace} = $pace ; $meta{ssh_gap_seconds} = $gap ; $meta{auth_cooldown_seconds} = $cooldown ; $meta{max_size_mib} = $max_size ; $meta{big_file} = $big_file ? JSON::PP::true : JSON::PP::false ; $meta{previous_image} = $previous ; $meta{requested_image} = $image ; $meta{platform_requested} = $platform ; $meta{run_id} = $run_id ;
print "Client execution: $meta{client_mode}\nImage: $image\nRun: $root\n" unless $list_tests ;
sub stamp  { strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime() )  }
sub writef { my ( $p, $s ) = @_ ; open my $f, '>:raw', $p or die "$p: $!\n" ; print {$f} $s ; close $f or die "$p: $!\n" ; }
sub readf  { my ($p) = @_ ; open my $f, '<:raw', $p or die "$p: $!\n" ; local $/ ; my $s = <$f> ; close $f ; return $s // '' ; }
sub random_bytes { my ($n) = @_ ; open my $f, '<:raw', '/dev/urandom' or die $! ; my $s = '' ; while ( length($s) < $n ) { my $r = read( $f, my $b, $n - length($s) ) ; die 'urandom failure' unless $r ; $s .= $b ; } close $f ; return $s ; }
sub random_file { my ( $name, $size ) = @_ ; open my $f, '>:raw', $name or die "$name: $!\n" ; while ( $size > 0 ) { my $n = $size > 1048576 ? 1048576 : $size ; print {$f} random_bytes($n) or die "write $name: $!\n" ; $size -= $n ; } close $f or die "$name: $!\n" ; }
sub token { unpack( 'H*', random_bytes( $_[0] // 12 ) )  }
sub quote { my $s = shift ; $s =~ s/'/'"'"'/g ; return "'$s'" ; }

# Scalar context is required: a successful regex capturing "0" is still true.
sub check ($$) { my ( $ok, $msg ) = @_ ; die "$msg\n" unless $ok ; }    ## no critic (Subroutines::ProhibitSubroutinePrototypes)
sub same { my ( $a, $b ) = @_ ; check( -f $a && -f $b, "Missing file for integrity check: $a / $b" ) ; open my $fa, '<:raw', $a or die $! ; open my $fb, '<:raw', $b or die $! ; my $ha = Digest::SHA->new(256)->addfile($fa)->hexdigest ; my $hb = Digest::SHA->new(256)->addfile($fb)->hexdigest ; check( $ha eq $hb, "SHA-256 differs: $a / $b" ) ; }
sub logline { open my $f, '>>', 'logs/commands.log' or die $! ; print {$f} stamp(), ' ', @_, "\n" ; close $f ; }

sub spawn {
  my ( $opts, @cmd ) = @_ ; my $is_ssh = is_ssh_client( $cmd[0] ) && !grep { $_ eq '--version' || $_ eq '-V' } @cmd ;
  if ($is_ssh) { wait_ssh( $opts->{unpaced}, $opts->{parallel} ) ; ++$ssh_count ; }
  my $base  = sprintf( 'logs/%s-%04d', $phase, ++$serial ) ;
  my $stdin = "$base.stdin" ; writef( $stdin, $opts->{input} // '' ) if exists $opts->{input} ;
  writef( "$base.stdout", '' ) ; writef( "$base.stderr", '' ) ;
  logline( "$base ", join( ' ', map { quote($_) } @cmd ) ) ;
  my ( $pipe_read, $pipe_write ) ;
  if ( $opts->{pipe_input} ) { pipe( $pipe_read, $pipe_write ) or die "pipe: $!\n" ; binmode $pipe_read ; binmode $pipe_write ; }
  my $pid = fork() ; die "fork: $!\n" unless defined $pid ;

  if ( !$pid ) {
    setsid() >= 0 or POSIX::_exit(125) ;
    if ( $opts->{pipe_input} ) { close $pipe_write ; open STDIN, '<&', $pipe_read or POSIX::_exit(125) ; close $pipe_read ; }
    else                       { open STDIN, '<', exists( $opts->{input} ) ? $stdin : '/dev/null' or POSIX::_exit(125) ; }
    open STDOUT, '>', "$base.stdout" or POSIX::_exit(125) ;
    open STDERR, '>', "$base.stderr" or POSIX::_exit(125) ;
    $ENV{LC_ALL}      = 'C' ; delete $ENV{SSH_AUTH_SOCK} ;
    $ENV{SSH_ASKPASS} = "$root/askpass" ; $ENV{SSH_ASKPASS_REQUIRE} = 'force' ; $ENV{DISPLAY} = 'ssh-transferd-test' ;
    if ( $opts->{env} ) { for my $k ( keys %{ $opts->{env} } ) { $ENV{$k} = $opts->{env}{$k} ; } }
    delete $ENV{TRANSFER_TEST_PASSWORD} ;
    $ENV{TRANSFER_TEST_PASSWORD} = $opts->{password} if defined $opts->{password} ;
    exec { $cmd[0] } @cmd or do { print STDERR "exec $cmd[0]: $!\n" ; POSIX::_exit(127) ; } ;
  }
  close $pipe_read if $opts->{pipe_input} ;
  $active->{$pid} = 1 ; return { command => [@cmd], pipe_write => $pipe_write, pid => $pid, base => $base, start => time, limit => $opts->{timeout} // $timeout, stdin => exists( $opts->{input} ) ? $stdin : undef, secret => $opts->{secret}, ssh => $is_ssh, unpaced => $opts->{unpaced}, start_mono => mono() } ;
}
sub stop_job { my ($j) = @_ ; kill 'TERM', -$j->{pid} ; kill 'TERM', $j->{pid} ; }

sub finish {
  my ($j) = @_ ; my ( $status, $timed ) ; my $pid = $j->{pid} ;
  while (1) { my $r = waitpid( $pid, WNOHANG ) ; if ( $r == $pid ) { $status = $? ; last ; } if ( $r == -1 ) { $status = 125 << 8 ; last ; }
    if ( time - $j->{start} > $j->{limit} || $interrupted ) { $timed = 1 ; stop_job($j) ; sleep .25 ; kill 'KILL', -$pid ; kill 'KILL', $pid ; waitpid( $pid, 0 ) ; $status = $? ; last ; } sleep .05 ;
  }
  delete $active->{$pid} ;
  unlink $j->{stdin} if $j->{secret} && defined $j->{stdin} ;
  my $rc = $timed ? 124 : ( $status & 127 ) ? 128 + ( $status & 127 ) : $status >> 8 ;
  logline( "$j->{base} exit=$rc duration=", sprintf( '%.2f', time - $j->{start} ) ) ;
  my $r = { command => $j->{command}, rc => $rc, out => readf("$j->{base}.stdout"), err => readf("$j->{base}.stderr"), base => $j->{base}, seconds => 0 + sprintf( '%.3f', mono() - $j->{start_mono} ) } ;
  if ( $j->{ssh} && !$j->{unpaced} && $rc && $cooldown > 0 ) { my $d = $r->{err} . $r->{out} ; my $pause = connection_failure($d) ? ( $cooldown > 20 ? $cooldown : 20 ) : auth_failure($d) ? $cooldown : 0 ;

    # Any unrecognised failed SSH client may have exited before authentication.
    $pause = $cooldown if !$pause && $d !~ /Authenticated to |Permission denied|read.only|Only SFTP|No such file|not a directory|administratively prohibited|forwarding failed|PTY allocation|Operation not permitted/i ;
    if ($pause) { my $until = mono() + $pause ; $penalty_wait_until = $until if $until > $penalty_wait_until ; logline("$j->{base} cooldown=${pause}s") ; } }
  return $r ;
}
sub run   { my ( $opts, @cmd ) = @_ ; finish( spawn( $opts, @cmd ) )  }
sub okcmd { my ( $opts, @cmd ) = @_ ; my $r = run( $opts, @cmd ) ; check( $r->{rc} == 0, "Command failed ($r->{rc}); $r->{base}.stderr" ) ; return $r->{out} ; }
sub denied { my ( $r, $regex, $auth_expected, $gate_expected ) = @_ ; my $d = $r->{out} . $r->{err} ; check( $r->{rc} > 0 && ( $r->{rc} < 124 || $r->{rc} == 255 || ( $gate_expected && $r->{rc} == 126 && $d =~ /Only SFTP, modern SCP and rsync daemon over SSH are allowed/i ) ), "Expected refusal, got exit $r->{rc}: $r->{base}" ) ;
  my $host_expected = defined($regex) && $d =~ /Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED/i && $d =~ $regex ;
  check( !connection_failure($d) || $host_expected, "Infrastructure/pre-authentication error is not an expected refusal: $r->{base}" ) ;
  check( !auth_failure($d)       || $auth_expected, "Authentication error is not an operation refusal: $r->{base}" ) ;
  my $expected = $regex // qr/Permission denied|read.only|Operation not permitted|No such file|not found|not a directory|not supported|Only SFTP|Unknown module|module .*not found|administratively prohibited|forwarding failed|request failed|invalid path|invalid argument|symlink has no referent|failed to set (?:permissions|times)|could not make way/i ;
  if ( $d !~ $expected && $phase =~ /^(?:RO-|MOUNT-)/ ) {

    # These cases only transfer synthetic data. Never collect stdin or secret fixtures.
    my $diagnostic = {
      phase               => $phase,    base                => $r->{base}, exit_code => $r->{rc},
      stdout_at_assertion => $r->{out}, stderr_at_assertion => $r->{err},
      observed_at         => stamp(),
      command             => $r->{command},
    } ;
    writef( "$r->{base}.refusal.json", JSON::PP->new->ascii->canonical->pretty->encode($diagnostic) ) ;
    push @refusal_diagnostics, $diagnostic ;
  }
  check( $d =~ $expected, "Unexpected refusal reason (exit=$r->{rc}): $r->{base}" ) ;
}

sub test          { my ( $id, $desc, $fn, $deps ) = @_ ; push @tests, [ $id, $desc, $fn, $deps // [] ] ; }
sub skip          { my ( $reason, $kind ) = @_ ; $kind //= 'OPTIONAL' ; die "SKIP[$kind]: $reason\n" ; }
sub skip_category { my $d = shift ; return $d =~ /^\[([A-Z_]+)\] / ? $1 : undef ; }
sub outcome { my ( $id, $desc, $state, $duration, $detail ) = @_ ; push @results, { id => $id, description => $desc, status => $state, ( $state eq 'FAIL' && $detail =~ /^(TIMEOUT|TRANSPORT|AUTHENTICATION|TRANSFER) failed/ ? ( failure_category => $1 ) : () ), seconds => 0 + sprintf( '%.2f', $duration ), detail => $detail, ( defined( skip_category($detail) ) ? ( skip_category => skip_category($detail) ) : () ) } ; printf "%-28s %-8s %7.2fs  %s%s\n", $id, $state, $duration, $desc, $detail ne '' ? " — $detail" : '' unless $state eq 'BLOCKED' && !$verbose ; }
sub xml { my $s = shift // '' ; $s =~ s/&/&amp;/g ; $s =~ s/</&lt;/g ; $s =~ s/>/&gt;/g ; $s =~ s/"/&quot;/g ; $s =~ s/[\x00-\x08\x0b\x0c\x0e-\x1f]//g ; return $s ; }
sub markdown { my $s = shift // '' ; $s =~ s/\|/\\|/g ; $s =~ s/[\r\n]+/ /g ; return $s ; }

sub report {
  my %count = map { $_ => 0 } qw(PASS FAIL SKIP BLOCKED) ; $count{ $_->{status} }++ for @results ;
  $meta{ssh_client_commands} = $ssh_count ; $meta{pacing_wait_seconds} = 0 + sprintf( "%.2f", $pace_wait ) ; $meta{finished_at} = stamp() ; $meta{elapsed_seconds} = 0 + sprintf( '%.2f', mono() - $started_mono ) ; $meta{counts} = \%count ; my %skip_counts ; for my $r (@results) { $skip_counts{ $r->{skip_category} // 'UNCLASSIFIED' }++ if $r->{status} eq 'SKIP' ; } $meta{skip_counts} = \%skip_counts ;
  writef( 'results.json', JSON::PP->new->ascii->canonical->pretty->encode( { metadata => \%meta, tests => \@results } ) ) ;
  my $md = "# ssh-transferd acceptance\n\nClient: `$meta{client_mode}`; elapsed through cleanup: " . duration_text( $meta{elapsed_seconds} ) . " (" . $meta{elapsed_seconds} . "s)\n\nSuite: `$suite`; storage: `$storage`; pacing: `$pace` (gap ${gap}s, auth cooldown ${cooldown}s); pacing wait: " . $meta{pacing_wait_seconds} . "s\n\nImage: `" . markdown($image) . "`\n\nResolved: `" . markdown( $pinned // 'unresolved' ) . "`\n\n" ;
  $md .= "Source: `$meta{image_source}`; architecture: `" . markdown( $meta{architecture} // "unresolved" ) . "`; registry digest: `" . markdown( $meta{registry_digest} // "unavailable" ) . "`\n\nExcluded IDs: " . join( ", ", @{ $meta{excluded_test_ids} // [] } ) . "\n\n" ;
  $md .= join( ' / ', map {"$_: $count{$_}"} qw(PASS FAIL SKIP BLOCKED) ) . "\n\n| ID | Status | Seconds | Test | Detail |\n|---|---|---:|---|---|\n" ;
  for my $r (@results) { $md .= '| ' . join( ' | ', map { markdown($_) } @$r{qw(id status seconds description detail)} ) . " |\n" ; } writef( 'results.md', $md ) ;
  my $j = '<?xml version="1.0" encoding="UTF-8"?>' . "\n" . '<testsuite name="ssh-transferd" tests="' . scalar(@results) . '" failures="' . $count{FAIL} . '" errors="' . $count{BLOCKED} . '" skipped="' . $count{SKIP} . '" time="' . $meta{elapsed_seconds} . '">' . "\n" ;

  for my $r (@results) { $j .= '<testcase classname="ssh-transferd" name="' . xml( $r->{id} . ' ' . $r->{description} ) . '" time="' . $r->{seconds} . '">' ; my $s = $r->{status} ; my $d = xml( $r->{detail} ) ; $j .= "<failure message=\"$d\"/>" if $s eq 'FAIL' ; $j .= "<error message=\"$d\"/>" if $s eq 'BLOCKED' ; $j .= "<skipped message=\"$d\"/>" if $s eq 'SKIP' ; $j .= "</testcase>\n" ; } writef( 'junit.xml', $j . "</testsuite>\n" ) ;
  return \%count ;
}

# Archive diagnostics only; never archive the whole retained test directory.
# Publish atomically using a same-directory hard link, without overwriting an existing archive.
sub archive_diagnostics {
  my ( $dir, $run, $id ) = @_ ;
  my $ts   = strftime( '%Y%m%d_%H%M%S', localtime() ) ;
  my $dest = File::Spec->catfile( $dir, "ssh-transferd-acceptance-${ts}-${id}.tar.gz" ) ;
  my $tmp ;
  my $ok = eval {
    my ( $fh, $path ) = tempfile( '.ssh-transferd-archive-XXXXXXXX', DIR => $dir, UNLINK => 0 ) ;
    $tmp = $path ; close $fh or die "close $tmp: $!\n" ;
    chmod 0600, $tmp or die "chmod $tmp: $!\n" ;
    my @members = ( 'logs', qw(results.md results.json junit.xml) ) ;
    for my $f (qw(image-inspect.json performance.json rsync-performance.json rsync-performance.md resume.json capacity.json mounts.json rsync-dns.json rsync-dns.md)) {
      push @members, $f if -f File::Spec->catfile( $run, $f ) ;
    }

    # The logs directory contains stdout/stderr and server captures; stdin dumps
    # are deliberately omitted because they can contain sensitive input.
    local $ENV{COPYFILE_DISABLE} = 1 ;    # prevent macOS AppleDouble metadata
    local $ENV{TAR_OPTIONS} ; delete $ENV{TAR_OPTIONS} ;
    my $rc = system( 'tar', '-czf', $tmp, '--exclude=*.stdin', '-C', $run, @members ) ;
    die "Cannot execute tar: $!\n" if $rc == -1 ;
    die "tar terminated by signal " . ( $rc & 127 ) . "\n" if $rc & 127 ;
    die "tar exited with code " .     ( $rc >> 8 ) . "\n"  if $rc != 0 ;
    die "tar produced an empty archive\n" unless -s $tmp ;
    link( $tmp, $dest ) or die "Cannot publish archive $dest: $!\n" ;
    1 ;
  } ;
  my $err = $@ ;
  if ( defined $tmp && -e $tmp ) { warn "Cannot remove temporary archive $tmp: $!\n" unless unlink $tmp ; }
  die $err unless $ok ;
  return $dest ;
}
sub docker            { splice @_, 1, 0, '--pull=never' if defined($local_image) && $_[0] eq 'run' ; okcmd( {}, 'docker', @_ ) ; }
sub docker_result     { splice @_, 1, 0, '--pull=never' if defined($local_image) && $_[0] eq 'run' ; run( {}, 'docker', @_ ) ; }
sub execute_container { docker( 'exec', $container, @_ )  }
sub vol               { my ($name) = @_ ; push @volumes, $name ; docker( 'volume', 'create', '--label', "ssh-transferd.test=$run_id", $name ) ; return $name ; }

# Only harness-created, unique, private directories are eligible as bind sources.
sub storage_create {
  my ( $name, $kind ) = @_ ; $kind //= $storage ;
  check( $name =~ /^\Q$project\E(?:-[a-zA-Z0-9_.-]+)?$/, 'Unsafe test storage name' ) ;
  check( $kind eq 'volume' || $kind eq 'bind',           'Invalid storage backend' ) ;
  return vol($name) if $kind eq 'volume' ;
  my $dir = "$root/storage/$name" ; check( $dir !~ /[:,\n]/, 'Bind source path contains unsupported separator' ) ;
  check( !-e $dir && !-l $dir, "Bind source already exists: $dir" ) ;
  make_path( $dir, { mode => oct("700") } ) ;

  # Check that the daemon sees exactly the newly created local directory. --mount
  # fails if absent on the daemon; unlike -v it never creates a missing source.
  my $probe = token(16) ; my $marker = "$dir/.acceptance-source" ; writef( $marker, "$probe\n" ) ;
  my $ok = eval { my $r = docker( 'run', '--rm', @platform_args, '--entrypoint', '/bin/sh', '--mount', "type=bind,src=$dir,dst=/probe,readonly", $pinned, '-ec', 'cat /probe/.acceptance-source' ) ; check( $r eq "$probe\n", 'Docker daemon does not see the local test bind source' ) ; 1 ; } ; my $err = $@ ;
  unlink $marker or die "Cannot remove bind source witness: $!\n" ;
  if ( !$ok ) { rmdir $dir ; die $err ; }
  push @bind_dirs, $dir ; return $dir ;
}

sub storage_mount {
  my ( $source, $dst, $mode ) = @_ ; $mode //= 'rw' ; check( $mode eq 'rw' || $mode eq 'ro', 'Invalid mount mode' ) ;
  if ( $source =~ m{^/} ) { check( scalar( grep { $_ eq $source } @bind_dirs ), "Unregistered bind source: $source" ) ; return ( '--mount', "type=bind,src=$source,dst=$dst" . ( $mode eq 'ro' ? ',readonly' : '' ) ) ; }
  check( scalar( grep { $_ eq $source } @volumes ), "Unregistered named volume: $source" ) ; return ( '-v', "$source:$dst:$mode" ) ;
}
sub new_container { my ($name) = @_ ; push @containers, $name unless grep { $_ eq $name } @containers ; }
sub make_key      { my ( $name, @opts ) = @_ ; okcmd( {}, 'ssh-keygen', '-q', @opts, '-N', '', '-f', "keys/$name" ) ; }
sub addkey { my ( $role, $key, $file ) = @_ ; my $d = "config/keys/$users{$role}{name}" ; make_path($d) ; copy( "keys/$key.pub", "$d/$file.pub" ) or die "copy key: $!\n" ; }
sub hash_password { my ($role) = @_ ; my $p = $passwords{$role} ; my $hash = okcmd( { input => "$p\n", secret => 1 }, $openssl, 'passwd', '-6', '-stdin' ) ; check( $hash =~ /^\$6\$[^\n]+\n?$/, 'OpenSSL passwd -6 unsupported' ) ; # hash output is sensitive: remove raw command stdout
  unlink sprintf( 'logs/%s-%04d.stdout', $phase, $serial ) ; writef( "secrets/$users{$role}{name}.hash", $hash ) ; }
sub mount_args { my @args = ( '-v', "$root/config:/config:ro", '-v', "$root/secrets:/run/secrets:ro", storage_mount( $main_hk, '/hostkeys' ) ) ; for my $r ( sort keys %users ) { my $u = $users{$r} ; push @args, storage_mount( $u->{volume}, "/jails/$u->{name}/data", $u->{mode} ) ; } return @args ; }
sub wait_ready { for ( 1 .. 40 ) { my $r = docker_result( 'exec', $container, 'sh', '-c', q{test -s /run/sshd/sshd.pid && grep -qiE ':0016[[:space:]]+[0-9a-f]+:[0-9a-f]+[[:space:]]+0a[[:space:]]' /proc/net/tcp /proc/net/tcp6} ) ; return if !$r->{rc} ; my $s = docker_result( 'inspect', '--format', '{{.State.Running}}', $container ) ; last if $s->{out} =~ /false/ ; sleep .5 ; } die "Server not ready; see Docker logs\n" ; }

sub configure_client {
  my $p  = docker( 'port', $container, '22/tcp' ) ; check( $p =~ /127\.0\.0\.1:(\d+)/, 'No loopback published SSH port' ) ; $port = $1 ;
  my $hk = execute_container( 'cat', '/hostkeys/ssh_host_ed25519_key.pub' ) ; $hk =~ s/\s+$// ;
  $hostkey //= $hk ; check( $hk eq $hostkey, 'Host key changed unexpectedly' ) ;
  writef( 'known_hosts', "[127.0.0.1]:$port $hostkey\n" ) ;
  writef( 'ssh_config', "Host *\n  HostName 127.0.0.1\n  Port $port\n  StrictHostKeyChecking yes\n  UserKnownHostsFile known_hosts\n  GlobalKnownHostsFile /dev/null\n  IdentitiesOnly yes\n  IdentityAgent none\n  ConnectTimeout 5\n  ServerAliveInterval 5\n  ServerAliveCountMax 2\n  NumberOfPasswordPrompts 1\n  KbdInteractiveAuthentication no\n  ControlMaster no\n  LogLevel $log_level\n" ) ;
}
sub start_server { new_container($container) ; docker( 'run', '-d', @platform_args, '--name', $container, '--label', "ssh-transferd.test=$run_id", '--security-opt', 'no-new-privileges:true', '-p', '127.0.0.1::22', mount_args(), $pinned ) ; wait_ready() ; configure_client() ; }
sub restart_server { docker( 'restart', $container ) ; wait_ready() ; configure_client() ; }

sub auth {
  my ( $role, $mode, $key, $pass ) = @_ ; $key //= $role ; $pass //= $passwords{$role} // 'invalid' ;
  my @a = ( '-F', 'ssh_config', '-o', 'BatchMode=' . ( $mode eq 'key' ? 'yes' : 'no' ) ) ;
  if ( $mode eq 'password' ) { push @a, '-o', 'PreferredAuthentications=password', '-o', 'PubkeyAuthentication=no' ; }
  elsif ( $mode eq 'keyboard' ) { push @a, '-o', 'PreferredAuthentications=keyboard-interactive', '-o', 'KbdInteractiveAuthentication=yes', '-o', 'PubkeyAuthentication=no' ; }
  else                          { push @a, '-i', "keys/$key", '-o', 'PreferredAuthentications=' . ( $mode eq 'key' ? 'publickey' : 'publickey,password' ) ; }
  return ( \@a, { password => $pass } ) ;
}
sub user { exists( $users{ $_[0] } ) ? $users{ $_[0] }{name} : $_[0]  }

sub transport {
  my ( $proto, $role, $mode, $direction, $local, $remote, $key, $pass, $extra ) = @_ ; my ( $a, $o ) = auth( $role, $mode, $key, $pass ) ; my $u = user($role) . '@127.0.0.1' ;
  if ( $proto eq 'sftp' ) {    # explicit BatchMode=no before -b enables askpass for password modes
    my $line = $direction eq 'get' ? qq{get "/data/$remote" "$local"} : qq{put "$local" "/data/$remote"} ;
    return run( { %$o, input => "$line\n" }, 'sftp', @$a, '-b', '-', $u ) ;
  }
  if ( $proto eq 'scp' ) { my @paths = $direction eq 'get' ? ( "$u:/data/$remote", $local ) : ( $local, "$u:/data/$remote" ) ; return run( $o, 'scp', @$a, @{ $extra // [] }, @paths ) ; }
  my @paths = $direction eq 'get' ? ( "$u\::data/$remote", $local ) : ( $local, "$u\::data/$remote" ) ;
  return run( $o, $rsync, '-rt', '-e', join( ' ', map { quote($_) } ( 'ssh', @$a ) ), @{ $extra // [] }, @paths ) ;
}
sub sftp_ops { my ( $role, $mode, $lines, $key, $pass ) = @_ ; my ( $a, $o ) = auth( $role, $mode, $key, $pass ) ; return run( { %$o, input => $lines }, 'sftp', @$a, '-b', '-', user($role) . '@127.0.0.1' ) ; }
sub success { my ($r) = @_ ; return if !$r->{rc} ; my $d = $r->{err} . $r->{out} ; my $kind = $r->{rc} == 124 ? 'TIMEOUT' : connection_failure($d) ? 'TRANSPORT' : auth_failure($d) ? 'AUTHENTICATION' : 'TRANSFER' ; die "$kind failed ($r->{rc}); $r->{base}.stderr\n" ; }
sub getcheck { my ( $p, $role, $mode, $remote, $expected, $key, $pass ) = @_ ; my $out = 'out/' . token(8) ; success( transport( $p, $role, $mode, 'get', $out, $remote, $key, $pass ) ) ; same( $expected, $out ) ; unlink $out ; }
sub putcheck { my ( $p, $role, $mode, $local, $remote, $key, $pass ) = @_ ; success( transport( $p, $role, $mode, 'put', $local, $remote, $key, $pass ) ) ; getcheck( $p, $role, $mode, $remote, $local, $key, $pass ) ; }
sub snapshot { my ($role) = @_ ; my $u = user($role) ; my $s = execute_container( 'sh', '-c', q{cd "$1" && { find . -exec stat -c '%n %a %u %g %s %Y' {} \; ; find . -type f -exec sha256sum {} \; ; } | sort}, 'sh', "/jails/$u/data" ) ; return $s ; }
sub unchanged     { my ( $role, $before ) = @_ ; check( snapshot($role) eq $before, 'Read-only storage changed' ) ; }
sub valid_modes   { my $r = shift ; return $r =~ /^k/ ? ('key') : $r =~ /^p/ ? ('password') : $r =~ /^o/ ? ( 'key', 'password' ) : ('both') ; }
sub expected_auth { my ( $r, $m ) = @_ ; return grep { $_ eq $m } valid_modes($r) ; }
sub refusal_auth { my $r = shift ; check( auth_failure( $r->{err} . $r->{out} ), "No explicit authentication refusal: $r->{base}" ) ; denied( $r, qr/Permission denied|Authentication failed|Too many authentication failures|No more authentication methods/i, 1 ) ; }
sub control_read { my ( $r, $m ) = @_ ; getcheck( 'rsync', $r, $m, 'private.txt', "fixtures/$r.private" ) ; }
sub which { my $n = shift ; return $n if $n =~ m{/} && -x $n ; for ( split /:/, $ENV{PATH} // '' ) { return "$_/$n" if -x "$_/$n" && !-d "$_/$n" ; } return ; }
my $json = JSON::PP->new ;
$SIG{INT} = sub { $interrupted = 130 ; } ; $SIG{TERM} = sub { $interrupted = 143 ; } ;
$active = {} ;

# Setup is itself reported, and downstream tests are BLOCKED if setup fails.
test( 'ENV-01', 'Client dependencies and Docker daemon', sub {
    for (qw(docker ssh ssh-keygen sftp scp)) { check( which($_), "Missing dependency: $_" ) ; }
    $rsync //= which('rsync') ; check( defined($rsync) && which($rsync), 'rsync not found' ) ;
    $openssl //= ( grep { -x $_ } qw(/opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl) )[0] // which('openssl') ; check( defined($openssl) && which($openssl), 'OpenSSL not found' ) ;
    my $v   = okcmd( {}, $rsync, '--version' ) ; check( $v                            =~ /version\s+3\./, 'rsync 3.x required (macOS: brew install rsync)' ) ;
    my $ssh = run( {}, 'ssh', '-V' ) ;           check( ( $ssh->{out} . $ssh->{err} ) =~ /OpenSSH_(\d+)/ && $1 >= 9, 'OpenSSH 9+ required' ) ;
    docker('version') ; okcmd( {}, $openssl, 'version' ) ;
} ) ;
test( 'IMG-01', 'Resolve target image and pin local image ID', sub {
    okcmd( { timeout => $pull_timeout }, 'docker', 'pull', @platform_args, $image ) unless defined $local_image ;
    my $i = $json->decode( docker( 'image', 'inspect', $image ) )->[0] ; $image_id = $i->{Id} ; check( $image_id =~ /^sha256:[a-f0-9]{64}$/, 'Invalid image ID' ) ;
    $meta{image_source} = defined($local_image) ? 'local' : 'registry' ; $meta{requested_image} = $image ;
    $pinned = $image_id ; $meta{image_id} = $image_id ; $meta{repo_digests} = $i->{RepoDigests} ; $meta{architecture} = $i->{Architecture} ; $meta{os} = $i->{Os} ; $meta{labels} = $i->{Config}{Labels} ;
    check( $i->{Os} eq 'linux', 'Non-Linux image' ) ; check( $i->{Architecture} =~ /^(amd64|arm64)$/, 'Unsupported architecture' ) ;
    if ( defined($local_image) && !defined($platform) ) { my $arch = docker( 'info', '--format', '{{.Architecture}}' ) ; $arch =~ s/\s+$// ; $arch = 'amd64' if $arch eq 'x86_64' ; $arch = 'arm64' if $arch eq 'aarch64' ; check( $i->{Architecture} eq $arch, 'Local image architecture differs from daemon; specify --platform explicitly' ) ; } if ($platform) { check( $platform eq "linux/$i->{Architecture}", 'Wrong architecture' ) ; }
    $meta{registry_digest} = defined($local_image) ? undef : ( $i->{RepoDigests}[0] // undef ) ;
    writef( 'image-inspect.json', $json->pretty->encode($i) ) ;
}, ['ENV-01'] ) ;
test( 'IMG-02', 'Published manifest advertises AMD64 and ARM64', sub {
    skip( 'Registry index check is not applicable to a local image', 'NOT_APPLICABLE' ) if defined $local_image ;
    my $r = run( { timeout => $pull_timeout }, 'docker', 'buildx', 'imagetools', 'inspect', '--raw', ( $meta{repo_digests}[0] // $image ) ) ; skip( 'buildx/registry manifest unavailable', 'ENVIRONMENT' ) if $r->{rc} ; my $m = $json->decode( $r->{out} ) ; my %a = map { ( $_->{platform}{os} // '' ) . '/' . ( $_->{platform}{architecture} // '' ) => 1 } @{ $m->{manifests} // [] } ; check( $a{'linux/amd64'} && $a{'linux/arm64'}, 'Missing linux/amd64 or linux/arm64 manifest' ) ;
}, ['IMG-01'] ) ;
test( 'FIX-01', 'Generate eight accounts, keys, random passwords and persistent storage', sub {
    my $uid = 10000 ; my @lines = ( '# generated acceptance fixture', '' ) ;
    for my $r (qw(krw kro prw pro orw oro arw aro)) {
      my $name = "t${r}_" . token(5) ; my $mode = $r =~ /rw$/ ? 'rw' : 'ro' ; my $auth = $r =~ /^k/ ? 'key' : $r =~ /^p/ ? 'password' : $r =~ /^o/ ? 'key-or-password' : 'key-and-password' ; ++$uid ;
      $users{$r} = { name => $name, uid => $uid, mode => $mode, auth => $auth, volume => storage_create("$project-$r") } ; push @lines, join( ':', $name, $uid, $uid, $mode, ( $r eq 'krw' ? () : $auth ) ) ;
      make_key( $r, '-t', 'ed25519' ) ; addkey( $r, $r, 'workstation' ) unless $auth eq 'password' ;
      if ( $auth ne 'key' ) { $passwords{$r} = token(24) ; hash_password($r) ; }
      my $payload = "private $name " . token(16) . "\n" ; writef( "fixtures/$r.private", $payload ) ;
      docker( 'run', '--rm', @platform_args, '--entrypoint', '/bin/sh', storage_mount( $users{$r}{volume}, '/init' ), $pinned, '-c', q{printf '%s\n' "$1" > /init/private.txt; mkdir /init/empty; chown "$2:$2" /init /init/private.txt /init/empty; chmod 0700 /init /init/empty; chmod 0600 /init/private.txt}, 'sh', substr( $payload, 0, -1 ), $uid ) ;
    }
    writef( 'config/users.conf', join( "\n", @lines ) . "\n" ) ;
    make_key( 'extra', '-t', 'ed25519' ) ; make_key( 'foreign', '-t', 'ed25519' ) ; make_key( 'rsa', '-t', 'rsa', '-b', '3072' ) ; make_key( 'ecdsa', '-t', 'ecdsa', '-b', '256' ) ;
    addkey( 'krw', 'extra', 'extra' ) ; addkey( 'krw', 'krw', 'duplicate' ) ; addkey( 'kro', 'krw', 'shared' ) ;
    writef( 'config/keys/' . user('krw') . '/multiple.pub', "# two keys\n\n" . readf('keys/rsa.pub') . readf('keys/ecdsa.pub') ) ;
    $main_hk = storage_create("$project-hostkeys") ; writef( 'fixtures/payload', random_bytes(65536) ) ; writef( 'fixtures/empty', '' ) ; writef( 'fixtures/one', 'x' ) ; writef( 'fixtures/text', "hello\nworld\n" ) ; random_file( 'fixtures/large', $large_mib * 1024 * 1024 ) ;
    writef( 'accounts.json', $json->pretty->encode( \%users ) ) ;
    writef( 'askpass', "#!/bin/sh\nprintf '%s\\n' \"\${TRANSFER_TEST_PASSWORD-}\"\n" ) ; chmod 0700, 'askpass' ;
}, ['IMG-01'] ) ;
test( 'IMG-04', 'Start container on unique loopback port and trust host key via Docker', sub { start_server() ; $ready = 1 ; $meta{port} = $port ; $meta{host_public_key} = $hostkey ; }, ['FIX-01'] ) ;
my @base = ('IMG-04') ;

# Configuration-negative instances use dedicated config and host-key volume; never mutate running server.
sub bad_config {
  my ( $label, $content, $keycase, $hashcase, $mountcase, $pattern ) = @_ ; my $d = "bad-$label" ; make_path( "$d/keys/" . user('krw'), "$d/secrets" ) ; writef( "$d/users.conf", $content ) ;
  my $u = user('krw') ; copy( 'keys/krw.pub', "$d/keys/$u/key.pub" ) or die $! unless $keycase eq 'missing' ;
  writef( "$d/keys/$u/key.pub", "invalid key\n" ) if $keycase eq 'invalid' ; copy( 'keys/krw', "$d/keys/$u/key.pub" ) or die $! if $keycase eq 'private' ;
  writef( "$d/keys/$u/key.pub", 'command="id" ' . readf('keys/krw.pub') ) if $keycase eq 'options' ;
  writef( "$d/secrets/$u.hash", "invalid\n" )                             if $hashcase eq 'invalid' ;
  my $name = "$project-bad-$label" ; new_container($name) ; my $hv = storage_create("$name-hk") ; my @args = ( '-v', "$root/$d:/config:" . ( $mountcase eq 'config-rw' ? 'rw' : 'ro' ), '-v', "$root/$d/secrets:/run/secrets:ro", storage_mount( $hv, '/hostkeys', ( $mountcase eq 'host-ro' ? 'ro' : 'rw' ) ) ) ;
  push @args, storage_mount( $users{krw}{volume}, "/jails/$u/data", ( $mountcase eq 'data-ro' ? 'ro' : 'rw' ) ) unless $mountcase eq 'missing-data' ;
  docker( 'run', '-d', @platform_args, '--name', $name, @args, $pinned ) ;
  my $r = run( { timeout => 15 }, 'docker', 'wait', $name ) ; check( $r->{rc} == 0 && $r->{out} =~ /^\s*[1-9]\d*\s*$/, 'Invalid configuration did not exit nonzero' ) ; my $l = docker_result( 'logs', $name ) ; check( ( $l->{out} . $l->{err} ) =~ $pattern, 'Unexpected startup error' ) ; docker( 'rm', '-f', $name ) ; @containers = grep { $_ ne $name } @containers ;
}
sub single_line { my ($auth) = @_ ; join( ':', user('krw'), $users{krw}{uid}, $users{krw}{uid}, 'rw', $auth // 'key' ) . "\n" ; }
my @cfg = (
  [ 'CFG-02a', 'Duplicate name',              sub { single_line() . single_line()  },                             'ok', 'none', 'ok', qr/Invalid users.conf/ ],
  [ 'CFG-02b', 'Duplicate UID',               sub { single_line() . "another:$users{krw}{uid}:25001:rw:key\n"  }, 'ok', 'none', 'ok', qr/Invalid users.conf/ ],
  [ 'CFG-02c', 'Duplicate GID',               sub { single_line() . "another:25001:$users{krw}{uid}:rw:key\n"  }, 'ok', 'none', 'ok', qr/Invalid users.conf/ ],
  [ 'CFG-02d', 'UID outside range',           sub {"bad:1:10001:rw:key\n"},                                       'ok', 'none', 'ok', qr/Invalid users.conf/ ],
  [ 'CFG-03a', 'Invalid uppercase username',  sub {"Bad:20001:20001:rw:key\n"},                                   'ok', 'none', 'ok', qr/Invalid users.conf/ ],
  [ 'CFG-03b', 'Invalid access mode',         sub { single_line() =~ s/:rw:/:bad:/r  },                           'ok', 'none', 'ok', qr/Invalid users.conf/ ],
  [ 'CFG-03c', 'Invalid authentication mode', sub { single_line('bad')  },                                        'ok', 'none', 'ok', qr/Invalid users.conf/ ],
  [ 'CFG-03d', 'Extra field',                 sub { single_line() =~ s/\n/:extra\n/r  },                          'ok', 'none', 'ok', qr/Invalid users.conf/ ],
  [ 'CFG-04a', 'Missing public key',                sub { single_line()  },           'missing', 'none',    'ok',        qr/public key/i ],
  [ 'CFG-04b', 'Invalid public key',                sub { single_line()  },           'invalid', 'none',    'ok',        qr/public key/i ],
  [ 'CFG-04c', 'Private key input rejected',        sub { single_line()  },           'private', 'none',    'ok',        qr/public key/i ],
  [ 'CFG-04d', 'Authorized_keys options rejected',  sub { single_line()  },           'options', 'none',    'ok',        qr/public key/i ],
  [ 'CFG-05a', 'Missing password hash',             sub { single_line('password')  }, 'ok',      'none',    'ok',        qr/Missing password hash/ ],
  [ 'CFG-05b', 'Invalid password hash',             sub { single_line('password')  }, 'ok',      'invalid', 'ok',        qr/Invalid SHA-512/ ],
  [ 'CFG-06a', 'Missing data mount',                sub { single_line()  },           'ok',      'none', 'missing-data', qr/Missing data volume|Mount .*mode/ ],
  [ 'CFG-06b', 'Inconsistent data mount mode',      sub { single_line()  },           'ok',      'none', 'data-ro',      qr/Mount .*mode/ ],
  [ 'CFG-06c', 'Writable config rejected',          sub { single_line()  },           'ok',      'none', 'config-rw',    qr/read-only mount/ ],
  [ 'CFG-07',  'Read-only host key mount rejected', sub { single_line()  },           'ok',      'none', 'host-ro',      qr/persistent writable/ ] ) ;
for my $c (@cfg) { my ( $id, $desc, $fn, @args ) = @$c ; test( $id, $desc, sub { bad_config( lc($id), $fn->(), @args )  }, ['FIX-01'] ) ; }
test( 'CFG-01', 'Comments, blank lines and default key authentication', sub { control_read( 'krw', 'key' )  }, \@base ) ;
test( 'CFG-08', 'Existing private file owner and mode preserved', sub { for my $r ( sort keys %users ) { my $u = $users{$r} ; my $s = execute_container( 'stat', '-c', '%u:%g:%a', "/jails/$u->{name}/data/private.txt" ) ; check( $s =~ /^$u->{uid}:$u->{uid}:600\s*$/, "Unexpected ownership/mode for $r" ) ; } }, \@base ) ;

# Authentication: each account x each mode x each protocol; read byte-identical file.
for my $r (qw(krw kro prw pro orw oro arw aro)) {
  for my $m (qw(key password both)) { for my $p (qw(sftp scp rsync)) {

      # Both mode offers key then password; on OR/key/password it may succeed with only one.
      my $expect = ( $m eq 'both' ) ? 1 : scalar( expected_auth( $r, $m ) ) ;
      test( "AUTH-01-$r-$m-$p", "$r $m $p: " . ( $expect ? 'allow' : 'deny' ), sub { my $out = 'out/' . token(8) ; my $x = transport( $p, $r, $m, 'get', $out, 'private.txt' ) ; if ($expect) { success($x) ; same( "fixtures/$r.private", $out )  } else { refusal_auth($x) ; check( !-s $out, 'Unexpected downloaded bytes' )  } }, \@base ) ;
  } }
  for my $m ( valid_modes($r) ) { for my $p (qw(sftp scp rsync)) {
      if ( $r =~ /rw$/ ) { test( "RW-$r-$m-$p", "Upload/download $r $m $p", sub { putcheck( $p, $r, $m, 'fixtures/payload', "rw-$m-$p" ) ; putcheck( $p, $r, $m, 'fixtures/text', "rw-$m-$p" ) ; }, \@base ) ; }
      else { test( "RO-$r-$m-$p", "RO new file and overwrite denied ($r $m $p)", sub { control_read( $r, $m ) ; my $b = snapshot($r) ; denied( transport( $p, $r, $m, 'put', 'fixtures/payload', 'forbidden' ) ) ; denied( transport( $p, $r, $m, 'put', 'fixtures/payload', 'private.txt' ) ) ; unchanged( $r, $b ) ; getcheck( $p, $r, $m, 'private.txt', "fixtures/$r.private" ) ; }, \@base ) ; }
  } }
}
for my $r (qw(krw kro prw pro orw oro arw aro)) {
  for my $m ( valid_modes($r) ) { test( "AUTH-07-$r-$m", "Wrong credentials $r $m", sub { my $k = 'foreign' ; my $p = 'invalid-' . token(12) ; refusal_auth( transport( 'rsync', $r, $m, 'get', 'out/' . token(8), 'private.txt', $k, $p ) ) ; }, \@base ) ; }
}
test( 'AUTH-02', 'Unknown user, root, empty password and keyboard-interactive denied', sub { for my $r ( 'root', 'unknown_' . token(5) ) { refusal_auth( transport( 'rsync', $r, 'key', 'get', 'out/' . token(8), 'private.txt', 'krw' ) ) ; } refusal_auth( transport( 'rsync', 'prw', 'password', 'get', 'out/' . token(8), 'private.txt', undef, '' ) ) ; refusal_auth( transport( 'rsync', 'prw', 'keyboard', 'get', 'out/' . token(8), 'private.txt' ) ) ; }, \@base ) ;
test( 'AUTH-03', 'RSA and ECDSA public keys', sub { for (qw(rsa ecdsa)) { getcheck( 'rsync', 'krw', 'key', 'private.txt', 'fixtures/krw.private', $_ )  } }, \@base ) ;
test( 'AUTH-04', 'Second independent key', sub { getcheck( 'sftp', 'krw', 'key', 'private.txt', 'fixtures/krw.private', 'extra' )  }, \@base ) ;
test( 'AUTH-05', 'Same key for RW and RO accounts, distinct bytes and rights', sub { getcheck( 'rsync', 'krw', 'key', 'private.txt', 'fixtures/krw.private', 'krw' ) ; getcheck( 'rsync', 'kro', 'key', 'private.txt', 'fixtures/kro.private', 'krw' ) ; my $b = snapshot('kro') ; denied( transport( 'rsync', 'kro', 'key', 'put', 'fixtures/payload', 'shared-forbidden', 'krw' ) ) ; unchanged( 'kro', $b ) ; }, \@base ) ;
test( 'AUTH-06', 'Duplicate keys, multiline public-key file, sources unchanged', sub { getcheck( 'rsync', 'krw', 'key', 'private.txt', 'fixtures/krw.private' ) ; same( 'keys/krw.pub', 'config/keys/' . user('krw') . '/duplicate.pub' ) ; check( readf( 'config/keys/' . user('krw') . '/multiple.pub' ) eq "# two keys\n\n" . readf('keys/rsa.pub') . readf('keys/ecdsa.pub'), 'Multiline source mutated' ) ; }, \@base ) ;
test( 'AUTH-07-cross', 'Crossed key/password refused for AND authentication', sub { refusal_auth( transport( 'rsync', 'arw', 'both', 'get', 'out/' . token(8), 'private.txt', 'arw', $passwords{aro} ) ) ; refusal_auth( transport( 'rsync', 'arw', 'both', 'get', 'out/' . token(8), 'private.txt', 'aro', $passwords{arw} ) ) ; }, \@base ) ;
test( 'RW-01', 'SFTP mkdir, listing, rename, chmod, removal', sub { success( sftp_ops( 'krw', 'key', "mkdir /data/work\nput fixtures/payload /data/work/a\nls /data/work\nrename /data/work/a /data/work/b\nchmod 0640 /data/work/b\n" ) ) ; getcheck( 'sftp', 'krw', 'key', 'work/b', 'fixtures/payload' ) ; my $s = execute_container( 'stat', '-c', '%a', "/jails/" . user('krw') . '/data/work/b' ) ; check( $s =~ /^640\s*$/, 'chmod did not apply' ) ; success( sftp_ops( 'krw', 'key', "rm /data/work/b\nrmdir /data/work\n" ) ) ; check( docker_result( 'exec', $container, 'test', '!', '-e', '/jails/' . user('krw') . '/data/work' )->{rc} == 0, 'Directory survived removal' ) ; }, \@base ) ;
test( 'RW-02', 'SCP recursive tree round trip', sub { make_path('fixtures/tree/nested/empty') ; writef( 'fixtures/tree/nested/a', 'tree-data' ) ; success( transport( 'scp', 'krw', 'key', 'put', 'fixtures/tree', 'scp-tree', undef, undef, ['-r'] ) ) ; my $dst = 'out/scp-tree' ; success( transport( 'scp', 'krw', 'key', 'get', $dst, 'scp-tree', undef, undef, ['-r'] ) ) ; same( 'fixtures/tree/nested/a', "$dst/nested/a" ) ; check( -d "$dst/nested/empty", 'Empty directory missing' ) ; }, \@base ) ;
test( 'RW-03', 'rsync module listing and listing data', sub { my ( $a, $o ) = auth( 'krw', 'key' ) ; my $r = run( $o, $rsync, '-e', join( ' ', map { quote($_) } ( 'ssh', @$a ) ), user('krw') . '@127.0.0.1::' ) ; success($r) ; check( $r->{out} =~ /^data\b/m, 'data module missing' ) ; my $l = run( $o, $rsync, '--list-only', '-e', join( ' ', map { quote($_) } ( 'ssh', @$a ) ), user('krw') . '@127.0.0.1::data/' ) ; success($l) ; check( $l->{out} =~ /private\.txt/, 'private.txt missing from listing' ) ; }, \@base ) ;
test( 'RW-05', 'rsync incremental sync and --delete in a dedicated directory', sub { make_path('fixtures/sync') ; writef( 'fixtures/sync/a', 'initial' ) ; writef( 'fixtures/sync/b', 'delete me' ) ; success( transport( 'rsync', 'krw', 'key', 'put', 'fixtures/sync/', 'sync/', undef, undef, [] ) ) ; unlink 'fixtures/sync/b' ; writef( 'fixtures/sync/a', 'updated longer' ) ; success( transport( 'rsync', 'krw', 'key', 'put', 'fixtures/sync/', 'sync/', undef, undef, ['--delete'] ) ) ; getcheck( 'rsync', 'krw', 'key', 'sync/a', 'fixtures/sync/a' ) ; check( docker_result( 'exec', $container, 'test', '!', '-e', '/jails/' . user('krw') . '/data/sync/b' )->{rc} == 0, '--delete did not remove b' ) ; }, \@base ) ;

for my $r (qw(kro pro oro aro)) { for my $m ( valid_modes($r) ) {
    for my $op ( [ 'mkdir', 'mkdir /data/forbidden-dir' ], [ 'rmdir', 'rmdir /data/empty' ], [ 'rm', 'rm /data/private.txt' ], [ 'rename', 'rename /data/private.txt /data/renamed' ], [ 'chmod', 'chmod 0777 /data/private.txt' ], [ 'chown', 'chown 0 /data/private.txt' ], [ 'chgrp', 'chgrp 0 /data/private.txt' ], [ 'symlink', 'ln -s /data/private.txt /data/new-link' ], [ 'hardlink', 'ln /data/private.txt /data/new-hardlink' ] ) {
      my ( $name, $line ) = @$op ; test( "RO-03-$r-$m-$name", "RO $r $m $name denied", sub { control_read( $r, $m ) ; my $b = snapshot($r) ; my $res = sftp_ops( $r, $m, "$line\n" ) ;
          if ( $name eq 'hardlink' && $res->{err} =~ /Server does not support hardlink\@openssh\.com extension/ ) { denied( $res, qr/Server does not support hardlink\@openssh\.com extension/i ) ; }
          else { denied($res) ; } unchanged( $r, $b ) ; }, \@base ) ;
    }
    test( "RO-04-$r-$m", "RO rsync --delete and metadata denied ($r $m)", sub { control_read( $r, $m ) ; my $b = snapshot($r) ; make_path('fixtures/empty-dir') ; denied( transport( 'rsync', $r, $m, 'put', 'fixtures/empty-dir/', '', undef, undef, [ '--delete', '-p' ] ) ) ; unchanged( $r, $b ) ; }, \@base ) ;
    test( "RO-05-$r-$m", "RO repeated write attempts leave no changes ($r $m)", sub { control_read( $r, $m ) ; my $b = snapshot($r) ; for ( 1 .. 3 ) { denied( transport( 'rsync', $r, $m, 'put', 'fixtures/payload', "repeat-$_" ) ) ; } unchanged( $r, $b ) ; }, \@base ) ;
} }
for my $r (qw(kro pro oro aro)) { for my $m ( valid_modes($r) ) { test( "RO-01-list-$r-$m", "RO SFTP and rsync listing ($r $m)", sub { my $s = sftp_ops( $r, $m, "ls /data\n" ) ; success($s) ; check( $s->{out} =~ /private\.txt/, 'SFTP listing missing file' ) ; my ( $a, $o ) = auth( $r, $m ) ; my $l = run( $o, $rsync, '--list-only', '-e', join( ' ', map { quote($_) } ( 'ssh', @$a ) ), user($r) . '@127.0.0.1::data/' ) ; success($l) ; check( $l->{out} =~ /private\.txt/, 'rsync listing missing file' ) ; }, \@base ) ; } }
for my $f (qw(empty one text payload large)) { for my $p (qw(sftp scp rsync)) { test( "DATA-01-$f-$p", "Transfer $f via $p; verify SHA-256", sub { putcheck( $p, 'krw', 'key', "fixtures/$f", "size-$f-$p" )  }, \@base ) ; } }
for my $size ( 1, 64, 256 ) { for my $p (qw(sftp scp rsync)) { test( "DATA-01-${size}MiB-$p", "Transfer ${size} MiB via $p; verify SHA-256", sub { skip("Size exceeds --max-size-mib=$max_size") if $size > $max_size ; my $f = "fixtures/${size}MiB" ; random_file( $f, $size * 1024 * 1024 ) unless -f $f ; putcheck( $p, 'krw', 'key', $f, "size-${size}MiB-$p" ) ; success( sftp_ops( 'krw', 'key', "rm /data/size-${size}MiB-$p\n" ) ) ; }, \@base ) ; } }
test( 'DATA-02', 'Tree with 250 files, nested directories, empty directories', sub { make_path('fixtures/many/nested/empty') ; for ( 1 .. 250 ) { writef( "fixtures/many/nested/f$_", random_bytes(128) ) ; } success( transport( 'rsync', 'krw', 'key', 'put', 'fixtures/many/', 'many/' ) ) ; make_path('out/many') ; success( transport( 'rsync', 'krw', 'key', 'get', 'out/many/', 'many/' ) ) ; for ( 1 .. 250 ) { same( "fixtures/many/nested/f$_", "out/many/nested/f$_" ) ; } check( -d 'out/many/nested/empty', 'Empty directory missing' ) ; }, \@base ) ;
for my $p (qw(sftp scp rsync)) { test( "DATA-03-$p", "Spaces, UTF-8 accents, hidden filename ($p)", sub { for my $n ( 'with space.txt', "caf\xc3\xa9.txt", '.hidden' ) { putcheck( $p, 'krw', 'key', 'fixtures/text', "$p-$n" ) ; } }, \@base ) ; }
for my $up (qw(sftp scp rsync)) { for my $down (qw(sftp scp rsync)) { test( "DATA-04-$up-$down", "Interoperability $up -> $down", sub { my $n = "interop-$up-$down" ; success( transport( $up, 'krw', 'key', 'put', 'fixtures/payload', $n ) ) ; getcheck( $down, 'krw', 'key', $n, 'fixtures/payload' ) ; }, \@base ) ; } }
test( 'DATA-05', 'Missing file and file/directory conflict', sub { for my $p (qw(sftp scp rsync)) { denied( transport( $p, 'krw', 'key', 'get', 'out/' . token(8), 'missing-' . token(8) ) ) ; denied( transport( $p, 'krw', 'key', 'put', 'fixtures/payload', 'private.txt/subfile' ) ) ; } control_read( 'krw', 'key' ) ; }, \@base ) ;
test( 'DATA-06', 'Interrupt rsync, preserve partial, resume and verify matched bytes', sub {
    my ( $a, $o ) = auth( 'krw', 'key' ) ; my $e = join( ' ', map { quote($_) } ( 'ssh', @$a ) ) ; my $dst = user('krw') . '@127.0.0.1::data/resume-large' ;
    my $full = -s 'fixtures/large' ; my ( $target, $rate ) = resume_plan($full) ; my $dir = '/jails/' . user('krw') . '/data' ; my $partial = "$dir/.rsync-partial/resume-large" ;
    my $j = spawn( $o, $rsync, '-rt', '--partial-dir=.rsync-partial', '--no-whole-file', "--bwlimit=$rate", '-e', $e, 'fixtures/large', $dst ) ;
    my $observed = interrupt_when( $j, sub { my $r = docker_result( 'exec', $container, 'sh', '-c', q{for f in "$1"/.resume-large.*; do if [ -f "$f" ]; then stat -c %s "$f"; exit; fi; done; echo 0}, 'sh', $dir ) ; success($r) ; check( $r->{out} =~ /^\s*(\d+)\s*$/, 'Invalid active rsync file size' ) ; return resume_threshold( 0 + $1, $target, $full ) ; } ) ;
    my $n = wait_partial( sub { remote_size($partial)  }, $full ) ; check( $n >= $target, 'Retained partial fell below interruption target' ) ; check( remote_prefix( $partial, $n ) eq prefix_digest( 'fixtures/large', $n ), 'Partial prefix mismatch' ) ;
    my $res = run( $o, $rsync, '-rt', '--stats', '--partial-dir=.rsync-partial', '--no-whole-file', '-e', $e, 'fixtures/large', $dst ) ; success($res) ; my $matched = stat_number( $res->{out}, 'Matched data' ) ; my $literal = stat_number( $res->{out}, 'Literal data' ) ; check_resume_rsync( $matched, $literal, $n, $full ) ; getcheck( 'rsync', 'krw', 'key', 'resume-large', 'fixtures/large' ) ;
    resume_record( { id => 'DATA-06', protocol => 'rsync', direction => 'put', kind => 'legacy-single', resume_metrics( $full, $target, $rate, $observed, $n ), matched_bytes => $matched, literal_bytes => $literal } ) ;
}, \@base ) ;
test( 'DATA-07', 'Identical rsync transfer sends zero literal data', sub { putcheck( 'rsync', 'krw', 'key', 'fixtures/payload', 'incremental' ) ; my $r = transport( 'rsync', 'krw', 'key', 'put', 'fixtures/payload', 'incremental', undef, undef, ['--stats'] ) ; success($r) ; check( $r->{out} =~ /^Literal data:\s+0\s+bytes/m, 'Unexpected retransmission' ) ; }, \@base ) ;
test( 'DATA-08', 'Symlink confinement (absolute path into another jail)', sub { my $path = '/jails/' . user('kro') . '/data/private.txt' ; my $r = sftp_ops( 'krw', 'key', "ln -s $path /data/escape-link\n" ) ; if ( $r->{rc} ) { denied($r) ; return ; } denied( transport( 'sftp', 'krw', 'key', 'get', 'out/' . token(8), 'escape-link' ) ) ; }, \@base ) ;
test( 'ISO-01', 'Same filename in all accounts yields distinct content', sub { for my $r ( sort keys %users ) { my ($m) = valid_modes($r) ; control_read( $r, $m ) ; } }, \@base ) ;
test( 'ISO-02', 'Cross-account paths and unknown module denied', sub { my $u = user('kro') ; control_read( 'krw', 'key' ) ; denied( sftp_ops( 'krw', 'key', "get /../$u/data/private.txt out/escape\n" ) ) ; denied( sftp_ops( 'krw', 'key', "get /jails/$u/data/private.txt out/escape\n" ) ) ; denied( sftp_ops( 'krw', 'key', "put fixtures/payload /../$u/data/escape\n" ) ) ; my ( $a, $o ) = auth( 'krw', 'key' ) ; my $e = join( ' ', map { quote($_) } ( 'ssh', @$a ) ) ; denied( run( $o, $rsync, '-rt', '-e', $e, user('krw') . '@127.0.0.1::' . $u . '/', 'out/escape' ) ) ; denied( transport( 'rsync', 'krw', 'key', 'get', 'out/escape', "../../$u/data/private.txt" ) ) ; control_read( 'kro', 'key' ) ; }, \@base ) ;
test( 'ISO-03', 'Hash, authorized keys and host private key inaccessible', sub { my $u = user('arw') ; for my $p ( "/run/secrets/$u.hash", "/etc/ssh/authorized_keys/$u", '/hostkeys/ssh_host_ed25519_key', '/etc/shadow' ) { denied( sftp_ops( 'arw', 'both', "get $p out/secret-attempt\n" ) ) ; } }, \@base ) ;
sub concurrent { my ( $n, $ro ) = @_ ; my @jobs ; my @files ; my $before = $ro ? snapshot('kro') : '' ; my @roles = $ro ? ('kro') : qw(krw prw orw arw) ; for my $i ( 1 .. $n ) { my $r = $roles[ ( $i - 1 ) % @roles ] ; my ($m) = valid_modes($r) ; my ( $a, $o ) = auth( $r, $m ) ; my $f = "fixtures/parallel-$n-$i" ; writef( $f, random_bytes(4096) ) ; my $remote = "parallel-$n-$i" ; push @files, [ $r, $m, $f, $remote ] ; push @jobs, spawn( { %$o, parallel => 1 }, $rsync, '-rt', '-e', join( ' ', map { quote($_) } ( 'ssh', @$a ) ), $f, user($r) . "\@127.0.0.1::data/$remote" ) ; } my @res = map { finish($_) } @jobs ; for my $i ( 0 .. $#res ) { if ($ro) { denied( $res[$i] ) ; } else { success( $res[$i] ) ; my ( $r, $m, $f, $remote ) = @{ $files[$i] } ; getcheck( 'rsync', $r, $m, $remote, $f ) ; } } unchanged( 'kro', $before ) if $ro ; }
for my $n ( 2, 5, 10 ) { test( "OPS-02-$n", "$n simultaneous clients, exact file integrity", sub { concurrent( $n, 0 )  }, \@base ) ; }
test( 'RO-05-concurrent', 'Five simultaneous RO writes rejected without mutation', sub { control_read( 'kro', 'key' ) ; concurrent( 5, 1 )  }, \@base ) ;
test( 'ISO-06', 'Same remote filename across simultaneous accounts', sub { my @jobs ; my @r = qw(krw prw orw arw) ; for my $r (@r) { my ($m) = valid_modes($r) ; my ( $a, $o ) = auth( $r, $m ) ; push @jobs, spawn( { %$o, parallel => 1 }, $rsync, '-rt', '-e', join( ' ', map { quote($_) } ( 'ssh', @$a ) ), "fixtures/$r.private", user($r) . '@127.0.0.1::data/same-name' ) ; } my @res = map { finish($_) } @jobs ; success($_) for @res ; for my $r (@r) { my ($m) = valid_modes($r) ; getcheck( 'rsync', $r, $m, 'same-name', "fixtures/$r.private" ) ; } }, \@base ) ;
test( 'SSH-01', 'Shell and arbitrary command denied', sub { my ( $a, $o ) = auth( 'krw', 'key' ) ; control_read( 'krw', 'key' ) ; denied( run( $o, 'ssh', @$a, user('krw') . '@127.0.0.1', 'id' ), qr/Only SFTP, modern SCP and rsync daemon over SSH are allowed/i, 0, 1 ) ; denied( run( $o, 'ssh', @$a, '-T', user('krw') . '@127.0.0.1' ), qr/Only SFTP, modern SCP and rsync daemon over SSH are allowed/i, 0, 1 ) ; }, \@base ) ;
test( 'SSH-02-direct', 'Direct TCP forwarding and PTY denied', sub { my ( $a, $o ) = auth( 'krw', 'key' ) ; denied( run( $o, 'ssh', @$a, '-W', '127.0.0.1:22', user('krw') . '@127.0.0.1' ), qr/administratively prohibited|open failed|forwarding failed/i ) ; my $r = run( $o, 'ssh', @$a, '-tt', user('krw') . '@127.0.0.1', 'id' ) ; denied($r) ; check( $r->{err} =~ /PTY allocation request failed|request failed/i, 'PTY refusal not observed' ) ; }, \@base ) ;
test( 'SSH-02-remote', 'Remote TCP forwarding denied', sub { my ( $a, $o ) = auth( 'krw', 'key' ) ; denied( run( $o, 'ssh', @$a, '-o', 'ExitOnForwardFailure=yes', '-N', '-R', '0:127.0.0.1:22', user('krw') . '@127.0.0.1' ), qr/remote port forwarding failed|forwarding.*failed/i ) ; }, \@base ) ;
test( 'SSH-03', 'Legacy SCP and single-colon rsync denied', sub { denied( transport( 'scp', 'krw', 'key', 'get', 'out/legacy', 'private.txt', undef, undef, ['-O'] ) ) ; my ( $a, $o ) = auth( 'krw', 'key' ) ; denied( run( $o, $rsync, '-rt', '-e', join( ' ', map { quote($_) } ( 'ssh', @$a ) ), user('krw') . '@127.0.0.1:/data/private.txt', 'out/legacy-rsync' ) ) ; }, \@base ) ;
test( 'SSH-04', 'No rsync port exposed or listening (873)', sub { my $s = docker( 'port', $container ) ; check( $s !~ /^873\//m, '873 published' ) ; my $net = execute_container( 'sh', '-c', 'cat /proc/net/tcp /proc/net/tcp6' ) ; check( $net !~ /^\s*\d+:\s+[0-9A-Fa-f]+:0369\s+\S+\s+0A\b/m, 'TCP 873 listening' ) ; }, \@base ) ;
test( 'OPS-03', 'Stop server during an active transfer and recover service without corruption', sub {
    my ( $a, $o ) = auth( 'krw', 'key' ) ; my $e = join( ' ', map { quote($_) } ( 'ssh', @$a ) ) ; my $dst = user('krw') . '@127.0.0.1::data/server-stop' ; my $j = spawn( $o, $rsync, '-rt', '--partial-dir=.rsync-partial', '--bwlimit=256', '-e', $e, 'fixtures/large', $dst ) ;
    my $seen = 0 ; for ( 1 .. 40 ) { my $r = docker_result( 'exec', $container, 'sh', '-c', q{for f in "$1"/.server-stop.*; do [ ! -s "$f" ] || exit 0; done; exit 1}, 'sh', '/jails/' . user('krw') . '/data' ) ; if ( !$r->{rc} ) { $seen = 1 ; last ; } sleep .25 ; }
    if ( !$seen ) { kill 'TERM', $j->{pid} ; finish($j) ; die "Active transfer not observed\n" ; }
    my $st = docker_result( 'stop', '-t', '1', $container ) ; my $res = finish($j) ; check( !$st->{rc}, 'Docker stop failed' ) ; check( $res->{rc} != 0 && $res->{rc} != 124, 'Transfer did not terminate with a real failure' ) ; docker( 'logs', '--timestamps', $container ) ; docker( 'start', $container ) ; wait_ready() ; configure_client() ; control_read( 'krw', 'key' ) ;
    execute_container( 'sh', '-c', q{ls -la "$1"; if [ -d "$1/.rsync-partial" ]; then ls -la "$1/.rsync-partial"; fi}, 'sh', '/jails/' . user('krw') . '/data' ) ;
    success( transport( 'rsync', 'krw', 'key', 'put', 'fixtures/large', 'server-stop', undef, undef, ['--partial-dir=.rsync-partial'] ) ) ; getcheck( 'rsync', 'krw', 'key', 'server-stop', 'fixtures/large' ) ;
}, \@base ) ;

test( 'LIFE-01', 'Restart preserves verified host identity and file data', sub { restart_server() ; for my $r ( sort keys %users ) { my ($m) = valid_modes($r) ; control_read( $r, $m ) ; } }, \@base ) ;
test( 'AUTH-08', 'Remove shared key only from RO account, revoke extra key, add new key', sub { unlink 'config/keys/' . user('kro') . '/shared.pub' or die $! ; unlink 'config/keys/' . user('krw') . '/extra.pub' or die $! ; addkey( 'krw', 'foreign', 'new-key' ) ; restart_server() ; refusal_auth( transport( 'rsync', 'kro', 'key', 'get', 'out/' . token(8), 'private.txt', 'krw' ) ) ; getcheck( 'rsync', 'krw', 'key', 'private.txt', 'fixtures/krw.private', 'krw' ) ; getcheck( 'rsync', 'kro', 'key', 'private.txt', 'fixtures/kro.private', 'kro' ) ; refusal_auth( transport( 'rsync', 'krw', 'key', 'get', 'out/' . token(8), 'private.txt', 'extra' ) ) ; getcheck( 'rsync', 'krw', 'key', 'private.txt', 'fixtures/krw.private', 'foreign' ) ; }, ['LIFE-01'] ) ;
test( 'AUTH-09', 'Rotate password, switch password-only account to key-only', sub { my $old = $passwords{prw} ; $passwords{prw} = token(24) ; hash_password('prw') ; restart_server() ; refusal_auth( transport( 'rsync', 'prw', 'password', 'get', 'out/' . token(8), 'private.txt', undef, $old ) ) ; control_read( 'prw', 'password' ) ; addkey( 'prw', 'prw', 'new' ) ; my $conf = readf('config/users.conf') ; my $name = user('prw') ; $conf =~ s/^(\Q$name\E:[^\n]*):password$/$1:key/m ; writef( 'config/users.conf', $conf ) ; restart_server() ; refusal_auth( transport( 'rsync', 'prw', 'password', 'get', 'out/' . token(8), 'private.txt' ) ) ; control_read( 'prw', 'key' ) ; $conf =~ s/^(\Q$name\E:[^\n]*):key$/$1:password/m ; writef( 'config/users.conf', $conf ) ; restart_server() ; control_read( 'prw', 'password' ) ; }, ['AUTH-08'] ) ;
test( 'LIFE-02', 'Recreate same image with same storage and verify identity/data', sub { docker( 'logs', $container ) ; docker( 'rm', '-f', $container ) ; start_server() ; for my $r ( sort keys %users ) { my ($m) = valid_modes($r) ; control_read( $r, $m ) ; } }, ['AUTH-09'] ) ;
test( 'LIFE-03', 'Upgrade previous image to target using independently initialized storage', sub {
    skip('Provide --previous-image to enable upgrade test') unless $previous ;
    okcmd( { timeout => $pull_timeout }, 'docker', 'pull', @platform_args, $previous ) ; my $old = $json->decode( docker( 'image', 'inspect', $previous ) )->[0]{Id} ; check( $old ne $image_id, 'Previous image is identical to target' ) ; $meta{previous_image_id} = $old ;
    my $a = aux_create( 'upgrade', qw(krw kro prw pro orw oro arw aro) ) ; aux_isolate( $a, $old ) ;
    aux_launch( $a, $old ) ; my $hk = aux_ready($a) ; aux_verify_all( $a, $hk ) ;
    my $r = aux_sftp( $a, 'krw', 'key', $hk, "put fixtures/payload /data/upgrade-marker\n" ) ; success($r) ; aux_remove($a) ;
    aux_launch( $a, $image_id ) ; my $new = aux_ready($a) ; check( hk_value($new) eq hk_value($hk), 'Upgrade changed host identity' ) ; aux_verify_all( $a, $hk ) ;
    my $out = 'out/' . token(8) ; success( aux_sftp( $a, 'krw', 'key', $hk, "get /data/upgrade-marker $out\n" ) ) ; same( 'fixtures/payload', $out ) ;
    my $before = docker( 'exec', $a->{name}, 'sha256sum', '/jails/' . user('kro') . '/data/private.txt' ) ; denied( aux_sftp( $a, 'kro', 'key', $hk, "put fixtures/payload /data/private.txt\n" ) ) ; check( docker( 'exec', $a->{name}, 'sha256sum', '/jails/' . user('kro') . '/data/private.txt' ) eq $before, 'RO data changed after upgrade' ) ; aux_remove($a) ;
}, ['FIX-01'] ) ;
test( 'OPS-04', 'Server logs contain no plaintext password, hash or private key marker', sub { my $l = docker_result( 'logs', $container ) ; check( $l->{rc} == 0, 'Cannot read server logs' ) ; my $s = $l->{out} . $l->{err} ; check( $s !~ /BEGIN OPENSSH PRIVATE KEY|\$6\$[A-Za-z0-9.\/]+\$/, 'Secret marker in server logs' ) ; for my $p ( values %passwords ) { check( index( $s, $p ) < 0, 'Password leaked in server logs' ) ; } check( $s =~ /Configured|Accepted|Failed|Connection/i, 'No useful startup/authentication log entries' ) ; }, ['LIFE-02'] ) ;

# Independent host-key and account lifecycle tests. They do not change the main server.
sub aux_create { return aux_create_storage( $storage, @_ ) ; }

sub aux_create_storage {
  my ( $kind, $label, @roles ) = @_ ; my $d = "aux-$label" ; make_path( "$d/config/keys", "$d/secrets" ) ; my @lines ;
  for my $r (@roles) { my $u = $users{$r} ; push @lines, join( ':', @$u{qw(name uid)}, $u->{uid}, $u->{mode}, $u->{auth} ) ; my $kdir = "$d/config/keys/$u->{name}" ; make_path($kdir) ; if ( $u->{auth} ne 'password' ) { copy( "keys/$r.pub", "$kdir/key.pub" ) or die $! ; } if ( $u->{auth} ne 'key' ) { copy( "secrets/$u->{name}.hash", "$d/secrets/$u->{name}.hash" ) or die $! ; } }
  writef( "$d/config/users.conf", join( "\n", @lines ) . "\n" ) ; my $hkvol = storage_create( "$project-$label-hk", $kind ) ; return { label => $label, dir => $d, name => "$project-$label", hkvol => $hkvol, roles => \@roles, storage => $kind } ;
}

sub aux_launch {
  my ( $a, $id ) = @_ ; $id //= $image_id ; my $d = $a->{dir} ; new_container( $a->{name} ) ; my @m = ( '-v', "$root/$d/config:/config:ro", '-v', "$root/$d/secrets:/run/secrets:ro", storage_mount( $a->{hkvol}, '/hostkeys' ) ) ;
  for my $r ( @{ $a->{roles} } ) { my $u = $users{$r} ; if ( $a->{tmpfs_roles}{$r} ) { check( $u->{mode} eq 'rw', 'tmpfs capacity test requires RW account' ) ; push @m, '--tmpfs', "/jails/$u->{name}/data:rw,nosuid,nodev,noexec,size=16m,mode=0700,uid=$u->{uid},gid=$u->{uid}" ; next ; } my $v = $a->{data_volumes}{$r} // $u->{volume} ; push @m, storage_mount( $v, "/jails/$u->{name}/data", $u->{mode} ) ; }
  docker( 'run', '-d', @platform_args, '--name', $a->{name}, '--label', "ssh-transferd.test=$run_id", '--security-opt', 'no-new-privileges:true', '-p', '127.0.0.1::22', @m, $id ) ;
}

sub aux_isolate {
  my ( $a, $id, $before_init ) = @_ ; for my $r ( @{ $a->{roles} } ) { next if $a->{tmpfs_roles}{$r} ; my $u = $users{$r} ; my $v = storage_create( "$project-$a->{label}-$r-data", $a->{storage} ) ; $a->{data_volumes}{$r} = $v ; $before_init->( $r, $v ) if $before_init ;
    docker( 'run', '--rm', @platform_args, '--entrypoint', '/bin/sh', storage_mount( $v, '/init' ), $id, '-c', q{printf '%s\n' "$1" > /init/private.txt; mkdir /init/empty; chown "$2:$2" /init /init/private.txt /init/empty; chmod 0700 /init /init/empty; chmod 0600 /init/private.txt}, 'sh', substr( readf("fixtures/$r.private"), 0, -1 ), $u->{uid} ) ; }
}

sub aux_sftp {
  my ( $a, $r, $m, $trust, $lines, $key, $pass, $unpaced ) = @_ ; my $kh = "$a->{dir}/known_hosts" ; writef( $kh, "[127.0.0.1]:$a->{port} $trust\n" ) ; my ( $args, $o ) = auth( $r, $m, $key, $pass ) ; my @args = @$args ; $args[1] = '/dev/null' ;
  return run( { %$o, input => $lines, unpaced => $unpaced }, 'sftp', @args, '-P', $a->{port}, '-o', 'StrictHostKeyChecking=yes', '-o', "UserKnownHostsFile=$kh", '-o', 'GlobalKnownHostsFile=/dev/null', '-o', 'IdentityAgent=none', '-o', 'IdentitiesOnly=yes', '-o', 'ConnectTimeout=5', '-o', 'NumberOfPasswordPrompts=1', '-o', 'KbdInteractiveAuthentication=no', '-o', 'ControlMaster=no', '-o', "LogLevel=$log_level", '-b', '-', user($r) . '@127.0.0.1' ) ;
}

sub aux_verify_all {
  my ( $a, $hk ) = @_ ; for my $r ( @{ $a->{roles} } ) { for my $m ( valid_modes($r) ) { my $out = 'out/' . token(8) ; success( aux_sftp( $a, $r, $m, $hk, "get /data/private.txt $out\n" ) ) ; same( "fixtures/$r.private", $out ) ; unlink $out ; } }
}

sub aux_ready {
  my ($a) = @_ ; my $ok = 0 ; for ( 1 .. 40 ) { if ( !docker_result( 'exec', $a->{name}, 'sh', '-c', q{test -s /run/sshd/sshd.pid && grep -qiE ':0016[[:space:]]+[0-9a-f]+:[0-9a-f]+[[:space:]]+0a[[:space:]]' /proc/net/tcp /proc/net/tcp6} )->{rc} ) { $ok = 1 ; last ; } my $s = docker_result( 'inspect', '--format', '{{.State.Running}}', $a->{name} ) ; last if $s->{out} =~ /false/ ; sleep .5 ; }
  check( $ok, 'Auxiliary SSH server did not become ready' ) ; my $p = docker( 'port', $a->{name}, '22/tcp' ) ; check( $p =~ /127\.0\.0\.1:(\d+)/, 'No auxiliary SSH port' ) ; $a->{port} = $1 ;
  my $hk = docker( 'exec', $a->{name}, 'cat', '/hostkeys/ssh_host_ed25519_key.pub' ) ; $hk =~ s/\s+$// ; return $hk ;
}

sub aux_remove {
  my ($a) = @_ ; docker( 'logs', '--timestamps', $a->{name} ) ; docker( 'rm', '-f', $a->{name} ) ; @containers = grep { $_ ne $a->{name} } @containers ;
}

sub aux_host_mount {
  my ( $a, $cmd, @args ) = @_ ; docker( 'run', '--rm', @platform_args, '--entrypoint', '/bin/sh', storage_mount( $a->{hkvol}, '/hk' ), '-v', "$root/keys:/client-keys:ro", $image_id, '-c', $cmd, 'sh', @args ) ;
}
sub hk_value { my @p = split /\s+/, shift ; return join( ' ', @p[ 0, 1 ] ) ; }

sub aux_read {
  my ( $a, $r, $trust, $expected ) = @_ ; my $kh = "$a->{dir}/known_hosts" ; writef( $kh, "[127.0.0.1]:$a->{port} $trust\n" ) ; my $out = 'out/' . token(8) ; my $s = run( { input => "get /data/private.txt $out\n" }, 'sftp', '-F', '/dev/null', '-P', $a->{port}, '-o', 'StrictHostKeyChecking=yes', '-o', "UserKnownHostsFile=$kh", '-o', 'GlobalKnownHostsFile=/dev/null', '-o', 'IdentitiesOnly=yes', '-o', 'IdentityAgent=none', '-o', 'ConnectTimeout=5', '-o', 'BatchMode=yes', '-i', "keys/$r", '-b', '-', user($r) . '@127.0.0.1' ) ;
  if    ( $expected eq 'allow' ) { success($s) ; same( "fixtures/$r.private", $out ) ; unlink $out ; }
  elsif ( $expected eq 'host' )  { denied( $s, qr/REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed/i ) ; }
  else                           { refusal_auth($s) ; }
}

sub aux_must_fail {
  my ( $a, $re ) = @_ ; aux_launch($a) ; my $w = run( { timeout => 15 }, 'docker', 'wait', $a->{name} ) ; check( !$w->{rc} && $w->{out} =~ /^\s*[1-9]\d*\s*$/, 'Expected startup rejection' ) ; my $l = docker_result( 'logs', $a->{name} ) ; check( ( $l->{out} . $l->{err} ) =~ $re, 'Unexpected host-key error' ) ; aux_remove($a) ;
}
test( 'LIFE-04', 'Fresh hostkeys storage creates different identity; old trust rejected', sub { my $a = aux_create( 'fresh', 'krw' ) ; aux_launch($a) ; my $hk = aux_ready($a) ; check( hk_value($hk) ne hk_value($hostkey), 'Fresh host identity reused old key' ) ; aux_read( $a, 'krw', $hostkey, 'host' ) ; aux_read( $a, 'krw', $hk, 'allow' ) ; aux_remove($a) ; }, ['LIFE-02'] ) ;
test( 'LIFE-05', 'Import an Ed25519 host private key and derive its missing public key', sub { make_key( 'host-import', '-t', 'ed25519' ) ; my $a = aux_create( 'import', 'krw' ) ; aux_host_mount( $a, 'cp /client-keys/host-import /hk/ssh_host_ed25519_key; chmod 0600 /hk/ssh_host_ed25519_key' ) ; aux_launch($a) ; my $hk = aux_ready($a) ; check( hk_value($hk) eq hk_value( readf('keys/host-import.pub') ), 'Imported host identity was replaced' ) ; aux_read( $a, 'krw', $hk, 'allow' ) ; aux_remove($a) ; aux_host_mount( $a, 'rm /hk/ssh_host_ed25519_key.pub' ) ; aux_launch($a) ; my $again = aux_ready($a) ; check( hk_value($again) eq hk_value($hk), 'Public key recovery changed host identity' ) ; aux_read( $a, 'krw', $hk, 'allow' ) ; aux_remove($a) ; }, ['LIFE-02'] ) ;
test( 'LIFE-06a', 'Initialized hostkeys storage with missing private key refuses startup', sub { my $a = aux_create( 'missing-host', 'krw' ) ; aux_launch($a) ; aux_ready($a) ; aux_remove($a) ; aux_host_mount( $a, 'rm /hk/ssh_host_ed25519_key' ) ; aux_must_fail( $a, qr/Host private key missing/ ) ; aux_host_mount( $a, 'test ! -e /hk/ssh_host_ed25519_key' ) ; }, ['LIFE-02'] ) ;
test( 'LIFE-06b', 'Inconsistent host key pair refuses startup without replacing private key', sub { my $a = aux_create( 'mismatch-host', 'krw' ) ; aux_launch($a) ; aux_ready($a) ; aux_remove($a) ; aux_host_mount( $a, 'sha256sum /hk/ssh_host_ed25519_key > /hk/before; cp /client-keys/foreign.pub /hk/ssh_host_ed25519_key.pub' ) ; aux_must_fail( $a, qr/Host key pair mismatch/ ) ; aux_host_mount( $a, 'sha256sum -c /hk/before' ) ; }, ['LIFE-02'] ) ;
test( 'LIFE-07', 'Add and remove accounts by recreating configuration and mounts', sub { my $a = aux_create( 'accounts', 'krw', 'kro' ) ; my $conf = "$a->{dir}/config/users.conf" ; my @lines = split /\n/, readf($conf) ; writef( $conf, "$lines[0]\n" ) ; $a->{roles} = ['krw'] ; aux_launch($a) ; my $hk = aux_ready($a) ; aux_read( $a, 'krw', $hk, 'allow' ) ; aux_read( $a, 'kro', $hk, 'deny' ) ; aux_remove($a) ; writef( $conf, join( "\n", @lines ) . "\n" ) ; $a->{roles} = [ 'krw', 'kro' ] ; aux_launch($a) ; my $hk2 = aux_ready($a) ; check( hk_value($hk2) eq hk_value($hk), 'Host key changed' ) ; aux_read( $a, 'krw', $hk, 'allow' ) ; aux_read( $a, 'kro', $hk, 'allow' ) ; aux_remove($a) ; writef( $conf, "$lines[1]\n" ) ; $a->{roles} = ['kro'] ; aux_launch($a) ; my $hk3 = aux_ready($a) ; check( hk_value($hk3) eq hk_value($hk), 'Host key changed' ) ; aux_read( $a, 'krw', $hk, 'deny' ) ; aux_read( $a, 'kro', $hk, 'allow' ) ; aux_remove($a) ; }, ['LIFE-02'] ) ;

# Dedicated penalty test, never deliberately lock the functional server.
test( 'SEC-01', 'PerSourcePenalties: trigger, reject valid client, recover and verify data', sub {
    my $a = aux_create( 'penalty', 'krw' ) ; aux_isolate( $a, $image_id ) ; aux_launch($a) ; my $hk = aux_ready($a) ;
    my $read = sub { my $key = shift ; my $out = 'out/' . token(8) ; my $r = aux_sftp( $a, 'krw', 'key', $hk, "get /data/private.txt $out\n", $key, undef, 1 ) ; if ( !$r->{rc} ) { same( 'fixtures/krw.private', $out ) ; unlink $out ; } return $r ; } ;
    success( $read->('krw') ) ; my $before = docker( 'exec', $a->{name}, 'sha256sum', '/jails/' . user('krw') . '/data/private.txt' ) ;
    my $cfg = docker( 'exec', $a->{name}, 'sshd', '-T' ) ; writef( 'logs/SEC-01-effective-sshd.conf', $cfg ) ; check( $cfg =~ /^persourcepenalties\s+(?!no\b).+/mi, 'PerSourcePenalties disabled or unavailable' ) ;
    my $invalid = 0 ;
    for ( 1 .. 10 ) { my $bad = $read->('foreign') ; check( $bad->{rc} != 0, 'Unexpected authentication with foreign key' ) ; if ( connection_failure( $bad->{err} . $bad->{out} ) ) { last ; } refusal_auth($bad) ; ++$invalid ; }
    check( $invalid > 0, 'No confirmed authentication failure before penalty' ) ; my $valid = $read->('krw') ; check( $valid->{rc} != 0 && connection_failure( $valid->{err} . $valid->{out} ), 'Valid client was not temporarily rejected before authentication' ) ;
    my $l = docker_result( 'logs', '--timestamps', $a->{name} ) ; check( !$l->{rc}, 'Cannot read penalty server logs' ) ; my $d = $l->{out} . $l->{err} ; writef( 'logs/SEC-01-penalty.server.log', $d ) ;
    check( $d =~ /activating.*penalty|penalty.*(?:active|activated)|penalised|penalized/i && $d =~ /drop connection|refus(?:ing|ed).*connection|Not allowed at this time/i, 'No server-side evidence of activation and refusal' ) ;
    my $deadline = mono() + $recovery_timeout ; my $recovered = 0 ; my $start = mono() ; while ( mono() < $deadline && !$interrupted ) { sleep 2 ; my $probe = $read->('krw') ; if ( !$probe->{rc} ) { $recovered = 1 ; last ; } check( connection_failure( $probe->{err} . $probe->{out} ), 'Recovery probe failed for a different reason' ) ; }
    check( $recovered, 'Valid client did not recover within configured bound' ) ; check( docker( 'exec', $a->{name}, 'sha256sum', '/jails/' . user('krw') . '/data/private.txt' ) eq $before, 'Data changed during penalty' ) ;
    $meta{penalty_test} = { invalid_authentications => $invalid, recovery_seconds => 0 + sprintf( '%.2f', mono() - $start ) } ; aux_remove($a) ;
}, ['FIX-01'] ) ;

# Actual local forwarding channel: a local listener alone does not demonstrate server permission.
test( 'SSH-02-local', 'Local TCP forwarding: listener established, actual channel refused', sub {
    my ( $a, $o ) = auth( 'krw', 'key' ) ; my $sock = IO::Socket::INET->new( LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, Proto => 'tcp', ReuseAddr => 1 ) or die "Cannot reserve local port: $!\n" ; my $lp = $sock->sockport ; close $sock ;
    my $j = spawn( $o, 'ssh', @$a, '-v', '-N', '-o', 'ExitOnForwardFailure=yes', '-L', "127.0.0.1:$lp:127.0.0.1:22", user('krw') . '@127.0.0.1' ) ; my ( $client, $refusal ) ;
    my $ok = eval { for ( 1 .. 40 ) { last if $interrupted ; my $d = readf("$j->{base}.stderr") ; if ( $d =~ /Local forwarding listening on 127\.0\.0\.1 port $lp/ ) { $client = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $lp, Proto => 'tcp', Timeout => 1 ) ; last if $client ; } sleep .2 ; } check( $client, 'Local SSH forwarding listener did not become ready' ) ;
      for ( 1 .. 40 ) { my $d = readf("$j->{base}.stderr") ; if ( $d =~ /open failed: administratively prohibited|open failed:.*forwarding.*disabled/i ) { $refusal = 1 ; last ; } last if $interrupted ; sleep .2 ; } check( $refusal, 'Actual direct-tcpip channel not explicitly refused' ) ; 1  } ; my $err = $@ ; close $client if $client ; stop_job($j) ; finish($j) ; die $err unless $ok ;
}, \@base ) ;

sub forwarding_config {
  my $conf = execute_container( 'sshd', '-T', '-C', 'user=' . user('krw') . ',host=localhost,addr=127.0.0.1' ) ; writef( "logs/$phase-effective-sshd.conf", $conf ) ; return $conf ;
}

# Use a real pipe for binary SFTP INIT; regular-file stdin failed on macOS.
# Keep input open until a complete SFTP VERSION packet has been observed.
sub forwarding_sftp_probe {
  my ( $opts, @cmd ) = @_ ; my $j = spawn( { %$opts, pipe_input => 1 }, @cmd ) ; my $fh = $j->{pipe_write} ;
  my $ok = eval { local $SIG{PIPE} = 'IGNORE' ; my $init = pack( 'NCN', 5, 1, 3 ) ;
    check( ( syswrite( $fh, $init ) // 0 ) == length($init), 'Unable to send SFTP INIT' ) ;
    my $end = mono() + ( $timeout < 15 ? $timeout : 15 ) ; my $valid = 0 ;
    while ( mono() < $end && !$interrupted ) { my $data = readf("$j->{base}.stdout") ;
      if ( length($data) >= 9 ) { my ( $len, $type, $ver ) = unpack( 'NCN', $data ) ; check( $len >= 5 && $len <= 1048576 && $type == 2 && $ver == 3, 'Invalid SFTP VERSION packet' ) ; if ( length($data) >= 4 + $len ) { $valid = 1 ; last ; } }
      sleep .05 ;
    }
    check( $valid, 'Complete SFTP VERSION packet missing' ) ;
    1 ;
  } ;
  my $err = $@ ;
  close $fh ; stop_job($j) unless $ok ; my $r = finish($j) ; die $err unless $ok ; success($r) ; return $r ;
}

# Agent requests have no mandatory reply in OpenSSH. Check effective policy and proof request was sent.
test( 'SSH-02-agent', 'Agent forwarding disabled; client sends actual forwarding request', sub {
    my $conf = forwarding_config() ; check( $conf =~ /^disableforwarding yes$/m || $conf =~ /^allowagentforwarding no$/m, 'Agent forwarding is enabled' ) ;
    skip( 'ssh-agent missing on client', 'ENVIRONMENT' ) unless which('ssh-agent') ; my $sock = 'agent.sock' ;

    # Unix socket paths are short on macOS; use a relative socket path from the unique run dir.
    my $agent = spawn( {}, 'ssh-agent', '-D', '-a', 'agent.sock' ) ; my $ok = eval { for ( 1 .. 40 ) { last if -S 'agent.sock' ; sleep .1 ; } check( -S 'agent.sock', 'Disposable SSH agent failed to start' ) ; my ( $a, $o ) = auth( 'krw', 'key' ) ;
      my $r = forwarding_sftp_probe( { %$o, env => { SSH_AUTH_SOCK => $sock } }, 'ssh', @$a, '-vv', '-o', "IdentityAgent=$sock", '-A', '-o', 'EscapeChar=none', '-T', '-s', user('krw') . '@127.0.0.1', 'sftp' ) ;
      success($r) ; check( $r->{err} =~ /channel \d+: request (?:auth-agent-req\@openssh\.com|agent-req) confirm \d+/i, 'Client did not send agent forwarding request' ) ; check( length( $r->{out} ) >= 9 && ord( substr( $r->{out}, 4, 1 ) ) == 2, 'SFTP subsystem version packet missing' ) ; 1  } ; my $err = $@ ; stop_job($agent) ; finish($agent) ; unlink 'agent.sock' ; die $err unless $ok ;
}, \@base ) ;
test( 'SSH-02-x11', 'X11 forwarding request explicitly refused; SFTP still works', sub {
    my $conf = forwarding_config() ; check( $conf =~ /^disableforwarding yes$/m || $conf =~ /^x11forwarding no$/m, 'X11 forwarding is enabled' ) ;

    # A disposable xauth fixture returns a synthetic cookie; no local X server or user cookie used.
    writef( 'xauth-test', "#!/bin/sh\nprintf '%s\\n' 'localhost/unix:99 MIT-MAGIC-COOKIE-1 00112233445566778899aabbccddeeff'\n" ) ; chmod 0700, 'xauth-test' ; my ( $a, $o ) = auth( 'krw', 'key' ) ;
    my $r = forwarding_sftp_probe( { %$o, env => { DISPLAY => 'localhost:99' } }, 'ssh', @$a, '-vv', '-Y', '-o', 'EscapeChar=none', '-T', '-o', "XAuthLocation=$root/xauth-test", '-s', user('krw') . '@127.0.0.1', 'sftp' ) ;
    success($r) ; check( $r->{err} =~ /Requesting X11 forwarding|x11-req/i, 'Client did not send X11 forwarding request' ) ; check( $r->{err} =~ /X11 forwarding request failed/i, 'X11 request not explicitly refused' ) ; check( length( $r->{out} ) >= 9 && ord( substr( $r->{out}, 4, 1 ) ) == 2, 'SFTP subsystem version packet missing' ) ;
}, \@base ) ;

# SFTP and rsync deliberately have different symbolic link semantics.
test( 'DATA-08-sftp-internal', 'SFTP internal relative symlink resolves to correct content', sub {
    success( sftp_ops( 'krw', 'key', "mkdir /data/link-sftp\nput fixtures/payload /data/link-sftp/target\nln -s target /data/link-sftp/internal\n" ) ) ; getcheck( 'sftp', 'krw', 'key', 'link-sftp/internal', 'fixtures/payload' ) ;
    my $path = '/jails/' . user('krw') . '/data/link-sftp/internal' ; check( execute_container( 'readlink', $path ) =~ /^target\s*$/, 'Unexpected link value' ) ;
}, \@base ) ;
test( 'DATA-08-sftp-broken', 'SFTP dangling symlink exists but read fails', sub {
    success( sftp_ops( 'krw', 'key', "ln -s absent /data/link-sftp/broken\n" ) ) ; check( execute_container( 'readlink', '/jails/' . user('krw') . '/data/link-sftp/broken' ) =~ /^absent\s*$/, 'Broken link not stored' ) ; my $out = 'out/' . token(8) ; denied( transport( 'sftp', 'krw', 'key', 'get', $out, 'link-sftp/broken' ), qr/No such file|not found|does not exist/i ) ; check( !-s $out, 'Unexpected data via dangling link' ) ;
}, ['DATA-08-sftp-internal'] ) ;
test( 'DATA-08-rsync-links', 'rsync --links munges uploaded links, restores link values on download', sub {
    make_path( 'fixtures/link-rsync', 'out/link-rsync' ) ; writef( 'fixtures/link-rsync/target', 'test link target' ) ; symlink( 'target', 'fixtures/link-rsync/internal' ) or die $! ; symlink( 'absent', 'fixtures/link-rsync/broken' ) or die $! ;
    success( transport( 'rsync', 'krw', 'key', 'put', 'fixtures/link-rsync/', 'link-rsync/', undef, undef, ['--links'] ) ) ; my $path = '/jails/' . user('krw') . '/data/link-rsync' ; for my $pair ( [ 'internal', 'target' ], [ 'broken', 'absent' ] ) { my ( $n, $v ) = @$pair ; my $stored = execute_container( 'readlink', "$path/$n" ) ; $stored =~ s/\s+$// ; check( $stored eq "/rsyncd-munged/$v", 'Unexpected rsync link munging: ' . $stored ) ; }
    success( transport( 'rsync', 'krw', 'key', 'get', 'out/link-rsync/', 'link-rsync/', undef, undef, ['--links'] ) ) ; same( 'fixtures/link-rsync/target', 'out/link-rsync/target' ) ; for my $pair ( [ 'internal', 'target' ], [ 'broken', 'absent' ] ) { my ( $n, $v ) = @$pair ; check( -l "out/link-rsync/$n" && ( readlink("out/link-rsync/$n") // '' ) eq $v, 'Link not round-tripped' ) ; }
}, \@base ) ;
test( 'DATA-08-rsync-copy-links', 'rsync --copy-links cannot dereference a link into another account', sub {
    my $outside = '/jails/' . user('kro') . '/data/private.txt' ; my $dir = '/jails/' . user('krw') . '/data/link-sftp' ; execute_container( 'ln', '-s', $outside, "$dir/outside" ) ; my $out = 'out/' . token(8) ; my $r = transport( 'rsync', 'krw', 'key', 'get', $out, 'link-sftp/outside', undef, undef, ['--copy-links'] ) ; denied( $r, qr/No such file|symlink|not supported|refused|denied|invalid|not allowed|not a directory/i ) ; check( !-s $out, 'Unexpected dereferenced data' ) ; getcheck( 'sftp', 'kro', 'key', 'private.txt', 'fixtures/kro.private' ) ;
}, ['DATA-08-sftp-internal'] ) ;

# Sparse fixture, but transfers and SHA-256 still process 4 GiB + 1 byte per file.
for my $p (qw(sftp scp rsync)) { test( "DATA-09-big-$p", "Transfer 4 GiB + 1 byte via $p, verify bytes and SHA-256", sub {
      skip( 'Enable --big-file (requires substantial disk space and --timeout)', 'OPTIONAL' ) unless $big_file ;
      my $f = 'fixtures/big-boundary' ; if ( !-f $f ) { open my $fh, '>:raw', $f or die $! ; print {$fh} random_bytes(4096) ; seek( $fh, 4294967296 - 4096, 0 ) or die "Large seek failed: $!\n" ; print {$fh} random_bytes(4097) ; close $fh or die $! ; check( -s $f == 4294967297, 'Incorrect boundary fixture size' ) ; }
      my $remote = "big-boundary-$p" ; putcheck( $p, 'krw', 'key', $f, $remote ) ; success( sftp_ops( 'krw', 'key', "rm /data/$remote\n" ) ) ;
}, \@base ) ; }

# Explicit end-to-end timing sample; not an internal handshake profiler.
test( 'PERF-01', 'Sample small and 1MiB download durations for each protocol', sub {
    my @metrics ; my $f = 'fixtures/perf-1MiB' ; random_file( $f, 1048576 ) ; putcheck( 'sftp', 'krw', 'key', $f, 'perf-1MiB' ) ;
    for my $p (qw(sftp scp rsync)) { for my $case ( [ 'private.txt', 'fixtures/krw.private' ], [ 'perf-1MiB', $f ] ) { for ( 1 .. 3 ) { my $out = 'out/' . token(8) ; my $r = transport( $p, 'krw', 'key', 'get', $out, $case->[0] ) ; success($r) ; same( $case->[1], $out ) ; unlink $out ; push @metrics, { protocol => $p, bytes => 0 + ( -s $case->[1] ), seconds => $r->{seconds} } ; } } }
    writef( 'performance.json', $json->pretty->encode( \@metrics ) ) ; $meta{performance_samples} = \@metrics ; success( sftp_ops( 'krw', 'key', "rm /data/perf-1MiB\n" ) ) ;
}, \@base ) ;

# V3: multi-file transfers, real interruptions and rsync session profiling.
sub tree_manifest {
  my ($dir) = @_ ; my %m ; File::Find::find( { no_chdir => 1, wanted => sub { my $p = $File::Find::name ; return if $p eq $dir ; my $n = substr( $p, length($dir) + 1 ) ; if ( -d $p ) { $m{$n} = 'directory' ; } elsif ( -f $p ) { open my $f, '<:raw', $p or die $! ; $m{$n} = ( -s $p ) . ':' . Digest::SHA->new(256)->addfile($f)->hexdigest ; close $f ; } else { die "Unexpected entry $p\n" ; } } }, $dir ) ; return \%m ;
}
sub tree_equal { my ( $a, $b ) = @_ ; my $x = tree_manifest($a) ; my $y = tree_manifest($b) ; my $j = JSON::PP->new->canonical ; check( $j->encode($x) eq $j->encode($y), "Tree mismatch: $a / $b" ) ; }

sub lot_transfer {
  my ( $p, $direction, $local, $remote ) = @_ ; my ( $a, $o ) = auth( 'krw', 'key' ) ; my $u = user('krw') . '@127.0.0.1' ;
  if ( $p eq 'sftp' ) { my $line = $direction eq 'put' ? "put -R $local /data/$remote" : "get -R /data/$remote $local" ; return sftp_ops( 'krw', 'key', "$line\n" ) ; }
  make_path($local) if $p eq 'rsync' && $direction eq 'get' && !-d $local ;
  return transport( $p, 'krw', 'key', $direction, $p eq 'rsync' ? "$local/" : $local, $p eq 'rsync' ? "$remote/" : $remote, undef, undef, $p eq 'scp' ? ['-r'] : [] ) ;
}
for my $p (qw(sftp scp rsync)) { for my $count ( 10, 250, 1000 ) { test( "DATA-10-$p-$count", "$p: recursive lot of $count files, exact tree and SHA-256", sub {
        skip( '1000-file lot is reserved for full/stress or explicit filter', 'OPTIONAL' ) if $count == 1000 && $suite eq 'normal' && !defined($filter) ;
        my $src = "fixtures/lot-$p-$count" ; my $dst = "out/lot-$p-$count" ; my $remote = "lot-$p-$count" ; make_path( "$src/nested/empty", "$src/other" ) ;
        for my $i ( 1 .. $count ) { my $sub = $i % 3 == 0 ? 'nested' : $i % 3 == 1 ? 'other' : '' ; my $name = sprintf( 'file-%05d', $i ) ; $name = ".$name" if $i % 11 == 0 ; writef( "$src/$sub/$name", random_bytes( $i % 7 == 0 ? 0 : ( $i % 5 == 0 ? 16384 : 128 ) ) ) ; }
        success( lot_transfer( $p, 'put', $src, $remote ) ) ; success( lot_transfer( $p, 'get', $dst, $remote ) ) ; tree_equal( $src, $dst ) ;

        # Independent server-side tree check via rsync is unnecessary: exact round-trip manifest includes extras and empty dirs.
}, \@base ) ; } }
sub remote_size { my ($path) = @_ ; my $r = docker_result( 'exec', $container, 'sh', '-c', 'if [ -f "$1" ]; then stat -c %s "$1"; else echo 0; fi', 'sh', $path ) ; success($r) ; check( $r->{out} =~ /^\s*(\d+)\s*$/, 'Invalid remote size' ) ; return 0 + $1 ; }
sub local_size { my $p = shift ; return -f $p ? 0 + ( -s $p ) : 0 ; }
sub prefix_digest { my ( $file, $n ) = @_ ; open my $f, '<:raw', $file or die $! ; my $h = Digest::SHA->new(256) ; while ($n) { my $want = $n > 1048576 ? 1048576 : $n ; my $got = read( $f, my $b, $want ) ; check( defined($got) && $got > 0, 'Short prefix' ) ; $h->add($b) ; $n -= $got ; } close $f ; return $h->hexdigest ; }
sub remote_prefix { my ( $file, $n ) = @_ ; my $s = execute_container( 'sh', '-c', 'head -c "$2" "$1" | sha256sum', 'sh', $file, $n ) ; check( $s =~ /^([0-9a-f]{64})\s/, 'Invalid remote prefix hash' ) ; return $1 ; }
sub stat_number { my ( $out, $label ) = @_ ; my ($v) = $out =~ /^\Q$label\E:\s+([\d,]+)/m ; check( defined($v), "Missing rsync stat: $label" ) ; $v =~ s/,//g ; return 0 + $v ; }
my @resume_metrics ;
sub resume_record { my ($m) = @_ ; push @resume_metrics, $m ; writef( 'resume.json', $json->pretty->encode( \@resume_metrics ) ) ; }

# The threshold is based on logical bytes written, checked again against the
# stable retained prefix after interruption. Never assume an exact cutoff.
sub resume_plan {
  my ($full) = @_ ; my $target = int( ( $full * $resume_at_percent + 99 ) / 100 ) ;

  # Budget roughly half the client timeout for the first transfer. Raise only
  # the artificial throttle for larger fixtures; resume itself is unthrottled.
  my $budget = $timeout * 0.5 - 2 ;                  $budget = 1   if $budget < 1 ;
  my $rate   = int( $target / 1024 / $budget ) + 1 ; $rate   = 512 if $rate < 512 ;
  return ( $target, $rate ) ;
}
sub resume_threshold { my ( $n, $target, $full ) = @_ ; return ( $n && $n >= $target && $n < $full ) ? $n : 0 ; }
sub resume_metrics { my ( $full, $target, $rate, $observed, $n ) = @_ ; return ( full_bytes => $full, target_percent => $resume_at_percent, target_bytes => $target, observed_bytes => $observed, partial_bytes => $n, partial_percent => 0 + sprintf( '%.3f', 100 * $n / $full ), remaining_bytes => $full - $n, initial_bandwidth_kib_s => $rate ) ; }

sub check_resume_rsync {
  my ( $matched, $literal, $n, $expected ) = @_ ;

  # Rsync block matching may leave a small unmatched tail in the partial.
  check( $matched > 0                     && $matched >= $n - 65536, 'Rsync did not reuse the retained prefix (64 KiB block tolerance)' ) ;
  check( $matched + $literal == $expected && $literal < $expected,   'Rsync matched/literal bytes inconsistent with resumed payload' ) ;
}

sub interrupt_when {
  my ( $job, $observe, $max_observe ) = @_ ; my $deadline = $job->{start_mono} + $job->{limit} - 1 ;
  $deadline = mono() + $max_observe if defined($max_observe) && mono() + $max_observe < $deadline ;
  my $observed ;
  while ( mono() < $deadline && !$interrupted ) { $observed = $observe->() ; last if $observed ; last if -s "$job->{base}.stderr" && readf("$job->{base}.stderr") =~ /Permission denied \(|kex_exchange_identification|Connection refused/ ; sleep .15 ; }

  # Signal the client first, permitting rsync's partial-file cleanup.
  my $signalled = kill 'TERM', $job->{pid} ; my $r = finish($job) ; check( $observed, 'No proven in-progress transfer at target before interruption' ) ; check( $signalled && $r->{rc} > 0 && $r->{rc} != 124, 'Expected interrupted client, not success or timeout' ) ; return $observed ;
}
sub wait_partial { my ( $probe, $full ) = @_ ; my $prev = -1 ; my $stable = 0 ; for ( 1 .. 30 ) { my $n = $probe->() ; $stable = ( $n == $prev ) ? $stable + 1 : 0 ; return $n if $n > 0 && $n < $full && $stable >= 3 ; $prev = $n ; sleep .25 ; } die "No nonempty incomplete partial file survived\n" ; }
for my $p (qw(rsync sftp)) { for my $direction (qw(put get)) { for my $kind (qw(single batch)) { test( "DATA-11-$p-$direction-$kind", "$p $direction $kind: interrupt active file, resume and verify exact data", sub {
          my $name = "resume-$p-$direction-$kind" ; my $src = "fixtures/$name" ; my $dst = "out/$name" ; my $rdir = "/data/$name" ; my $hostdir = '/jails/' . user('krw') . $rdir ; my $batch = $kind eq 'batch' ; my @names = $batch ? qw(00-done 10-large 20-pending) : ('10-large') ; my $full = $large_mib * 1048576 ; my ( $target, $rate ) = resume_plan($full) ;
          make_path( $src, $dst ) ; random_file( "$src/10-large", $full ) ; if ($batch) { writef( "$src/00-done", random_bytes(4096) ) ; writef( "$src/20-pending", random_bytes(4096) ) ; }
          my ( $a, $o ) = auth( 'krw', 'key' ) ; my $u = user('krw') . '@127.0.0.1' ; my $e = join( ' ', map { quote($_) } ( 'ssh', @$a ) ) ; my $rr = "$u\::data/$name/" ;
          if ( $direction eq 'get' ) { success( lot_transfer( 'rsync', 'put', $src, $name ) ) ; } else { success( sftp_ops( 'krw', 'key', "mkdir $rdir\n" ) ) ; }
          my $upload = $direction eq 'put' ; my $partial = $p eq 'rsync' ? '.rsync-partial/10-large' : '10-large' ; my $part_probe = sub { $upload ? remote_size("$hostdir/$partial") : local_size("$dst/$partial")  } ;
          my $completed_probe = sub { $upload ? remote_size("$hostdir/00-done") : local_size("$dst/00-done")  } ; my $pending_probe = sub { $upload ? remote_size("$hostdir/20-pending") : local_size("$dst/20-pending")  } ;
          my $job ; if ( $p eq 'rsync' ) { my @paths = $upload ? ( "$src/", $rr ) : ( $rr, "$dst/" ) ; $job = spawn( $o, $rsync, '-rt', '--partial-dir=.rsync-partial', '--no-whole-file', "--bwlimit=$rate", '-e', $e, @paths ) ; }
          else { my $lines = join( '', map { $upload ? "put $src/$_ $rdir/$_\n" : "get $rdir/$_ $dst/$_\n" } @names ) ; $job = spawn( { %$o, input => $lines }, 'sftp', @$a, '-l', 8 * $rate, '-b', '-', $u ) ; }
          my $observed = interrupt_when( $job, sub { return 0 if $batch && ( $completed_probe->() != 4096 || $pending_probe->() != 0 ) ; my $n ; if ( $p eq 'rsync' ) {
                if ($upload) { my $r = docker_result( 'exec', $container, 'sh', '-c', q{for f in "$1"/.10-large.*; do if [ -f "$f" ]; then stat -c %s "$f"; exit; fi; done; echo 0}, 'sh', $hostdir ) ; success($r) ; ($n) = $r->{out} =~ /^(\d+)/ ; }
                else { my @f = glob("$dst/.10-large.*") ; $n = @f ? local_size( $f[0] ) : 0 ; } }
              else { $n = $part_probe->() ; } return resume_threshold( $n, $target, $full ) ; } ) ;
          my $n = wait_partial( $part_probe, $full ) ; check( $n >= $target, 'Retained partial fell below interruption target' ) ; check( !$batch || $completed_probe->() == 4096, 'Completed file missing after interruption' ) ; check( !$batch || $pending_probe->() == 0, 'Pending file unexpectedly transferred' ) ;
          my $hash = $upload ? remote_prefix( "$hostdir/$partial", $n ) : prefix_digest( "$dst/$partial", $n ) ; check( $hash eq prefix_digest( "$src/10-large", $n ), 'Partial prefix mismatch' ) ;
          if ($batch) { my $h = $upload ? remote_prefix( "$hostdir/00-done", 4096 ) : prefix_digest( "$dst/00-done", 4096 ) ; check( $h eq prefix_digest( "$src/00-done", 4096 ), 'Completed file corrupt before resume' ) ; }
          my %metric = ( id => "DATA-11-$p-$direction-$kind", protocol => $p, direction => $direction, kind => $kind, resume_metrics( $full, $target, $rate, $observed, $n ) ) ;
          if ( $p eq 'rsync' ) { my @paths = $upload ? ( "$src/", $rr ) : ( $rr, "$dst/" ) ; my $r = run( $o, $rsync, '-rt', '--stats', '--partial-dir=.rsync-partial', '--no-whole-file', '-e', $e, @paths ) ; success($r) ; my $matched = stat_number( $r->{out}, 'Matched data' ) ; my $literal = stat_number( $r->{out}, 'Literal data' ) ; my $files = stat_number( $r->{out}, 'Number of regular files transferred' ) ; check_resume_rsync( $matched, $literal, $n, $full + ( $batch ? 4096 : 0 ) ) ; check( $files == ( $batch ? 2 : 1 ), 'Completed file was retransferred or pending file missing' ) ; @metric{qw(matched_bytes literal_bytes files_transferred)} = ( $matched, $literal, $files ) ; }
          else { my $lines = $upload ? "reput $src/10-large $rdir/10-large\n" : "reget $rdir/10-large $dst/10-large\n" ; if ($batch) { $lines .= $upload ? "put $src/20-pending $rdir/20-pending\n" : "get $rdir/20-pending $dst/20-pending\n" ; } success( sftp_ops( 'krw', 'key', $lines ) ) ; $metric{completed_file_skipped_by_client} = JSON::PP::true if $batch ; }
          if ($upload) { success( lot_transfer( 'rsync', 'get', $dst, $name ) ) ; } tree_equal( $src, $dst ) ; resume_record( \%metric ) ;
}, \@base ) ; } } }

# SCP is not a resumable protocol interface; demonstrate safe explicit full retry.
test( 'DATA-11-scp-retry', 'SCP interrupted upload then complete restart, exact SHA-256', sub {
    my ( $a, $o ) = auth( 'krw', 'key' ) ; my $remote = 'scp-retry-large' ; my $path = '/jails/' . user('krw') . '/data/' . $remote ; my $full = -s 'fixtures/large' ; my $j = spawn( $o, 'scp', @$a, '-l', '4096', 'fixtures/large', user('krw') . "\@127.0.0.1:/data/$remote" ) ; interrupt_when( $j, sub { my $n = remote_size($path) ; return $n >= 262144 && $n < $full / 2 ? $n : 0 ; }, 30 ) ; putcheck( 'scp', 'krw', 'key', 'fixtures/large', $remote ) ; }, \@base ) ;

# Timestamp stdout/stderr without ever touching the SSH binary stream. Wrapper is
# used only around the local rsync command; ssh debug goes to rsync stderr.
sub trace_wrapper {
  my $path = "$root/rsync-trace.pl" ; writef( $path, <<'TRACE' ) ;
use strict;use warnings;use IO::Select;use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);use POSIX qw(_exit);
my $trace=shift @ARGV;open my $log,'>',$trace or die $!;select((select($log),$|=1)[0]);my $t=clock_gettime(CLOCK_MONOTONIC);sub mark {my($kind,$line)=@_;printf {$log} "%.6f\t%s\t%s\n",clock_gettime(CLOCK_MONOTONIC)-$t,$kind,$line;}
pipe(my $or,my $ow) or die $!;pipe(my $er,my $ew) or die $!;my $pid=fork();die $! unless defined $pid;if(!$pid){close $or;close $er;open STDOUT,'>&',$ow or _exit(125);open STDERR,'>&',$ew or _exit(125);close $ow;close $ew;exec {$ARGV[0]} @ARGV or _exit(127);}
close $ow;close $ew;my $sel=IO::Select->new($or,$er);my %buf;my %kind=(fileno($or)=>'stdout',fileno($er)=>'stderr');mark('event','START');while($sel->count){for my $f($sel->can_read){my $id=fileno($f);my $n=sysread($f,my $b,8192);die $! unless defined $n;if(!$n){mark($kind{$id},$buf{$id}) if length($buf{$id}//'');$sel->remove($f);close $f;next;}my $out=$kind{$id} eq 'stdout'?\*STDOUT:\*STDERR;print {$out} $b;$buf{$id}.=$b;while($buf{$id}=~s/^(.*?)[\r\n]+//){mark($kind{$id},$1);}}}waitpid($pid,0);my $s=$?;mark('event','EXIT');exit(($s&127)?128+($s&127):$s>>8);
TRACE
  return $path ;
}
test( 'PERF-02', 'rsync: fixed session overhead vs per-file cost, upload/download and no-op', sub {
    my $wrapper = trace_wrapper() ; my @metrics ; my $src = 'fixtures/perf-lot' ; make_path($src) ; for ( 1 .. 100 ) { writef( sprintf( '%s/f%03d', $src, $_ ), random_bytes(4096) ) ; }
    my ( $a, $o ) = auth( 'krw', 'key' ) ; my $u = user('krw') . '@127.0.0.1::data' ; my $seq = 0 ; my $keepalive = 5 ;
    my $measure = sub { my ( $label, $direction, $count, @paths ) = @_ ; my $file = sprintf( 'logs/PERF-02-trace-%03d.tsv', ++$seq ) ; # manually pace wrapper, since executable is Perl, not rsync
      wait_ssh( 0, 0 ) ; ++$ssh_count ; my $shell = join( ' ', map { quote($_) } ( 'ssh', '-vv', '-o', "ServerAliveInterval=$keepalive", @$a ) ) ; my $r = run( $o, $^X, $wrapper, $file, $rsync, '-rt', '--stats', '--outbuf=L', '--out-format=FILE_DONE %n %b', '-e', $shell, @paths ) ; success($r) ;
      my %m = ( case => $label, direction => $direction, files => $count, server_alive_interval => $keepalive, seconds => $r->{seconds}, trace => $file, literal_bytes => stat_number( $r->{out}, 'Literal data' ), files_transferred => stat_number( $r->{out}, 'Number of regular files transferred' ) ) ;
      my @done ; for my $line ( split /\n/, readf($file) ) { my ( $t, $stream, $msg ) = split /\t/, $line, 3 ; next unless defined $msg ; $m{authenticated_at} //= 0 + $t if $msg =~ /Authenticated to / ; $m{command_sent_at} //= 0 + $t if $msg =~ /Sending command:/ ; push @done, 0 + $t if $stream eq 'stdout' && $msg =~ /^FILE_DONE f\d{3} \d+/ ; $m{ssh_exit_at} = 0 + $t if $msg =~ /Exit status \d+/ ; $m{process_exit_at} = 0 + $t if $stream eq 'event' && $msg eq 'EXIT' ; }
      if (@done) { $m{first_file_at} = $done[0] ; $m{last_file_at} = $done[-1] ; $m{after_last_file_seconds} = $m{process_exit_at} - $done[-1] if defined $m{process_exit_at} ; }
      push @metrics, \%m ; writef( 'rsync-performance.json', $json->pretty->encode( \@metrics ) ) ; return \%m ; } ;
    for my $n ( 1, 10, 100 ) { my @f = map { sprintf( 'f%03d', $_ ) } 1 .. $n ; my $dir = "perf-batch-$n" ; success( sftp_ops( 'krw', 'key', "mkdir /data/$dir\n" ) ) ; my $out = "out/$dir" ; make_path($out) ; my @locals = map {"$src/$_"} @f ; my $m = $measure->( "batch-$n", 'put', $n, @locals, "$u/$dir/" ) ; check( $m->{files_transferred} == $n, 'Unexpected upload file count' ) ; $m = $measure->( "batch-$n", 'get', $n, "$u/$dir/", "$out/" ) ; check( $m->{files_transferred} == $n, 'Unexpected download file count' ) ; for (@f) { same( "$src/$_", "$out/$_" ) ; } my $noop = $measure->( "unchanged-$n", 'put', $n, @locals, "$u/$dir/" ) ; check( $noop->{literal_bytes} == 0, 'No-op transmitted literal data' ) ; }
    my $dir = 'perf-individual' ; success( sftp_ops( 'krw', 'key', "mkdir /data/$dir\n" ) ) ; make_path("out/$dir") ; for ( 1 .. 10 ) { my $f = sprintf( 'f%03d', $_ ) ; $measure->( 'individual-10', 'put', 1, "$src/$f", "$u/$dir/$f" ) ; $measure->( 'individual-10', 'get', 1, "$u/$dir/$f", "out/$dir/$f" ) ; same( "$src/$f", "out/$dir/$f" ) ; }
    for my $interval ( 0, 1, 5, 15 ) { $keepalive = $interval ; for my $rep ( 1 .. 2 ) { my $out = "out/keepalive-$interval-$rep" ; my $m = $measure->( "keepalive-$interval", 'get', 1, "$u/perf-batch-1/f001", $out ) ; same( "$src/f001", $out ) ; } }
    my $md = "| Case | Direction | Sessions | Files | Sum client seconds |\n|---|---|---:|---:|---:|\n" ; my %groups ; for my $m (@metrics) { push @{ $groups{"$m->{case}|$m->{direction}"} }, $m ; } for my $k ( sort keys %groups ) { my ( $label, $dir ) = split /\|/, $k ; my ( $files, $seconds ) = ( 0, 0 ) ; for ( @{ $groups{$k} } ) { $files += $_->{files} ; $seconds += $_->{seconds} ; } $md .= sprintf( "| %s | %s | %d | %d | %.3f |\n", $label, $dir, scalar @{ $groups{$k} }, $files, $seconds ) ; } writef( 'rsync-performance.md', $md ) ; print "\n$md\n" ;
}, \@base ) ;

# The auxiliary clients use a separate known_hosts file and never alter main SSH config.
sub diagnostic_client_args {
  my ( $a, $role, $hk ) = @_ ; my $kh = "$a->{dir}/known_hosts" ;
  writef( $kh, "[127.0.0.1]:$a->{port} $hk\n" ) ;
  return ( '-F', '/dev/null', '-o', "Port=$a->{port}", '-o', 'StrictHostKeyChecking=yes', '-o', "UserKnownHostsFile=$kh", '-o', 'GlobalKnownHostsFile=/dev/null', '-o', 'IdentityAgent=none', '-o', 'IdentitiesOnly=yes', '-o', 'ConnectTimeout=5', '-o', 'BatchMode=yes', '-o', 'ControlMaster=no', '-o', 'LogLevel=VERBOSE', '-i', "keys/$role" ) ;
}

sub diagnostic_transfer {
  my ( $a, $role, $hk, $proto, $direction, $local, $remote ) = @_ ;
  my @args = diagnostic_client_args( $a, $role, $hk ) ; my $u = user($role) . '@127.0.0.1' ;
  if ( $proto eq 'sftp' ) { my $line = $direction eq 'get' ? qq{get "/data/$remote" "$local"} : qq{put "$local" "/data/$remote"} ; return run( { input => "$line\n" }, 'sftp', @args, '-b', '-', $u ) ; }
  if ( $proto eq 'scp' ) { return run( {}, 'scp', @args, $direction eq 'get' ? ( "$u:/data/$remote", $local ) : ( $local, "$u:/data/$remote" ) ) ; }
  my $shell = join( ' ', map { quote($_) } ( 'ssh', @args ) ) ;
  return run( {}, $rsync, '-rt', '-e', $shell, $direction eq 'get' ? ( "$u\::data/$remote", $local ) : ( $local, "$u\::data/$remote" ) ) ;
}

# Both storage backends are exercised independently of --storage, with identical checks.
# An independent helper container represents a second consumer of the same storage;
# for bind mounts also prove direct host-originated content and, where permitted,
# direct host reads. No Docker-internal volume paths are accessed.
my @mount_metrics ;

sub mount_record {
  my ( $kind, $step, %details ) = @_ ; push @mount_metrics, { storage => $kind, step => $step, %details } ;
  writef( 'mounts.json', $json->pretty->encode( \@mount_metrics ) ) ;
}

sub mount_helper {
  my ( $source, $mode, $script, @args ) = @_ ;
  return docker( 'run', '--rm', @platform_args, '--entrypoint', '/bin/sh', storage_mount( $source, '/exchange', $mode ), $pinned, '-ec', $script, 'sh', @args ) ;
}

sub mount_check_mapping {
  my ($a) = @_ ; my $i = $json->decode( docker( 'inspect', $a->{name} ) )->[0] ; my @observed ;
  my @expected = ( [ $a->{hkvol}, '/hostkeys', 'rw' ], map { [ $a->{data_volumes}{$_}, '/jails/' . user($_) . '/data', $users{$_}{mode} ] } @{ $a->{roles} } ) ;
  for my $e (@expected) { my ( $source, $dst, $mode ) = @$e ; my @m = grep { $_->{Destination} eq $dst } @{ $i->{Mounts} } ;
    check( @m == 1,                         "Expected one mount at $dst" ) ; my $m = $m[0] ;
    check( $m->{Type} eq $a->{storage},     "Wrong mount type at $dst" ) ;
    check( ( $mode eq 'rw' ) == !!$m->{RW}, "Wrong mount mode at $dst" ) ;
    if ( $a->{storage} eq 'volume' ) { check( ( $m->{Name} // '' ) eq $source, "Wrong named volume at $dst" ) ; }
    else {    # Docker Desktop may present its own VM prefix for the same host path.
      my $reported = $m->{Source} // '' ; check( $reported eq $source || $reported =~ m{^(?:/host_mnt|/run/desktop/mnt/host)\Q$source\E$}, "Wrong bind source at $dst: $reported" ) ;
    }
    push @observed, { type => $m->{Type}, source => $source, destination => $dst, mode => $mode } ;
  }
  return \@observed ;
}

# Read the same file from the account, server root and independent root helper.
# Only an independently reproduced Docker Desktop root-view discrepancy may
# relax a root-view assertion. The actual account view is always mandatory.
sub mount_stat_value {
  my ($value) = @_ ; $value =~ s/\s+$// ; check( $value =~ /^\d+:\d+:\d{3,4}$/, "Invalid mount stat: $value" ) ; return $value ;
}

sub mount_owner_views {
  my ( $a, $role, $file ) = @_ ; my $u = $users{$role}{uid} ; my $path = '/jails/' . user($role) . '/data/' . $file ;
  return {
    account     => mount_stat_value( docker( 'exec', '--user', "$u:$u", $a->{name}, 'stat', '-c', '%u:%g:%a', $path ) ),
    server_root => mount_stat_value( docker( 'exec', '--user', '0:0',   $a->{name}, 'stat', '-c', '%u:%g:%a', $path ) ),
    helper_root => mount_stat_value( mount_helper( $a->{data_volumes}{$role}, 'ro', q{stat -c '%u:%g:%a' "/exchange/$1"}, $file ) ),
  } ;
}

sub mount_owner_policy {
  my ( $expected, $views, $calibrated, $required_mode ) = @_ ;
  my ( $account_owner, $account_mode ) = $views->{account} =~ /^(\d+:\d+):(\d{3,4})$/ ;
  return "account view $views->{account}, expected $expected"  if !defined($account_owner) || $account_owner ne $expected ;
  return "account mode $account_mode, expected $required_mode" if defined($required_mode) && $account_mode ne $required_mode ;
  for my $observer (qw(server_root helper_root)) {
    my ( $owner, $mode ) = $views->{$observer} =~ /^(\d+:\d+):(\d{3,4})$/ ;
    return "$observer mode differs: $views->{$observer}, account $views->{account}" if !defined($mode) || $mode ne $account_mode ;
    next                                                                            if $owner eq $expected ;
    next                                                                            if $owner eq '0:0' && $calibrated->{$observer} ;
    return "$observer view $views->{$observer}, expected $expected (no matching calibration)" ;
  }
  return '' ;
}

sub mount_owner_probe {
  my ( $a, $kind ) = @_ ; my $uid = $users{krw}{uid} ; my $dir = '/jails/' . user('krw') . '/data' ;
  my $desktop = 0 ; my $os = 'not queried (non-macOS or non-bind)' ;
  if ( $kind eq 'bind' && $^O eq 'darwin' ) {
    $os      = docker( 'info', '--format', '{{.OperatingSystem}}' ) ; $os =~ s/\s+$// ;
    $desktop = $os                                                        =~ /Docker Desktop/i ? 1 : 0 ;
  }
  my $path = docker( 'exec', '--user', "$uid:$uid", $a->{name}, 'sh', '-ec', q{umask 077; f=$(mktemp "$1/.ownership-probe.XXXXXX"); printf '%s\n' 'acceptance ownership probe' > "$f"; printf '%s\n' "$f"}, 'sh', $dir ) ;
  $path =~ s/\s+$// ; check( $path =~ m{^\Q$dir\E/(\.ownership-probe\.[A-Za-z0-9]+)$}, 'Unexpected ownership probe path' ) ; my $file = $1 ;
  my $views = mount_owner_views( $a, 'krw', $file ) ; my %calibrated ;

  # Calibrate each root observer separately, only for the precise 0:0:600
  # discrepancy reproduced on an actual account-created 0600 witness.
  if ( $desktop && $views->{account} eq "$uid:$uid:600" ) {
    for my $observer (qw(server_root helper_root)) { $calibrated{$observer} = 1 if $views->{$observer} eq '0:0:600' ; }
  }
  mount_record( $kind, 'ownership-calibration', client_os => $^O, docker_os => $os, expected => "$uid:$uid:600", views => $views, calibrated_root_views => [ sort keys %calibrated ] ) ;
  my $why = mount_owner_policy( "$uid:$uid", $views, \%calibrated, '600' ) ;
  docker( 'exec', '--user', "$uid:$uid", $a->{name}, 'rm', '--', $path ) ;
  check( !$why, "Ownership probe failed: $why" ) ;
  return \%calibrated ;
}

sub exercise_mounts {
  my ($kind) = @_ ; my $a = aux_create_storage( $kind, "mount-$kind", qw(krw kro) ) ;
  my $uid = $users{krw}{uid} ; my $witness = "host-origin-$kind-" . token(12) ; my $expected = "fixtures/mount-$kind-origin" ; writef( $expected, "$witness\n" ) ;

  # Seed the bind directory directly before its ownership is assigned to the
  # synthetic account; this proves the host path really is shared with Docker.
  my $direct_write = 0 ;
  aux_isolate( $a, $pinned, sub { my ( $r, $source ) = @_ ; if ( $kind eq 'bind' && $r eq 'krw' ) { writef( "$source/origin.txt", "$witness\n" ) ; $direct_write = 1 ; } } ) ;
  my $rw = $a->{data_volumes}{krw} ; my $ro = $a->{data_volumes}{kro} ;
  mount_helper( $rw, 'rw', q{if [ "$3" = 1 ]; then test "$(cat /exchange/origin.txt)" = "$1"; else printf '%s\n' "$1" > /exchange/origin.txt; fi; chown "$2:$2" /exchange/origin.txt; chmod 0644 /exchange/origin.txt}, $witness, $uid, $direct_write ) ;
  mount_record( $kind, 'external-seed', direct_host_write => $direct_write ? JSON::PP::true : JSON::PP::false ) ;
  aux_launch($a) ; my $hk = aux_ready($a) ; mount_record( $kind, 'mount-mapping', mounts => mount_check_mapping($a) ) ;
  my $calibrated = mount_owner_probe( $a, $kind ) ;
  my $get = sub { my ( $role, $p, $file, $src ) = @_ ; my $out = 'out/' . token(8) ; success( diagnostic_transfer( $a, $role, $hk, $p, 'get', $out, $file ) ) ; same( $src, $out ) ; unlink $out ; } ;
  my $digest = sub { my ( $src, $file ) = @_ ; my $h = mount_helper( $src, 'ro', q{sha256sum "/exchange/$1"}, $file ) ; check( $h =~ /^([a-f0-9]{64})\s/, 'Invalid helper digest' ) ; return $1 ; } ;
  my $hash   = sub { my $f = shift ; return prefix_digest( $f, -s $f ) ; } ;
  my $rohash = $hash->('fixtures/kro.private') ; my $before = $digest->( $ro, 'private.txt' ) ; check( $before eq $rohash, 'RO fixture differs before test' ) ;
  my @files ;

  for my $p (qw(sftp scp rsync)) {
    $get->( 'krw', $p, 'origin.txt', $expected ) ; $get->( 'kro', $p, 'private.txt', 'fixtures/kro.private' ) ;
    my $local = "fixtures/mount-$kind-$p" ; writef( $local, random_bytes(16384) ) ; my $file = "uploaded-$p" ;
    success( diagnostic_transfer( $a, 'krw', $hk, $p, 'put', $local, $file ) ) ; $get->( 'krw', $p, $file, $local ) ;
    check( $digest->( $rw, $file ) eq $hash->($local), "Independent storage digest mismatch for $p" ) ;
    my $views = mount_owner_views( $a, 'krw', $file ) ; my $why = mount_owner_policy( "$uid:$uid", $views, $calibrated, undef ) ;
    mount_record( $kind, 'uploaded-ownership', protocol => $p, expected_owner => "$uid:$uid", views => $views, accepted => $why ? JSON::PP::false : JSON::PP::true ) ;
    check( !$why, "Wrong uploaded ownership for $p: $why" ) ;
    my $direct_read = 0 ;
    if ( $kind eq 'bind' && -r "$rw/$file" ) { same( $local, "$rw/$file" ) ; $direct_read = 1 ; }
    denied( diagnostic_transfer( $a, 'kro', $hk, $p, 'put', $local, "forbidden-$p" ) ) ;
    denied( diagnostic_transfer( $a, 'kro', $hk, $p, 'put', $local, 'private.txt' ) ) ;
    mount_helper( $ro, 'ro', q{test ! -e "/exchange/$1" && test ! -e "/exchange/$2"}, "forbidden-$p", $file ) ;
    check( $digest->( $ro, 'private.txt' ) eq $before, 'RO overwrite mutated bytes' ) ;
    my $leak = 'out/' . token(8) ; denied( diagnostic_transfer( $a, 'kro', $hk, $p, 'get', $leak, $file ) ) ; check( !-s $leak, 'Cross-account download returned bytes' ) ; unlink $leak if -e $leak ;
    push @files, [ $p, $file, $local ] ; mount_record( $kind, 'protocol', protocol => $p, sha256 => $hash->($local), owner => "$uid:$uid", ownership_views => $views, direct_host_read => $direct_read ? JSON::PP::true : JSON::PP::false ) ;
  }
  denied( aux_sftp( $a, 'kro', 'key', $hk, "rm /data/private.txt\n" ) ) ;
  check( $digest->( $ro, 'private.txt' ) eq $before, 'RO deletion mutated data' ) ;
  for my $r (qw(krw kro)) { my $u = $users{$r}{uid} ; my $views = mount_owner_views( $a, $r, 'private.txt' ) ;
    my $why = mount_owner_policy( "$u:$u", $views, {}, '600' ) ; mount_record( $kind, 'existing-ownership', role => $r, views => $views, accepted => $why ? JSON::PP::false : JSON::PP::true ) ; check( !$why, "Existing owner/mode changed for $r: $why" ) ; }
  mount_record( $kind, 'permissions-and-isolation' ) ;

  # Update data from a separate consumer while the SSH server is still running.
  my $update        = "external-update-" . token(12) ; writef( $expected, "$update\n" ) ;
  my $direct_update = 0 ;
  if ( $kind eq 'bind' ) {
    if ( open my $f, '>:raw', "$rw/origin.txt" ) { print {$f} "$update\n" or die "Write bind witness: $!" ; close $f or die "Close bind witness: $!" ; $direct_update = 1 ; }
    else                                         { check( $!{EACCES} || $!{EPERM}, "Cannot update bind witness: $!" ) ; }
  }
  mount_helper( $rw, 'rw', q{if [ "$2" = 1 ]; then test "$(cat /exchange/origin.txt)" = "$1"; else printf '%s\n' "$1" > /exchange/origin.txt; fi}, $update, $direct_update ) ;
  for my $p (qw(sftp scp rsync)) { $get->( 'krw', $p, 'origin.txt', $expected ) ; }
  mount_record( $kind, 'live-external-update', direct_host_write => $direct_update ? JSON::PP::true : JSON::PP::false ) ;

  # Destroy only this container; do not remove its data or identity storage.
  my $old_id = $json->decode( docker( 'inspect', $a->{name} ) )->[0]{Id} ; aux_remove($a) ; aux_launch($a) ; my $new = aux_ready($a) ;
  my $new_id = $json->decode( docker( 'inspect', $a->{name} ) )->[0]{Id} ; check( $old_id ne $new_id, 'Container was not recreated' ) ;
  check( hk_value($new) eq hk_value($hk), 'Persistent host key changed' ) ; mount_check_mapping($a) ;
  for my $f (@files) { my ( $p, $file, $local ) = @$f ; $get->( 'krw', $p, $file, $local ) ; check( $digest->( $rw, $file ) eq $hash->($local), 'Persistent upload digest differs' ) ; $get->( 'kro', $p, 'private.txt', 'fixtures/kro.private' ) ; }
  $get->( 'krw', 'sftp', 'origin.txt', $expected ) ; check( $digest->( $ro, 'private.txt' ) eq $before, 'Persistent RO data changed' ) ;
  mount_record( $kind, 'recreation', old_container => $old_id, new_container => $new_id, host_identity_preserved => JSON::PP::true ) ; aux_remove($a) ;
}
for my $backend (qw(volume bind)) {
  my $kind = $backend ; test( "MOUNT-01-$kind", "$kind: external visibility, SHA-256, RO/RW, isolation and persistence", sub { exercise_mounts($kind)  }, ['FIX-01'] ) ;
}

# Capacity checks are intentionally limited to a small, isolated tmpfs. No I/O stress.
sub bounded_capacity {
  my ( $a, $path ) = @_ ; my $mi = docker( 'exec', $a->{name}, 'cat', '/proc/self/mountinfo' ) ;
  my @mounts = grep { my @f = split /\s+/ ; @f > 5 && $f[4] eq $path } split /\n/, $mi ;
  check( @mounts == 1 && $mounts[0] =~ / - tmpfs /, 'Safety guard: expected dedicated tmpfs mount' ) ;
  my $df = docker( 'exec', $a->{name}, 'df', '-Pk', $path ) ; my @rows = grep {/\S/} split /\n/, $df ; my @f = split /\s+/, $rows[-1] ;
  check( @f >= 6 && $f[1] =~ /^\d+$/ && $f[3] =~ /^\d+$/ && $f[-1] eq $path, 'Safety guard: cannot verify tmpfs capacity' ) ;
  check( $f[1] == 16384 && $f[3] <= $f[1], 'Safety guard: tmpfs size is not exactly 16 MiB' ) ;
  return { capacity_kib => 0 + $f[1], available_kib => 0 + $f[3], used_kib => 0 + $f[2] } ;
}
test( 'OPS-01', 'Bounded 16 MiB tmpfs: ENOSPC, read/isolation, overwrite and recovery', sub {
    my $a    = aux_create( 'capacity', 'krw', 'orw' ) ; $a->{tmpfs_roles}{krw} = 1 ; aux_isolate( $a, $pinned ) ; aux_launch($a) ; my $hk = aux_ready($a) ;
    my $path = '/jails/' . user('krw') . '/data' ; my $uid = $users{krw}{uid} ;
    my @metrics ; my $record = sub { my ( $step, %data ) = @_ ; push @metrics, { step => $step, %data } ; writef( 'capacity.json', $json->pretty->encode( \@metrics ) ) ; } ;
    my $capacity = sub { bounded_capacity( $a, $path )  } ;
    my $xfer     = sub { diagnostic_transfer( $a, @_ )  } ;    # role, key, protocol, direction, local, remote
    my $get = sub { my ( $role, $p, $remote, $expected ) = @_ ; my $out = 'out/' . token(8) ; success( $xfer->( $role, $hk, $p, 'get', $out, $remote ) ) ; same( $expected, $out ) ; unlink $out ; } ;
    my $put    = sub { my ( $role, $p, $local, $remote ) = @_ ; success( $xfer->( $role, $hk, $p, 'put', $local, $remote ) ) ; } ;
    my $remove = sub { my ($file) = @_ ; success( aux_sftp( $a, 'krw', 'key', $hk, "rm /data/$file\n" ) ) ; } ;
    my $before = $capacity->() ; $record->( 'bounded-mount', %$before ) ;

    # Only a synthetic data directory, never customer data. Verify access under the real SSH UID.
    random_file( 'fixtures/capacity-payload', 131072 ) ; random_file( 'fixtures/capacity-original', 4096 ) ;
    $put->( 'krw', 'sftp', 'fixtures/krw.private', 'private.txt' ) ;
    for my $p (qw(sftp scp rsync)) { $put->( 'krw', 'sftp', 'fixtures/capacity-original', "overwrite-$p" ) ; }
    $get->( 'krw', 'sftp', 'private.txt', 'fixtures/krw.private' ) ; $get->( 'orw', 'sftp', 'private.txt', 'fixtures/orw.private' ) ;
    my $free = $capacity->()->{available_kib} ; check( $free > 0 && $free <= 16384 && $free % 4 == 0, 'Safety guard: invalid fill size' ) ;

    # A single bounded sequential write. No repetition, fsync loop, concurrency or throughput target.
    docker( 'exec', '--user', "$uid:$uid", $a->{name}, 'sh', '-c', q{set -eu; test "$2" -gt 0; test "$2" -le 4096; test ! -e "$1/filler"; dd if=/dev/zero of="$1/filler" bs=4096 count="$2"}, 'sh', $path, $free / 4 ) ;
    my $full = $capacity->() ; $record->( 'full', %$full ) ; check( $full->{available_kib} == 0, 'Capacity fixture did not reach zero free blocks' ) ;

    # A file's logical length does not prove that its data blocks were written.
    my $payload_bytes = -s 'fixtures/capacity-payload' ;
    my $payload_hash  = prefix_digest( 'fixtures/capacity-payload',  $payload_bytes ) ;
    my $original_hash = prefix_digest( 'fixtures/capacity-original', 4096 ) ;
    my $expect_full   = sub { my ( $r, $p, $remote, $before_write, $overwrite ) = @_ ; my $d = $r->{err} . $r->{out} ;
      my $c = $capacity->() ;
      $record->( 'write-result', protocol => $p, remote => $remote, exit_code => $r->{rc},
        available_before_kib => $before_write->{available_kib}, available_after_kib => $c->{available_kib}, log => $r->{base} ) ;
      check( $d =~ /Authenticated to /, 'Capacity test did not demonstrate successful authentication' ) ;
      denied( $r, $p eq 'rsync' ? qr/No space left on device|ENOSPC|Disk quota exceeded/i : qr/No space left on device|ENOSPC|Disk quota exceeded|write remote .*Failure/i ) ;
      check( $before_write->{available_kib} < 128 && $c->{available_kib} < 128, 'Capacity test no longer has insufficient space' ) ;
      my $st = docker( 'exec', $a->{name}, 'sh', '-c', q{if [ -L "$1" ]; then echo unexpected; elif [ -f "$1" ]; then stat -c '%s %b' "$1"; elif [ -e "$1" ]; then echo unexpected; else echo absent; fi}, 'sh', "$path/$remote" ) ;
      $st =~ s/\s+$// ;
      my %m = ( protocol => $p, remote => $remote, exit_code => $r->{rc}, available_kib => $c->{available_kib}, log => $r->{base}, expected_bytes => $payload_bytes, expected_sha256 => $payload_hash ) ;
      my $status = 'absent' ;
      if ( $st ne 'absent' ) {
        my ( $n, $blocks ) = $st =~ /^(\d+)\s+(\d+)$/ ;
        check( defined($n) && defined($blocks), 'Unexpected destination stat result' ) ;
        @m{qw(resulting_bytes allocated_512_blocks allocated_bytes)} = ( 0 + $n, 0 + $blocks, 512 * $blocks ) ;
        $record->( 'destination-stat', %m ) ;
        check( $n <= $payload_bytes, 'Failed transfer left an oversized file' ) ;
        my $out = 'out/' . token(8) ;
        success( $xfer->( 'krw', $hk, 'sftp', 'get', $out, $remote ) ) ;
        check( -f $out && ( -s $out ) == $n, 'Destination changed during diagnostic readback' ) ;
        my $digest = prefix_digest( $out, 0 + $n ) ;
        $m{resulting_sha256} = $digest ;
        $m{matches_payload}  = ( $n == $payload_bytes && $digest eq $payload_hash ) ? JSON::PP::true : JSON::PP::false ;
        $m{sparse}           = ( 512 * $blocks < $n )                               ? JSON::PP::true : JSON::PP::false ;
        if    ( $m{matches_payload} )                                             { $status = 'complete-despite-error' ; }
        elsif ( $overwrite && $n == 4096 && $digest eq $original_hash )           { $status = 'original-preserved' ; }
        elsif ( $n == 0 )                                                         { $status = 'truncated' ; }
        elsif ( $n == $payload_bytes )                                            { $status = $m{sparse} ? 'full-size-sparse-invalid' : 'full-size-invalid' ; }
        elsif ( $digest eq prefix_digest( 'fixtures/capacity-payload', 0 + $n ) ) { $status = 'partial-new-content' ; }
        else                                                                      { $status = 'changed-other-content' ; }
        unlink $out ;
      }
      $record->( 'rejected-write', %m, outcome => $status ) ;
      check( $status ne 'complete-despite-error', 'Failed transfer left exact payload: investigate ambiguous client error' ) ;
      return $status ;
    } ;
    for my $p (qw(sftp scp rsync)) {
      my $remote = "new-$p" ; my $c = $capacity->() ; check( $c->{available_kib} == 0, 'Expected zero free blocks before new upload' ) ;
      my $r      = $xfer->( 'krw', $hk, $p, 'put', 'fixtures/capacity-payload', $remote ) ;
      $expect_full->( $r, $p, $remote, $c, 0 ) ;
      $get->( 'krw', $p, 'private.txt', 'fixtures/krw.private' ) ;
    }

    # A full filesystem for A must not prevent B's independent transfer.
    $put->( 'orw', 'sftp', 'fixtures/capacity-payload', 'independent' ) ; $get->( 'orw', 'rsync', 'independent', 'fixtures/capacity-payload' ) ; $record->('independent-account-ok') ;
    for my $p (qw(rsync sftp scp)) {
      my $remote = "overwrite-$p" ; $get->( 'krw', 'sftp', $remote, 'fixtures/capacity-original' ) ;
      my $c      = $capacity->() ;  check( $c->{available_kib} < 128, 'Expected insufficient space before overwrite' ) ;
      my $r      = $xfer->( 'krw', $hk, $p, 'put', 'fixtures/capacity-payload', $remote ) ;
      my $status = $expect_full->( $r, $p, $remote, $c, 1 ) ;
      $record->( 'overwrite-outcome', protocol => $p, outcome => $status ) ;
      check( $p ne 'rsync' || $status eq 'original-preserved', 'Default rsync overwrite lost original file on ENOSPC' ) ;
      $get->( 'krw', 'sftp', 'private.txt', 'fixtures/krw.private' ) ;
    }
    $remove->('filler') ; my $released = $capacity->() ; $record->( 'space-released', %$released ) ; check( $released->{available_kib} >= 128, 'Deletion did not release space' ) ;
    for my $p (qw(sftp scp rsync)) { $put->( 'krw', $p, 'fixtures/capacity-payload', "new-$p" ) ; $get->( 'krw', $p, "new-$p", 'fixtures/capacity-payload' ) ; $put->( 'krw', $p, 'fixtures/capacity-payload', "overwrite-$p" ) ; $get->( 'krw', $p, "overwrite-$p", 'fixtures/capacity-payload' ) ; }
    $get->( 'krw', 'sftp', 'private.txt', 'fixtures/krw.private' ) ; $get->( 'orw', 'sftp', 'private.txt', 'fixtures/orw.private' ) ;
    my $state = $json->decode( docker( 'inspect', $a->{name} ) )->[0] ; check( $state->{State}{Running} && $state->{RestartCount} == 0, 'Server did not remain up' ) ; $record->( 'recovery-ok', restart_count => $state->{RestartCount} ) ; aux_remove($a) ;
}, ['FIX-01'] ) ;

# Generate each diagnostic variant from the exact published image's runtime config.
# Only global options are altered; module permissions and paths are preserved.
sub lookup_variant {
  my ( $original, $reverse, $forward ) = @_ ; my @lines = split /\n/, $original, -1 ; my @out ; my $in_module = 0 ; my $inserted = 0 ;
  for my $line (@lines) {
    if ( $line =~ /^\s*\[/ ) { if ( !$inserted ) { push @out, "reverse lookup = $reverse" if defined $reverse ; push @out, "forward lookup = $forward" if defined $forward ; $inserted = 1 ; } $in_module = 1 ; }
    if ( $line =~ /^\s*(reverse|forward)\s+lookup\s*=/i ) { my $key = lc $1 ; die "Module-specific lookup policy: diagnostic requires review\n" if $in_module ; next if $key eq 'reverse' && defined $reverse || $key eq 'forward' && defined $forward ; }
    push @out, $line ;
  }
  check( $inserted, 'No rsync module section found' ) ; return join( "\n", @out ) ;
}
sub median { my @s = sort { $a <=> $b } @_ ; return @s % 2 ? $s[ int( @s / 2 ) ] : ( $s[ @s / 2 - 1 ] + $s[ @s / 2 ] ) / 2 ; }
test( 'PERF-03', 'DNS diagnostic: baseline, reverse/forward lookup off, both off, restored baseline', sub {
    my $aux = aux_create( 'dns', 'krw' ) ; aux_isolate( $aux, $pinned ) ; aux_launch($aux) ; my $hk = aux_ready($aux) ; my $path = '/jails/' . user('krw') . '/etc/rsyncd.conf' ;
    my $original = docker( 'exec', $aux->{name}, 'cat', $path ) ; writef( 'logs/PERF-03-original-rsyncd.conf', $original ) ;
    check( $original =~ /^\s*\[data\]\s*$/m,                                         'Missing data module in runtime rsync config' ) ;
    check( $original !~ /^\s*(?:hosts\s+(?:allow|deny)\s*=|&(?:include|merge)\b)/mi, 'Hostname access policy or includes present; refuse diagnostic alteration' ) ;

    # Resolver files are captured read-only. Missing jail resolver files are themselves useful evidence.
    docker( 'exec', $aux->{name}, 'sh', '-c', q{for f in /etc/resolv.conf /etc/hosts "$1/etc/resolv.conf" "$1/etc/hosts" "$1/etc/nsswitch.conf"; do echo "--- $f"; if [ -f "$f" ]; then cat "$f"; else echo missing; fi; done}, 'sh', '/jails/' . user('krw') ) ;
    random_file( 'fixtures/dns-probe', 4096 ) ; success( diagnostic_transfer( $aux, 'krw', $hk, 'sftp', 'put', 'fixtures/dns-probe', 'dns-probe' ) ) ;
    my @args = diagnostic_client_args( $aux, 'krw', $hk ) ; my $shell = join( ' ', map { quote($_) } ( 'ssh', '-vv', @args ) ) ; my $u = user('krw') . '@127.0.0.1::data/dns-probe' ; my $wrapper = trace_wrapper() ;
    my @samples ; my $seq = 0 ; my @cases = ( [ 'baseline', $original ], [ 'reverse-off', lookup_variant( $original, 'no', undef ) ], [ 'forward-off', lookup_variant( $original, undef, 'no' ) ], [ 'both-off', lookup_variant( $original, 'no', 'no' ) ], [ 'restored', $original ] ) ;
    my $set = sub { my ($text) = @_ ; okcmd( { input => $text }, 'docker', 'exec', '-i', $aux->{name}, 'sh', '-c', 'cat > "$1"', 'sh', $path ) ; check( docker( 'exec', $aux->{name}, 'cat', $path ) eq $text, 'Runtime rsync config write/readback mismatch' ) ; } ;
    my $ok = eval {
      for my $case (@cases) { my ( $name, $text ) = @$case ; writef( "logs/PERF-03-$name-rsyncd.conf", $text ) ; $set->($text) unless $name eq 'baseline' ;
        for my $rep ( 1 .. 3 ) { my $trace = sprintf( 'logs/PERF-03-trace-%03d.tsv', ++$seq ) ; my $out = "out/dns-$seq" ;
          wait_ssh( 0, 0 ) ; ++$ssh_count ; my $r = run( {}, $^X, $wrapper, $trace, $rsync, '-rt', '--stats', '--outbuf=L', '--out-format=FILE_DONE %n %b', '-e', $shell, $u, $out ) ; success($r) ; same( 'fixtures/dns-probe', $out ) ; unlink $out ;
          my %m = ( case => $name, repeat => $rep, seconds => $r->{seconds}, trace => $trace, config_sha256 => sha256_hex($text), literal_bytes => stat_number( $r->{out}, 'Literal data' ) ) ;
          check( $m{literal_bytes} == 4096, 'Unexpected DNS probe literal byte count' ) ;
          for my $line ( split /\n/, readf($trace) ) { my ( $t, $stream, $msg ) = split /\t/, $line, 3 ; next unless defined $msg ; $m{authenticated_at} //= 0 + $t if $msg =~ /Authenticated to / ; $m{command_sent_at} //= 0 + $t if $msg =~ /Sending command:/ ; $m{file_reported_at} //= 0 + $t if $stream eq 'stdout' && $msg =~ /^FILE_DONE / ; $m{process_exit_at} = 0 + $t if $stream eq 'event' && $msg eq 'EXIT' ; }
          $m{command_to_file_seconds} = $m{file_reported_at} - $m{command_sent_at} if defined $m{file_reported_at} && defined $m{command_sent_at} ; push @samples, \%m ; writef( 'rsync-dns.json', $json->pretty->encode( \@samples ) ) ;
        }
      } 1 ;
    } ; my $err = $@ ;

    # Restore on both success and ordinary failure, before preserving any diagnostic container.
    my $restored = eval { $set->($original) ; 1  } ; my $restore_err = $@ ; die "DNS diagnostic error: $err; restore error: $restore_err" unless $restored ; die $err unless $ok ;
    my $md = "| Configuration | Samples | Median seconds | Min | Max |\n|---|---:|---:|---:|---:|\n" ; my %med ;
    for my $case (@cases) { my $name = $case->[0] ; my @v = sort { $a <=> $b } map { $_->{seconds} } grep { $_->{case} eq $name } @samples ; $med{$name} = median(@v) ; $md .= sprintf( "| %s | %d | %.3f | %.3f | %.3f |\n", $name, scalar(@v), $med{$name}, $v[0], $v[-1] ) ; }
    $md .= sprintf( "\nReverse-off gain vs baseline: %.3f s; restored minus baseline: %.3f s.\n", $med{baseline} - $med{'reverse-off'}, $med{restored} - $med{baseline} ) ;
    $md .= "\nPASS means the experiment completed and the bytes matched; no latency threshold is imposed. Inspect baseline/reverse-off/forward-off/both-off/restored to assess causation.\n" ;
    writef( 'rsync-dns.md', $md ) ; print "\n$md\n" ; aux_remove($aux) ;
}, ['FIX-01'] ) ;

# Selection plus transitive declared dependencies; fresh fixtures in every invocation.
my %catalog = map { $_->[0] => $_ } @tests ; my %selected ;
sub suite_match { my $id = shift ; return $id =~ /^(ENV-01|IMG-0[12])$/ if $preflight ;
  return $id ne 'OPS-01' && $id !~ /^(SEC-|PERF-)/                                              if $suite eq 'normal' ;
  return $id                    =~ /^(?:ENV-|IMG-0[124]|FIX-|AUTH-|SSH-|ISO-|SEC-|DATA-08|RO-)/ if $suite eq 'security' ;
  return $id                    =~ /^(?:ENV-|IMG-0[124]|FIX-|DATA-|OPS-|PERF-)/                 if $suite eq 'stress' ;
  return $id =~ /^(?:ENV-01|IMG-0[124]|FIX-01|CFG-01|AUTH-01-krw-key-(?:sftp|scp|rsync)|RW-krw-key-(?:sftp|scp|rsync)|RO-kro-key-(?:sftp|scp|rsync)|ISO-01|SSH-01|MOUNT-01-(?:volume|bind))$/ if $suite eq 'smoke' ;
  return 1 ;
}
sub select_with_deps { my $id = shift ; return if $selected{$id}++ ; for my $d ( @{ $catalog{$id}[3] } ) { select_with_deps($d) ; } }
for my $t (@tests) { my $id = $t->[0] ; next if defined($local_image) && $id eq 'IMG-02' && !defined($filter) && !defined($failed_from) ; next if $id =~ /^DATA-09-big-/ && !$big_file && !defined($filter) ; next unless suite_match($id) ; next if defined($filter) && $id !~ $filter_re ; next if defined($failed_from) && !$failed_ids{$id} ; select_with_deps($id) ; }
if ( defined $failed_from ) { my @unknown = grep { !exists $catalog{$_} } keys %failed_ids ; warn 'Unrecognised previous test IDs: ' . join( ', ', sort @unknown ) . "\n" if @unknown ; }
$meta{selected_test_ids} = [ map { $_->[0] } grep { $selected{ $_->[0] } } @tests ] ;
$meta{excluded_test_ids} = [ map { $_->[0] } grep { !$selected{ $_->[0] } } @tests ] ;
@tests                   = grep { $selected{ $_->[0] } } @tests ;
if ( !@tests ) { warn "No matching tests\n" ; chdir '/' ; remove_tree($root) ; exit 2 ; }
$meta{selected_tests} = scalar @tests ; $meta{filter} = $filter ; $meta{failed_from} = $failed_from ;
if ($list_tests) { for my $t (@tests) { print "$t->[0]\t$t->[1]\n" ; } chdir '/' or die $! ; remove_tree($root) ; exit 0 ; }
print "Suite: $suite; storage: $storage; pacing: $pace (gap ${gap}s / cooldown ${cooldown}s); " . scalar(@tests) . " scenarios + cleanup\n" ;

# Run all scenarios; failures do not abort unrelated tests.
my %state ;
$meta{started_at} = stamp() ;
for my $t (@tests) { my ( $id, $desc, $fn, $deps ) = @$t ; $phase = $id ; my $start = time ; my @missing = grep { ( $state{$_} // '' ) ne 'PASS' } @$deps ;
  if ( $interrupted || @missing ) { my $d = $interrupted ? 'Interrupted' : 'Prerequisite not passed: ' . join( ', ', @missing ) ; $state{$id} = 'BLOCKED' ; outcome( $id, $desc, 'BLOCKED', 0, $d ) ; next ; }
  my $ok = eval { $fn->() ; 1  } ; my $e = $@ ; my $s = $ok ? 'PASS' : $e =~ s/^SKIP(\[[A-Z_]+\]): /$1 / ? 'SKIP' : 'FAIL' ; $e =~ s/\s+$// ; $e =~ s/[\r\n]+/ /g ; $state{$id} = $s ; outcome( $id, $desc, $s, time - $start, $ok ? '' : $e ) ;
  if ( $s eq 'FAIL' ) {
    for my $pid ( keys %$active ) { kill 'TERM', -$pid ; kill 'TERM', $pid ; } sleep .2 if keys %$active ; for my $pid ( keys %$active ) { kill 'KILL', -$pid ; kill 'KILL', $pid ; waitpid( $pid, 0 ) ; delete $active->{$pid} ; }
    if ( $e =~ m{(logs/[A-Za-z0-9_.-]+)(?:\.stderr)?} ) { my $f = $1 ; $f =~ s/\.stderr$// ; if ( -f "$f.stderr" ) { my @lines = split /\n/, readf("$f.stderr") ; @lines = @lines[ -8 .. -1 ] if @lines > 8 ; print "  stderr: " . join( "\n  ", @lines ) . "\n" if @lines ; } }
    for my $name (@containers) { my $l = docker_result( 'logs', '--timestamps', '--tail', '200', $name ) ; writef( "logs/$id-$name.failure.server.log", $l->{out} . $l->{err} ) ; }
  }
}
$phase = 'cleanup' ;
for my $diagnostic (@refusal_diagnostics) {
  my $base = $diagnostic->{base} ;
  $diagnostic->{stdout_at_cleanup} = readf("$base.stdout") ;
  $diagnostic->{stderr_at_cleanup} = readf("$base.stderr") ;
  $diagnostic->{collected_at}      = stamp() ;
  writef( "$base.refusal.json", JSON::PP->new->ascii->canonical->pretty->encode($diagnostic) ) ;
}
my $cleanup_started = mono() ;
for my $pid ( keys %$active ) { kill 'TERM', -$pid ; kill 'TERM', $pid ; } sleep .2 if keys %$active ; for my $pid ( keys %$active ) { kill 'KILL', -$pid ; kill 'KILL', $pid ; waitpid( $pid, 0 ) ; delete $active->{$pid} ; }

# Capture final logs and state before cleanup. Never use global docker prune.
my $had_fail = grep { $_->{status} eq 'FAIL' || $_->{status} eq 'BLOCKED' } @results ;
my $retain   = $keep && ( $had_fail || $interrupted ) ; my @cleanup_errors ;
my $sig      = $interrupted ;                           $interrupted = 0 ;
for my $name (@containers) { my $l = docker_result( 'logs', '--timestamps', $name ) ; writef( "logs/$name.server.log", $l->{out} . $l->{err} ) ; my $i = docker_result( 'inspect', $name ) ; writef( "logs/$name.inspect.json", $i->{out} ) if !$i->{rc} ;
  unless ($retain) { my $r = docker_result( 'rm', '-f', $name ) ; push @cleanup_errors, "container $name" if $r->{rc} && $r->{err} !~ /No such container/i ; } }
unless ($retain) { for my $name ( reverse @volumes ) { my $r = docker_result( 'volume', 'rm', $name ) ; push @cleanup_errors, "volume $name" if $r->{rc} && $r->{err} !~ /no such volume/i ; } }

# Bind trees may be owned by synthetic UID/GIDs. Clean only registered private
# sources with a disposable root helper after the server containers are removed.
# Do not clean data if a container removal failed; retain for diagnosis instead.
if ( !$retain && @bind_dirs ) {
  if (@cleanup_errors) { push @cleanup_errors, 'bind storage retained because Docker cleanup failed' ; }
  else                 { for my $dir ( reverse @bind_dirs ) {
      my $r = docker_result( 'run', '--rm', @platform_args, '--entrypoint', '/bin/sh', storage_mount( $dir, '/cleanup' ), $pinned, '-ec', q{find /cleanup -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +; test -z "$(ls -A /cleanup)"; chmod 0700 /cleanup} ) ;
      if ( $r->{rc} )     { push @cleanup_errors, "bind cleanup $dir" ; next ; }
      if ( !rmdir($dir) ) { push @cleanup_errors, "remove bind directory $dir: $!" ; }
  } rmdir "$root/storage" ; }
}
$meta{docker_resources_retained} = ( $retain || @cleanup_errors ) ? JSON::PP::true : JSON::PP::false ; $meta{cleanup_errors} = \@cleanup_errors ; $meta{resolved_image} = $image_id ;

# Secret material is disposable. Keep config/public keys and all nonsensitive diagnostics.
# Retention mode explicitly keeps secret fixtures to reproduce the failure.
unless ($retain) { remove_tree( 'keys', 'secrets' ) ; for my $d ( glob('bad-*'), glob('aux-*') ) { remove_tree($d) ; } }
my $cs = @cleanup_errors ? 'FAIL' : 'PASS' ; outcome( 'CLEANUP', 'Capture Docker logs and dispose only this run resources', $cs, mono() - $cleanup_started, @cleanup_errors ? join( ', ', @cleanup_errors ) : $retain ? 'Resources retained by request' : 'Reports retained; temporary credentials removed' ) ;
my $counts = report() ; print "\nFinal results by family\n" ;
my %families ; for my $r (@results) { my ($f) = $r->{id} =~ /^([A-Z]+)/ ; $families{$f}{ $r->{status} }++ ; }
printf "%-12s %7s %7s %7s %8s\n", 'FAMILY', qw(PASS FAIL SKIP BLOCKED) ;
for my $f ( sort keys %families ) { printf "%-12s %7d %7d %7d %8d\n", $f, map { $families{$f}{$_} // 0 } qw(PASS FAIL SKIP BLOCKED) ; }
printf "%-12s %7d %7d %7d %8d\n", 'TOTAL', @$counts{qw(PASS FAIL SKIP BLOCKED)} ; if ( $counts->{SKIP} ) { print "SKIP categories: " . join( ', ', map {"$_=$meta{skip_counts}{$_}"} sort keys %{ $meta{skip_counts} } ) . "\n" ; } print "\nReports: $root/results.md\nJSON:    $root/results.json\nJUnit:   $root/junit.xml\nLogs:    $root/logs/\n" ;
if ($retain) { writef( 'debug-passwords.json', $json->pretty->encode( \%passwords ) ) ; print "WARNING: retained fixtures contain disposable private keys, plaintext passwords and hashes. Do not publish this directory.\n" ; }
if ( !$retain && @cleanup_errors ) { print "WARNING: cleanup incomplete; generated test storage may still contain disposable host private keys and data. Do not publish this directory.\n" ; }
my $archive_error = 0 ;

if ($archive_log) {
  my $path = eval { archive_diagnostics( $launch_dir, $root, $run_id )  } ;
  if ($@) { warn "Archive failed: $@" ; $archive_error = 1 ; }
  else { print "Archive: $path (" . ( -s $path ) . " bytes)\n" ;
    print "WARNING: archive excludes secret directories and stdin, but logs can still contain sensitive diagnostics. Review before sharing.\n" ; }
}
printf "\nTotal elapsed time: %s (%.2f seconds; through cleanup)\n", duration_text( $meta{elapsed_seconds} ),     $meta{elapsed_seconds} ;
printf "Pacing wait time:   %s (%.2f seconds; included above)\n",    duration_text( $meta{pacing_wait_seconds} ), $meta{pacing_wait_seconds} ;
my $total_with_archive = mono() - $started_mono ;
printf "Harness wall time:  %s (%.2f seconds; including reports/archive)\n", duration_text($total_with_archive), $total_with_archive ;
exit( $sig || $interrupted || ( $counts->{FAIL} || $counts->{BLOCKED} || $archive_error ? 1 : 0 ) ) ;
