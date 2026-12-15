use strict ;
use warnings ;
use Test::More ;
use JSON::PP ;
open my $f, '<', 'tests/acceptance/t/catalog-v12.json' or die $! ;
my $cases = do { local $/ ; decode_json(<$f>) } ; close $f ;
for my $case (@$cases) {
  open my $run, '-|', $^X, 'tests/acceptance/ssh-transferd-acceptance.pl', @{ $case->{args} }, '--list-tests' or die $! ;
  my @ids = map { ( split /\t/ )[0] } grep {/\t/} <$run> ; close $run ;
  is( $? >> 8, 0, 'offline selection exits successfully' ) ;
  is_deeply( \@ids, $case->{ids}, 'V12 selection preserved: ' . join( ' ', @{ $case->{args} } ) ) ;
}
is( scalar( @{ $cases->[4]{ids} } ) + 1, 306, 'full has 306 entries including cleanup' ) ;
is( scalar( @{ $cases->[5]{ids} } ) + 1, 309, 'big-file catalog has 309 entries including cleanup' ) ;
done_testing ;
