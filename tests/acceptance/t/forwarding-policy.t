use strict ;
use warnings ;
use Test::More ;
open my $f, '<', 'tests/acceptance/ssh-transferd-acceptance.pl' or die $! ;
my $source = do { local $/ ; <$f>  } ; close $f or die $! ;

# Preserve the harness assertion's scalar-context contract for regex arguments.
sub check ($$) { my ( $ok, $message ) = @_ ; die $message unless $ok ; }    ## no critic (Subroutines::ProhibitSubroutinePrototypes)
for my $kind (qw(Agent X11)) {
  my ($guard) = $source =~ /(check\( \$conf =~ [^\n]*?, '\Q$kind\E forwarding is enabled' \) ;)/ ;
  BAIL_OUT("$kind guard missing") unless defined $guard ;

  # Compile the actual guard from trusted repository source, not a duplicate.
  my $assert = eval 'sub { my ($conf) = @_; ' . $guard . ' }' ;             ## no critic (BuiltinFunctions::ProhibitStringyEval)
  die $@ if $@ ;
  for my $conf (
    "disableforwarding yes\nallowagentforwarding yes\nx11forwarding yes\n",
    "DisableForwarding yes\nAllowAgentForwarding yes\nX11Forwarding yes\n",
    "DisableForwarding no\nAllowAgentForwarding no\nX11Forwarding no\n",
    "disableforwarding no\nallowagentforwarding no\nx11forwarding no\n"
  ) { eval { $assert->($conf)  } ; is( $@, '', "$kind recognizes disabled forwarding regardless of keyword case" ) ; }
  for my $conf (
    "disableforwarding no\nallowagentforwarding yes\nx11forwarding yes\n",
    "DisableForwarding no\nAllowAgentForwarding yes\nX11Forwarding yes\n",
    "", "DisableForwarding no\n"
  ) { eval { $assert->($conf)  } ; ok( $@, "$kind rejects enabled or unverified forwarding" ) ; }
}
done_testing ;
