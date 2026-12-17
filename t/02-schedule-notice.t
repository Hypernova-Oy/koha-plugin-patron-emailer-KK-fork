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
# along with Koha; if not, see <http://www.gnu.org/licenses/>.

use Modern::Perl;

# Unit tests for schedule_notice().
# The plugin data access is mocked: no database needed.

use Test::More;
use Test::MockModule;
use FindBin qw($Bin);
# Minimal config stub so Koha modules load without a configured installation.
BEGIN { $ENV{KOHA_CONF} = "$FindBin::Bin/koha-conf.xml" unless $ENV{KOHA_CONF} && -e $ENV{KOHA_CONF}; }
use Mojo::JSON qw( decode_json );
use DateTime;

use lib "$Bin/..";
use lib ( $ENV{KOHA_PATH} ? $ENV{KOHA_PATH} : () );
use lib '/kohadevbox/koha';
use lib '/home/koha/Koha';

use Koha::Plugin::Fi::NatLib::PatronEmailer;

my %stored = ( __INSTALLED__ => 1, __INSTALLED_VERSION__ => '{VERSION}' );

my $plugin_mock = Test::MockModule->new('Koha::Plugin::Fi::NatLib::PatronEmailer');
$plugin_mock->mock( retrieve_data => sub { my ($self, $key) = @_; return $stored{$key}; } );
$plugin_mock->mock( store_data    => sub { my ($self, $data) = @_; @stored{keys %$data} = values %$data; return $self; } );
$plugin_mock->mock( dt_from_string => sub { return DateTime->now } );

my $plugin = Koha::Plugin::Fi::NatLib::PatronEmailer->new( { enable_plugins => 1 } );

$plugin->schedule_notice({});
ok( !exists $stored{scheduled_notices}, 'nothing is scheduled without report_id' );

$plugin->schedule_notice({ report_id => 5 });
ok( !exists $stored{scheduled_notices}, 'nothing is scheduled without notice_id or use_built_in' );

$plugin->schedule_notice({ report_id => 5, notice_id => 7, use_calendar => 1, calendar_libraries => ['CPL'] });
ok( exists $stored{scheduled_notices}, 'scheduled notice is stored' );
my $scheduled = decode_json( $stored{scheduled_notices} );
ok( exists $scheduled->{'report_id_5_notice_id_7'}, 'key is report_id_<id>_notice_id_<id>' );
ok( $scheduled->{'report_id_5_notice_id_7'}->{scheduled_on}, 'scheduled_on is set' );
is( $scheduled->{'report_id_5_notice_id_7'}->{use_calendar}, 1, 'use_calendar is preserved' );
is_deeply( $scheduled->{'report_id_5_notice_id_7'}->{calendar_libraries}, ['CPL'], 'calendar_libraries are preserved' );

$plugin->schedule_notice({ report_id => 5, notice_id => undef, use_built_in => 1 });
$scheduled = decode_json( $stored{scheduled_notices} );
ok( exists $scheduled->{'report_id_5_notice_id_BUILT_IN'}, 'built-in notice gets a BUILT_IN key' );
is( $scheduled->{'report_id_5_notice_id_BUILT_IN'}->{notice_id}, 'BUILT_IN', 'notice_id is normalized to BUILT_IN' );
is( scalar keys %$scheduled, 2, 'scheduled notices are merged, not replaced' );

done_testing();

1;
