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

# Unit tests for cronjob_nightly().
# Reports, notices, patrons, calendars and the message queue are all mocked,
# so the tests run without a database and verify exactly which emails are
# queued depending on the "use calendar" settings.

use Test::More;
use Test::MockModule;
use FindBin qw($Bin);
# Minimal config stub so Koha modules load without a configured installation.
BEGIN { $ENV{KOHA_CONF} = "$FindBin::Bin/koha-conf.xml" unless $ENV{KOHA_CONF} && -e $ENV{KOHA_CONF}; }
use Mojo::JSON qw( encode_json decode_json );
use DateTime;
use List::Util qw( all none );

use lib "$Bin/..";
use lib ( $ENV{KOHA_PATH} ? $ENV{KOHA_PATH} : () );
use lib '/kohadevbox/koha';
use lib '/home/koha/Koha';

use C4::Context;
use Koha::Plugin::Fi::NatLib::PatronEmailer;
use Koha::Database;
use Koha::Caches;
use Koha::Notice::Templates;
use Koha::Reports;

my $TODAY = DateTime->new( year => 2026, month => 12, day => 17, time_zone => 'floating' );

{
    package PE::Test::Sth;
    sub new { my ($class, $rows) = @_; return bless { rows => $rows, i => 0 }, $class }
    sub fetchrow_hashref {
        my ($self) = @_;
        return undef if $self->{i} > $#{ $self->{rows} };
        return $self->{rows}[ $self->{i}++ ];
    }
}

{
    package PE::Test::Notice;
    sub new         { my ($class, %args) = @_; return bless \%args, $class }
    sub content     { $_[0]->{content} }
    sub title       { $_[0]->{title} }
    sub code        { $_[0]->{code} }
    sub is_html     { $_[0]->{is_html} }
    sub branchcode  { $_[0]->{branchcode} }
    sub module      { $_[0]->{module} }
    sub lang        { $_[0]->{lang} }
}

{
    package PE::Test::Report;
    sub new      { my ($class, %args) = @_; return bless \%args, $class }
    sub savedsql { $_[0]->{savedsql} }
}

{
    package PE::Test::RS;
    our @CREATED;
    sub create { my ($self, $args) = @_; push @CREATED, $args; return $self }
}

{
    package PE::Test::Schema;
    sub new       { return bless {}, $_[0] }
    sub resultset { my ($self, $name) = @_; die "unexpected resultset '$name'" unless $name eq 'MessageQueue'; return 'PE::Test::RS' }
}

{
    package PE::Test::DB;
    sub new    { return bless {}, $_[0] }
    sub schema { my ($self) = @_; return PE::Test::Schema->new }
}

{
    package PE::Test::Calendar;
    our %CLOSED = map { $_ => 1 } qw( CLOSEDA );
    our @SEEN_DT;
    sub new        { my ($class, %args) = @_; return bless { branchcode => $args{branchcode} }, $class }
    sub is_holiday { my ($self, $dt) = @_; push @SEEN_DT, $dt; return $CLOSED{ $self->{branchcode} } ? 1 : 0 }
}

{
    package PE::Test::Cache;
    sub new              { return bless {}, $_[0] }
    sub clear_from_cache { return 1 }
}

# Report rows, keyed by report id (the mocked reports embed their id in the SQL)
my %ROWS = (
    101 => [ { borrowernumber => 1, surname => 'Open',   branchcode => 'OPENB',   email => 'one@example.org'   },
             { borrowernumber => 2, surname => 'Closed',  branchcode => 'CLOSEDA', email => 'two@example.org'   } ],
    102 => [ { borrowernumber => 1, surname => 'Open',   branchcode => 'OPENB',   email => 'one@example.org'   } ],
    103 => [ { borrowernumber => 1, surname => 'Open',   branchcode => 'OPENB',   email => 'one@example.org'   },
             { borrowernumber => 2, surname => 'Closed',  branchcode => 'CLOSEDA', email => 'two@example.org'   } ],
    104 => [ { borrowernumber => 2, surname => 'Closed', branchcode => 'CLOSEDA', email => 'two@example.org'   } ],
    105 => [ { borrowernumber => 1, surname => 'Open',   branchcode => 'OPENB',   email => 'one@example.org'   } ],
    106 => [ { borrowernumber => 3, surname => 'Notice', branchcode => 'OPENB',   email => 'three@example.org' } ],
    107 => [ { borrowernumber => 4, surname => 'Ghost',  branchcode => 'OPENB',   email => 'four@example.org', no_patron => 1 } ],
    108 => [ { borrowernumber => 4, surname => 'Ghost',  branchcode => 'OPENB',   email => 'four@example.org'  } ],
    109 => [ { borrowernumber => 5, surname => 'NoBranch', branchcode => 'OPENB', email => 'five@example.org'  } ],
    110 => [ { borrowernumber => 6, surname => 'CalOff', branchcode => 'CLOSEDA', email => 'six@example.org'   } ],
);

# Scheduled notices covering the interesting combinations.
# CLOSEDA is closed on $TODAY, every other branch is open.
my %scheduled = (
    run_closed     => { report_id => 101, notice_id => 'BUILT_IN', use_built_in => 1, add_unsubscribe_link => 0, use_calendar => 1, calendar_libraries => ['CLOSEDA'] },
    run_no_cal     => { report_id => 102, notice_id => undef,   use_built_in => 1, add_unsubscribe_link => 0, use_calendar => 0, calendar_libraries => [] },
    run_patron     => { report_id => 103, notice_id => undef,   use_built_in => 1, add_unsubscribe_link => 0, use_calendar => 1, calendar_libraries => ['__PATRON__'] },
    run_patron_ok  => { report_id => 104, notice_id => undef,   use_built_in => 1, add_unsubscribe_link => 0, use_calendar => 1, calendar_libraries => [ '__PATRON__', 'ZZZFAKE' ] },
    run_empty      => { report_id => 105, notice_id => undef,   use_built_in => 1, add_unsubscribe_link => 0, use_calendar => 1, calendar_libraries => [] },
    run_notice     => { report_id => 106, notice_id => 42,      use_built_in => 0, add_unsubscribe_link => 0, use_calendar => 0, calendar_libraries => [] },
    run_no_patron  => { report_id => 107, notice_id => undef,   use_built_in => 1, add_unsubscribe_link => 0, use_calendar => 0, calendar_libraries => [] },
    run_ntc_closed => { report_id => 108, notice_id => 42,      use_built_in => 0, add_unsubscribe_link => 0, use_calendar => 1, calendar_libraries => ['__NOTICE__'] },
    run_ntc_open   => { report_id => 109, notice_id => 43,      use_built_in => 0, add_unsubscribe_link => 0, use_calendar => 1, calendar_libraries => ['__NOTICE__'] },
    run_cal_off    => { report_id => 110, notice_id => undef,   use_built_in => 1, add_unsubscribe_link => 0, use_calendar => 0, calendar_libraries => ['CLOSEDA'] },
);

my %stored = (
    __INSTALLED__         => 1,
    __INSTALLED_VERSION__ => '{VERSION}',
    body                  => 'Body',
    subject               => 'Subject',
    is_html               => '',
);

my $plugin_mock = Test::MockModule->new('Koha::Plugin::Fi::NatLib::PatronEmailer');
$plugin_mock->mock( retrieve_data => sub {
    my ($self, $key) = @_;
    return encode_json( \%scheduled ) if $key eq 'scheduled_notices';
    return $stored{$key};
} );
$plugin_mock->mock( store_data => sub { my ($self, $data) = @_; @stored{keys %$data} = values %$data; return $self; } );
$plugin_mock->mock( dt_from_string => sub { return $TODAY->clone } );
$plugin_mock->mock( execute_query => sub {
    my ($params) = @_;
    my $sql = ref($params) ? $params->{sql} : $params;
    my ($rid) = $sql =~ /report_(\d+)/ or die "cannot determine report from sql '$sql'";
    return ( PE::Test::Sth->new( $ROWS{$rid} ), undef );
} );
$plugin_mock->mock( generate_email => sub {
    my ($self, $row) = @_;
    return undef if $row->{no_patron};
    return {
        borrowernumber         => $row->{borrowernumber},
        subject                => "Subject for $row->{surname}",
        content                => "Content for $row->{surname}",
        message_transport_type => 'email',
        status                 => 'pending',
        to_address             => $row->{email},
        from_address           => 'library@example.org',
        branchcode             => '_',
        module                 => 'BUILT_IN',
        code                   => 'BUILT_IN',
        patron_branchcode      => $row->{branchcode},
    };
} );

my $context_mock   = Test::MockModule->new('C4::Context');
my $database_mock  = Test::MockModule->new('Koha::Database');
my $reports_mock   = Test::MockModule->new('Koha::Reports');
my $notices_mock   = Test::MockModule->new('Koha::Notice::Templates');
my $caches_mock    = Test::MockModule->new('Koha::Caches');

$context_mock->mock( preference => sub { return '26.1200000' } );
$database_mock->mock( new => sub { return PE::Test::DB->new } );
$reports_mock->mock( find => sub {
    my ($class, $id) = @_;
    return PE::Test::Report->new( savedsql => "SELECT 1 -- report_$id" );
} );
$notices_mock->mock( find => sub {
    my ($class, $params) = @_;

    # Die on an undef id: would mean the built-in notice was not recognized
    # by the cron and passed to the notice lookup (regression of the fix).
    die "Koha::Notice::Templates->find called with an undef id" unless defined $params->{id};

    my $branchcode = $params->{id} == 42 ? 'CLOSEDA' : '';
    return PE::Test::Notice->new(
        content => 'Notice content', title => 'Notice title', code => 'NOTICECODE',
        is_html => 0, branchcode => $branchcode, module => 'members', lang => 'default',
    );
} );
$caches_mock->mock( get_instance => sub { return PE::Test::Cache->new } );

my $plugin = Koha::Plugin::Fi::NatLib::PatronEmailer->new( { enable_plugins => 1 } );

# Mock whichever calendar class this Koha version provides
my $calendar_mock = Test::MockModule->new( $plugin->_calendar_class );
$calendar_mock->mock( new => sub {
    my ($class, %args) = @_;
    return PE::Test::Calendar->new( branchcode => $args{branchcode} );
} );

$plugin->cronjob_nightly();

my @created = @PE::Test::RS::CREATED;

# run_closed (101): CLOSEDA selected and closed -> skipped entirely (0)
# run_no_cal (102): queued (1)
# run_patron (103): patron 1 open -> queued, patron 2 closed -> skipped (1)
# run_patron_ok (104): patron 2 closed but ZZZFAKE open -> queued (1)
# run_empty (105): no calendars selected -> fail open (1)
# run_notice (106): queued (1)
# run_no_patron (107): no patron found -> nothing queued (0)
# run_ntc_closed (108): __NOTICE__ with a notice from the closed library -> skipped (0)
# run_ntc_open (109): __NOTICE__ with a branchless notice -> fail open (1)
# run_cal_off (110): use_calendar off, closed calendar selected -> still queued (1)
is( scalar @created, 7, 'cron queued exactly 7 messages' );

my %got;
$got{ $_->{borrowernumber} }++ for @created;
is_deeply( \%got, { 1 => 3, 2 => 1, 3 => 1, 5 => 1, 6 => 1 }, 'emails queued for the right recipients' );

ok( ( all { $_->{status} eq 'pending' } @created ), 'all queued messages are pending' );
ok( ( all { ( $_->{letter_code} // '' ) eq 'BUILT_IN' } @created ), 'letter_code is set from the generated email' );
ok( ( all { $_->{message_transport_type} eq 'email' } @created ), 'transport type is email' );
ok( ( all { exists $_->{time_queued} } @created ), 'time_queued is set' );
ok( ( none { $_->{borrowernumber} == 4 } @created ), 'rows without a matching patron do not crash the cron' );

# The calendars were asked about the mocked "today"
my %seen_dt = map { $_->epoch => 1 } @PE::Test::Calendar::SEEN_DT;
ok( $seen_dt{ $TODAY->epoch }, 'is_holiday was called with the cron run date' );

# Corrupted stored scheduled_notices must not crash the cron
{
    local $SIG{__WARN__} = sub { };
    $plugin_mock->mock( retrieve_data => sub {
        my ($self, $key) = @_;
        return 'corrupted-not-json' if $key eq 'scheduled_notices';
        return $stored{$key};
    } );
    @PE::Test::RS::CREATED = ();
    eval { $plugin->cronjob_nightly(); };
    ok( !$@, 'corrupted scheduled_notices JSON does not crash the cron' );
    is( scalar @PE::Test::RS::CREATED, 0, 'nothing is queued from corrupted JSON' );
}

done_testing();

1;
