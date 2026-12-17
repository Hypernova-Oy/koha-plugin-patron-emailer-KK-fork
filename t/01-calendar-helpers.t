#!/usr/bin/perl

# This file is part of Koha.
#
# Koha is free software; you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 3 of the License, or
# (at your option) any later version.
#
# Koha is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with Koha; if not, see <http://www.gnu.org/licenses>.

use Modern::Perl;

# Unit tests for the calendar helper methods.
# These tests are hermetic: no database, no cache, no configuration needed.

use Test::More;
use Test::MockModule;
use FindBin qw($Bin);
# Minimal config stub so Koha modules load without a configured installation.
BEGIN { $ENV{KOHA_CONF} = "$FindBin::Bin/koha-conf.xml" unless $ENV{KOHA_CONF} && -e $ENV{KOHA_CONF}; }
use DateTime;

use lib "$Bin/..";
use lib ( $ENV{KOHA_PATH} ? $ENV{KOHA_PATH} : () );
use lib '/kohadevbox/koha';
use lib '/home/koha/Koha';

use Koha::Plugin::Fi::NatLib::PatronEmailer;
use Koha::Caches;
use Koha::Libraries;

{
    package PE::Test::Calendar;
    our %CLOSED = map { $_ => 1 } qw( CLOSED1 CLOSED2 CLOSED3 CPL );
    sub new        { my ($class, %args) = @_; return bless { branchcode => $args{branchcode} }, $class }
    sub is_holiday { my ($self, $dt) = @_; return $CLOSED{ $self->{branchcode} } ? 1 : 0 }
}

{
    package PE::Test::Cache;
    our @FLUSHED;
    sub new              { return bless {}, $_[0] }
    sub clear_from_cache { my ($self, $key) = @_; push @FLUSHED, $key; return 1 }
}

{
    package PE::Test::Notice;
    sub new        { my ($class, %args) = @_; return bless \%args, $class }
    sub branchcode { $_[0]->{branchcode} }
}

{
    package PE::Test::Library;
    sub new        { my ($class, %args) = @_; return bless \%args, $class }
    sub branchname { $_[0]->{branchname} }
}

my $calendar_mock = Test::MockModule->new('Koha::Library::Calendar');
$calendar_mock->mock( new => sub {
    my ($class, %args) = @_;
    return PE::Test::Calendar->new( branchcode => $args{branchcode} );
} );

my $caches_mock = Test::MockModule->new('Koha::Caches');
$caches_mock->mock( get_instance => sub { return PE::Test::Cache->new } );

my $libraries_mock = Test::MockModule->new('Koha::Libraries');
$libraries_mock->mock( find => sub {
    my ($class, $id) = @_;
    return $id eq 'CPL' ? PE::Test::Library->new( branchname => 'Centerville' ) : undef;
} );

my %stored = ( __INSTALLED__ => 1, __INSTALLED_VERSION__ => '{VERSION}' );
my $plugin_mock = Test::MockModule->new('Koha::Plugin::Fi::NatLib::PatronEmailer');
$plugin_mock->mock( retrieve_data => sub { my ($self, $key) = @_; return $stored{$key}; } );
$plugin_mock->mock( store_data    => sub { my ($self, $data) = @_; @stored{keys %$data} = values %$data; return $self; } );

my $plugin = Koha::Plugin::Fi::NatLib::PatronEmailer->new( { enable_plugins => 1 } );
my $today  = DateTime->now;

# The calendar class depends on the Koha version (26.12+: Koha::Library::Calendar,
# <= 25.11: Koha::Calendar) - mock whichever one this environment provides
my $calendar_class = $plugin->_calendar_class;
like( $calendar_class, qr/^Koha::(Library::)?Calendar$/, 'calendar class detected for this Koha version' );
my $calendar_mock = Test::MockModule->new($calendar_class);
$calendar_mock->mock( new => sub {
    my ($class, %args) = @_;
    return PE::Test::Calendar->new( branchcode => $args{branchcode} );
} );

# --- _resolve_calendar_branchcodes ---
{
    my @got = $plugin->_resolve_calendar_branchcodes( [ '__PATRON__', '__NOTICE__', 'CPL' ], undef );
    is_deeply( \@got, ['CPL'], '__PATRON__ is dropped, concrete branches are kept' );

    @got = $plugin->_resolve_calendar_branchcodes( ['__NOTICE__'], PE::Test::Notice->new( branchcode => 'MPL' ) );
    is_deeply( \@got, ['MPL'], "__NOTICE__ resolves to the notice's branchcode" );

    @got = $plugin->_resolve_calendar_branchcodes( ['__NOTICE__'], PE::Test::Notice->new( branchcode => '' ) );
    is_deeply( \@got, [], "__NOTICE__ is dropped when the notice has no branchcode" );

    @got = $plugin->_resolve_calendar_branchcodes( ['__PATRON__'], undef );
    is_deeply( \@got, [], '__PATRON__ alone resolves to nothing at run level' );

    @got = $plugin->_resolve_calendar_branchcodes( [ 'CPL', '', 'FFL' ], undef );
    is_deeply( \@got, [ 'CPL', 'FFL' ], 'empty entries are dropped' );

    @got = $plugin->_resolve_calendar_branchcodes( undef, undef );
    is_deeply( \@got, [], 'undef selection resolves to nothing' );
}

# --- _all_calendars_closed ---
{
    my %calendars;
    is( $plugin->_all_calendars_closed( [ 'CLOSED1', 'CLOSED2' ], \%calendars, $today ), 1, 'all calendars closed -> skip' );
    is( $plugin->_all_calendars_closed( [ 'CLOSED1', 'OPEN1' ], \%calendars, $today ), 0, 'one calendar open -> generate' );
    is( $plugin->_all_calendars_closed( [], \%calendars, $today ), 0, 'no calendars selected -> fail open' );
    is( $plugin->_all_calendars_closed( [undef, ''], \%calendars, $today ), 0, 'only empty entries -> fail open' );
    is( $plugin->_all_calendars_closed( [undef, '', 'CLOSED1'], \%calendars, $today ), 1, 'empty entries are ignored' );

    is( scalar( grep { $_ eq 'CLOSED1_holidays' } @PE::Test::Cache::FLUSHED ),
        1, 'calendar cache is flushed once per branch' );
    $plugin->_all_calendars_closed( ['CLOSED1'], \%calendars, $today );
    is( scalar( grep { $_ eq 'CLOSED1_holidays' } @PE::Test::Cache::FLUSHED ),
        1, 'memoized calendar is not flushed again' );
}

# --- _calendar_names ---
{
    is( $plugin->_calendar_names( ['__PATRON__'] ), "Patron's home library", 'patron source is labeled' );
    is( $plugin->_calendar_names( ['__NOTICE__'] ), "Notice's library", 'notice source is labeled' );
    is( $plugin->_calendar_names( [ 'CPL', 'ZZZ' ] ), 'Centerville, ZZZ', 'library names resolved, unknown falls back to branchcode' );
    is( $plugin->_calendar_names( [ 'CPL', '__PATRON__' ] ), "Centerville, Patron's home library", 'mixed selection is joined' );
    is( $plugin->_calendar_names(undef), '', 'undef selection gives an empty string' );
}

done_testing();

1;
