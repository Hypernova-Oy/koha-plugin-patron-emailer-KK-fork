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

# Unit tests for tool_step3() - queueing the emails previewed in step 2.
# The emails arrive as a JSON payload (emails_json). Template rendering,
# authentication and the message queue are mocked: no database needed.

use Test::More;
use Test::MockModule;
use FindBin qw($Bin);
# Minimal config stub so Koha modules load without a configured installation.
BEGIN { $ENV{KOHA_CONF} = "$Bin/koha-conf.xml" unless $ENV{KOHA_CONF} && -e $ENV{KOHA_CONF}; }
use CGI;
use Mojo::JSON qw( encode_json decode_json );
use DateTime;

use lib "$Bin/..";
use lib ( $ENV{KOHA_PATH} ? $ENV{KOHA_PATH} : () );
use lib '/kohadevbox/koha';
use lib '/home/koha/Koha';

use C4::Auth;
use C4::Context;
use C4::Languages;
use Koha::Libraries;
use Koha::Database;
use Koha::Plugin::Fi::NatLib::PatronEmailer;

{
    package PE::Test::Template;
    our %PARAMS;
    sub new    { return bless {}, $_[0] }
    sub param  { my ($self, %p) = @_; @PARAMS{keys %p} = values %p; }
    sub output { return 'OUTPUT' }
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
    package PE::Test::Library;
    sub new        { my ($class, %args) = @_; return bless \%args, $class }
    sub branchcode { $_[0]->{branchcode} }
    sub branchname { $_[0]->{branchname} }
}

{
    package PE::Test::Libraries;
    our @LIBS = (
        { branchcode => 'CPL', branchname => 'Centerville' },
        { branchcode => 'MPL', branchname => 'Midway' },
    );
    sub new  { my ($class) = @_; return bless { i => 0 }, $class }
    sub next { my ($self) = @_; return undef if $self->{i} > $#LIBS; return PE::Test::Library->new( %{ $LIBS[ $self->{i}++ ] } ) }
}

my %stored = ( __INSTALLED__ => 1, __INSTALLED_VERSION__ => '{VERSION}' );

my $auth_mock = Test::MockModule->new('C4::Auth');
$auth_mock->mock( get_template_and_user => sub { return ( PE::Test::Template->new, undef, undef ) } );

my $database_mock = Test::MockModule->new('Koha::Database');
$database_mock->mock( new => sub { return PE::Test::DB->new } );

my $plugin_mock = Test::MockModule->new('Koha::Plugin::Fi::NatLib::PatronEmailer');
$plugin_mock->mock( retrieve_data => sub { my ($self, $key) = @_; return $stored{$key}; } );
$plugin_mock->mock( store_data    => sub { my ($self, $data) = @_; @stored{keys %$data} = values %$data; return $self; } );
$plugin_mock->mock( dt_from_string => sub { return DateTime->now } );

my $plugin = Koha::Plugin::Fi::NatLib::PatronEmailer->new( { enable_plugins => 1 } );

sub run_step3 {
    my (%params) = @_;
    @PE::Test::RS::CREATED = ();
    %PE::Test::Template::PARAMS = ();
    my $cgi = CGI->new( \%params );
    $plugin->{cgi} = $cgi;
    open my $old_out, '>&', \*STDOUT or die "save stdout: $!";
    close STDOUT;
    open STDOUT, '>', \my $stdout_buffer or die "redirect stdout: $!";
    eval { $plugin->tool_step3(); };
    my $error = $@;
    close STDOUT;
    open STDOUT, '>&', $old_out or die "restore stdout: $!";
    close $old_out;
    die $error if $error;
    return @PE::Test::RS::CREATED;
}

my @emails = (
    { borrowernumber => 10, subject => 'One', content => 'Body one',
      to_address => 'one@example.org', from_address => 'lib@example.org',
      module => 'BUILT_IN', code => 'BUILT_IN' },
    { borrowernumber => 11, subject => 'Two', content => 'Body two',
      to_address => 'two@example.org', from_address => 'lib@example.org',
      module => 'members', code => 'NOTICECODE' },
);

# 1. Basic queueing from the JSON payload
{
    my @created = run_step3(
        emails_json     => encode_json( \@emails ),
        letter_code     => 'PEP_TEST',
        is_html         => '',
        schedule_notice => '',
        opts            => '{}',
    );
    is( scalar @created, 2, 'both emails queued' );
    is( $created[0]{borrowernumber}, 10, 'borrowernumber queued' );
    is( $created[0]{subject}, 'One', 'subject queued' );
    is( $created[0]{content}, 'Body one', 'content queued as-is for plain text' );
    is( $created[0]{to_address}, 'one@example.org', 'to_address queued' );
    is( $created[0]{from_address}, 'lib@example.org', 'from_address queued' );
    is( $created[0]{letter_code}, 'PEP_TEST', 'letter_code queued' );
    is( $created[0]{message_transport_type}, 'email', 'transport is email' );
    is( $created[0]{status}, 'pending', 'not unsubscribed -> pending' );
    ok( exists $created[0]{time_queued}, 'time_queued is set' );
    is( $PE::Test::Template::PARAMS{sent}, 1, 'sent flag set on the template' );
}

# 2. Unsubscribed patrons are queued as deleted (notice-specific and global)
{
    $stored{ 'unsub-11-members,NOTICECODE' } = 1;
    my @created = run_step3(
        emails_json     => encode_json( \@emails ),
        letter_code     => 'PEP_TEST',
        is_html         => '',
        schedule_notice => '',
        opts            => '{}',
    );
    is( $created[1]{status}, 'deleted', 'notice-specific unsubscribe -> deleted' );
    delete $stored{ 'unsub-11-members,NOTICECODE' };

    $stored{ 'unsub-10-__ALL__' } = 1;
    @created = run_step3(
        emails_json     => encode_json( \@emails ),
        letter_code     => 'PEP_TEST',
        is_html         => '',
        schedule_notice => '',
        opts            => '{}',
    );
    is( $created[0]{status}, 'deleted', 'global unsubscribe -> deleted' );
    is( $created[1]{status}, 'pending', 'other patrons are unaffected' );
    delete $stored{ 'unsub-10-__ALL__' };
}

# 3. Recipient without an email address -> print notice
{
    my @emails_print = ( { %{$emails[0]}, to_address => '' } );
    my @created = run_step3(
        emails_json     => encode_json( \@emails_print ),
        letter_code     => 'PEP_TEST',
        is_html         => '',
        schedule_notice => '',
        opts            => '{}',
    );
    is( $created[0]{message_transport_type}, 'print', 'empty to_address -> print notice' );
}

# 4. HTML notices are wrapped
{
    my @created = run_step3(
        emails_json     => encode_json( [ { %{$emails[0]} } ] ),
        letter_code     => 'PEP_TEST',
        is_html         => '1',
        schedule_notice => '',
        opts            => '{}',
    );
    like( $created[0]{content}, qr/<html/, 'html content wrapped' );
    is( $created[0]{content_type}, 'text/html; charset="UTF-8"', 'content_type set for html' );
}

# 5. Malformed payload does not crash and queues nothing
{
    my @created = run_step3(
        emails_json     => 'this is not json',
        letter_code     => 'PEP_TEST',
        is_html         => '',
        schedule_notice => '',
        opts            => '{}',
    );
    is( scalar @created, 0, 'malformed emails_json queues nothing' );
}

# 6. Schedule-only flow (no emails at all)
{
    my $opts = encode_json(
        { report_id => 5, notice_id => 'BUILT_IN', use_built_in => 1, use_calendar => 1, calendar_libraries => ['CPL'] }
    );
    my @created = run_step3(
        schedule_notice => '1',
        use_calendar    => '1',
        opts            => $opts,
    );
    is( scalar @created, 0, 'schedule-only flow queues nothing' );
    is( $PE::Test::Template::PARAMS{scheduled}, 1, 'scheduled flag set on the template' );
    my $scheduled = decode_json( $stored{scheduled_notices} );
    ok( exists $scheduled->{'report_id_5_notice_id_BUILT_IN'}, 'notice scheduled' );
    is( $scheduled->{'report_id_5_notice_id_BUILT_IN'}{use_calendar}, 1, 'use_calendar stored with the schedule' );
    is( $scheduled->{'report_id_5_notice_id_BUILT_IN'}{calendar_libraries}[0], 'CPL', 'calendar_libraries stored' );
}

# 7. Malformed / missing opts do not crash and are not scheduled
{
    local $SIG{__WARN__} = sub { };
    my @created = run_step3( schedule_notice => '1', opts => 'not-json' );
    is( scalar @created, 0, 'malformed opts queues nothing' );
    ok( !exists $PE::Test::Template::PARAMS{scheduled}, 'no scheduled flag on malformed opts' );

    @created = run_step3( schedule_notice => '1' );
    is( scalar @created, 0, 'missing opts queues nothing' );
    ok( !exists $PE::Test::Template::PARAMS{scheduled}, 'no scheduled flag on missing opts' );

    # _safe_decode_json fallbacks
    is_deeply( $plugin->_safe_decode_json( undef, {} ), {}, 'undef json -> fallback' );
    is_deeply( $plugin->_safe_decode_json( 'not-json', {} ), {}, 'unparseable json -> fallback' );
    is_deeply( $plugin->_safe_decode_json( '["x"]', {} ), {}, 'wrong ref type -> fallback' );
    is_deeply( $plugin->_safe_decode_json( '{"a":1}', {} ), { a => 1 }, 'valid json decoded' );
}


# 8. tool_step1 prefills the form when editing an existing schedule
{
    my $languages_mock = Test::MockModule->new('C4::Languages');
    $languages_mock->mock( getTranslatedLanguages => sub {
        return [ { sublanguages_loop => [ { rfc4646_subtag => 'en' } ] } ];
    } );
    my $context_mock = Test::MockModule->new('C4::Context');
    $context_mock->mock( preference => sub { return '26.1200000' } );
    my $notices_mock = Test::MockModule->new('Koha::Notice::Templates');
    $notices_mock->mock( search => sub { return [] } );
    my $libraries_mock = Test::MockModule->new('Koha::Libraries');
    $libraries_mock->mock( search => sub { return PE::Test::Libraries->new } );

    sub run_step1 {
        my (%params) = @_;
        %PE::Test::Template::PARAMS = ();
        my $cgi = CGI->new( \%params );
        $plugin->{cgi} = $cgi;
        open my $old_out, '>&', \*STDOUT or die "save stdout: $!";
        close STDOUT;
        open STDOUT, '>', \my $stdout_buffer or die "redirect stdout: $!";
        eval { $plugin->tool_step1(); };
        my $error = $@;
        close STDOUT;
        open STDOUT, '>&', $old_out or die "restore stdout: $!";
        close $old_out;
        die $error if $error;
        return { %PE::Test::Template::PARAMS };
    }

    $stored{scheduled_notices} = encode_json(
        {   'report_id_5_notice_id_7' =>
                {   report_id            => 5,
                    notice_id            => 7,
                    use_built_in         => 0,
                    add_unsubscribe_link => 1,
                    use_calendar         => 1,
                    calendar_libraries   => [ '__PATRON__', 'CPL' ],
                    scheduled_on         => 'x',
                }
        }
    );
    my $params = run_step1( edit_key => 'report_id_5_notice_id_7' );
    is( $params->{edit_key}, 'report_id_5_notice_id_7', 'edit_key passed to the form' );
    is( $params->{edit_report_id}, 5, 'report_id is prefilled' );
    is( $params->{edit_notice_id}, 7, 'notice_id is prefilled' );
    is( $params->{edit_use_built_in}, 0, 'built-in flag not set for a notice schedule' );
    is( $params->{edit_add_unsubscribe_link}, 1, 'unsubscribe flag is prefilled' );
    is( $params->{edit_use_calendar}, 1, 'calendar flag is prefilled' );
    my %sel = map { $_->{value} => $_->{selected} } @{ $params->{calendar_options} };
    is( $sel{'__PATRON__'}, 1, '__PATRON__ stays selected' );
    is( $sel{'CPL'}, 1, 'CPL stays selected' );
    is( $sel{'MPL'}, 0, 'other libraries are not selected' );

    # Fresh form without edit_key
    $params = run_step1();
    ok( !exists $params->{edit_key}, 'no edit params on a fresh form' );
    %sel = map { $_->{value} => $_->{selected} } @{ $params->{calendar_options} };
    is( $sel{'CPL'}, 0, 'nothing preselected on a fresh form' );

    # Stale edit link falls back to a fresh form
    $params = run_step1( edit_key => 'report_id_99_notice_id_1' );
    ok( !exists $params->{edit_key}, 'stale edit links are ignored' );

    # Built-in schedule prefill
    $stored{scheduled_notices} = encode_json(
        { 'report_id_2_notice_id_BUILT_IN' =>
                { report_id => 2, notice_id => 'BUILT_IN', use_built_in => 1, add_unsubscribe_link => 0,
                  use_calendar => 0, calendar_libraries => [] }
        }
    );
    $params = run_step1( edit_key => 'report_id_2_notice_id_BUILT_IN' );
    is( $params->{edit_use_built_in}, 1, 'built-in schedules prefill the built-in checkbox' );
    ok( !defined $params->{edit_notice_id}, 'no notice_id for built-in schedules' );
}

# 9. tool_step3 replaces the edited schedule
{
    $stored{scheduled_notices} = encode_json(
        { 'report_id_5_notice_id_7' =>
                { report_id => 5, notice_id => 7, use_built_in => 0, add_unsubscribe_link => 0,
                  use_calendar => 0, calendar_libraries => [] }
        }
    );
    my $opts = encode_json(
        { report_id => 9, notice_id => 'BUILT_IN', use_built_in => 1, use_calendar => 0, calendar_libraries => [] }
    );
    my @created = run_step3( schedule_notice => '1', opts => $opts, edit_key => 'report_id_5_notice_id_7' );
    is( scalar @created, 0, 'edit flow queues nothing without emails' );
    my $scheduled = decode_json( $stored{scheduled_notices} );
    ok( !exists $scheduled->{'report_id_5_notice_id_7'}, 'old schedule removed' );
    ok( exists $scheduled->{'report_id_9_notice_id_BUILT_IN'}, 'new schedule stored' );
    is( $PE::Test::Template::PARAMS{scheduled}, 1, 'scheduled flag set' );
}

# 10. Editing with scheduling unchecked removes the old schedule
{
    $stored{scheduled_notices} = encode_json(
        { 'report_id_5_notice_id_7' =>
                { report_id => 5, notice_id => 7, use_built_in => 0, add_unsubscribe_link => 0,
                  use_calendar => 0, calendar_libraries => [] }
        }
    );
    my @created = run_step3( schedule_notice => '', opts => '{}', edit_key => 'report_id_5_notice_id_7' );
    is( scalar @created, 0, 'nothing queued' );
    my $scheduled = decode_json( $stored{scheduled_notices} );
    ok( !exists $scheduled->{'report_id_5_notice_id_7'}, 'schedule removed when scheduling was unchecked' );
    is( $PE::Test::Template::PARAMS{schedule_removed}, 1, 'schedule_removed flag set' );
}

# 11. Stale edit_key does not remove other schedules
{
    $stored{scheduled_notices} = encode_json(
        { 'report_id_3_notice_id_8' =>
                { report_id => 3, notice_id => 8, use_built_in => 0, add_unsubscribe_link => 0,
                  use_calendar => 0, calendar_libraries => [] }
        }
    );
    my @created = run_step3(
        schedule_notice => '1',
        opts            => encode_json(
            { report_id => 9, notice_id => 'BUILT_IN', use_built_in => 1, use_calendar => 0, calendar_libraries => [] }
        ),
        edit_key => 'report_id_42_notice_id_1',
    );
    my $scheduled = decode_json( $stored{scheduled_notices} );
    ok( exists $scheduled->{'report_id_3_notice_id_8'}, 'the unrelated schedule survives' );
    is( scalar keys %$scheduled, 2, 'stale edit_key leaves existing schedules alone' );
    is( $PE::Test::Template::PARAMS{scheduled}, 1, 'new schedule still stored' );
}

# 12. tool_step2 removal confirmation (edit with scheduling unchecked)
{
    %PE::Test::Template::PARAMS = ();
    my $cgi = CGI->new( { use_built_in => '1', edit_key => 'report_id_5_notice_id_7', schedule_notice => '' } );
    $plugin->{cgi} = $cgi;
    open my $old_out, '>&', \*STDOUT or die "save stdout: $!";
    close STDOUT;
    open STDOUT, '>', \my $stdout_buffer or die "redirect stdout: $!";
    eval { $plugin->tool_step2(); };
    my $error = $@;
    close STDOUT;
    open STDOUT, '>&', $old_out or die "restore stdout: $!";
    close $old_out;
    die $error if $error;
    is( $PE::Test::Template::PARAMS{remove_schedule}, 1, 'removal confirmation requested' );
    is( $PE::Test::Template::PARAMS{edit_key}, 'report_id_5_notice_id_7', 'edit_key carried to the confirmation page' );
    ok( !exists $PE::Test::Template::PARAMS{sent}, 'no emails are queued from the removal page' );
}

# 13. tool_step3 removal-only flow
{
    local $SIG{__WARN__} = sub { };
    $stored{scheduled_notices} = encode_json(
        { 'report_id_5_notice_id_7' =>
                { report_id => 5, notice_id => 7, use_built_in => 0, add_unsubscribe_link => 0,
                  use_calendar => 0, calendar_libraries => [] }
        }
    );
    my @created = run_step3( remove_schedule => '1', edit_key => 'report_id_5_notice_id_7' );
    is( scalar @created, 0, 'removal flow queues nothing' );
    my $scheduled = decode_json( $stored{scheduled_notices} );
    ok( !exists $scheduled->{'report_id_5_notice_id_7'}, 'schedule removed' );
    is( $PE::Test::Template::PARAMS{schedule_removed}, 1, 'schedule_removed flag set' );
    ok( !exists $PE::Test::Template::PARAMS{sent}, 'no email-sent banner on the removal page' );
}

# 14. Scheduling requested but invalid opts: the edited schedule is not removed
{
    local $SIG{__WARN__} = sub { };
    $stored{scheduled_notices} = encode_json(
        { 'report_id_5_notice_id_7' =>
                { report_id => 5, notice_id => 7, use_built_in => 0, add_unsubscribe_link => 0,
                  use_calendar => 0, calendar_libraries => [] }
        }
    );
    my @created = run_step3( schedule_notice => '1', opts => 'not-json', edit_key => 'report_id_5_notice_id_7' );
    my $scheduled = decode_json( $stored{scheduled_notices} );
    ok( exists $scheduled->{'report_id_5_notice_id_7'}, 'schedule kept when the new schedule is invalid' );
    ok( !exists $PE::Test::Template::PARAMS{schedule_removed}, 'no removal flag' );
}

done_testing();
1;
