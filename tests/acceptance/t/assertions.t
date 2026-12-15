use strict ;
use warnings ;
use Test::More ;

# The standalone harness cannot be required without running its CLI. Compile its
# actual assertion declaration with representative call sites to preserve Perl's
# scalar-context contract, including regex captures used by transfer polling.
open my $file, '<', 'tests/acceptance/ssh-transferd-acceptance.pl' or die $! ;
my $source = do { local $/ ; <$file>  } ;
close $file or die $! ;
my ($declaration) = $source =~ /^(sub check[^\n]+)$/m ;
BAIL_OUT('Assertion declaration not found') unless defined $declaration ;
my $run = eval $declaration . q{
    sub {
      my $output = shift;
      check($output =~ /^\s*(\d+)\s*$/, 'Invalid remote size');
      return 0 + $1;
    }
  } ;
die $@ if $@ ;

for my $value ( "0\n", "12345\n" ) {
  my $number = eval { $run->($value)  } ;
  is( $@,      '',         'Valid numeric output passes the assertion' ) ;
  is( $number, 0 + $value, 'Numeric capture remains available after assertion' ) ;
  eval { $run->("not a size\n")  } ;
  like( $@, qr/Invalid remote size/, 'Malformed output remains a failure' ) ;
}
done_testing ;
