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

# Unit tests for generate_email().
# Patrons, letters and preferences are mocked: no database needed.

use Test::More;
use Test::MockModule;
use FindBin qw($Bin);
# Minimal config stub so Koha modules load without a configured installation.
BEGIN { $ENV{KOHA_CONF} = "$FindBin::Bin/koha-conf.xml" unless $ENV{KOHA_CONF} && -e $ENV{KOHA_CONF}; }
use Digest::MD5 qw( md5_hex );

use lib "$Bin/..";
use lib ( $ENV{KOHA_PATH} ? $ENV{KOHA_PATH} : () );
use lib '/kohadevbox/koha';
use lib '/home/koha/Koha';

use C4::Context;
use C4::Letters;
use Koha::Patrons;
use Koha::Plugin::Fi::NatLib::PatronEmailer;

{
    package PE::Test::Patron;
    sub new            { my ($class, %args) = @_; return bless \%args, $class }
    sub borrowernumber { $_[0]->{borrowernumber} }
    sub id             { $_[0]->{id} }
    sub branchcode     { $_[0]->{branchcode} }
    sub lang           { $_[0]->{lang} }
    sub email          { $_[0]->{email} }
}

my $PATRON = PE::Test::Patron->new(
    borrowernumber => 10, id => 12345, branchcode => 'OPENB', lang => 'default', email => 'patron@example.org',
);

my $patrons_mock = Test::MockModule->new('Koha::Patrons');
$patrons_mock->mock( find => sub {
    my ($class, $params) = @_;
    return $params->{borrowernumber} == 10 ? $PATRON : undef;
} );

my $letters_mock = Test::MockModule->new('C4::Letters');
$letters_mock->mock( _process_tt => sub {
    my ($params) = @_;
    return "PROCESSED(" . $params->{content} . ")";
} );

my %prefs = (
    Version               => '26.1200000',
    OPACBaseURL           => 'https://opac.example.org',
    KohaAdminEmailAddress => 'library@example.org',
);
my $context_mock = Test::MockModule->new('C4::Context');
$context_mock->mock( preference => sub { my ($self, $key) = @_; return $prefs{$key}; } );

my %stored = (
    __INSTALLED__         => 1,
    __INSTALLED_VERSION__ => '{VERSION}',
    body                  => 'Dear [% firstname %]',
    subject               => 'Notice subject',
    is_html               => '',
    salt                  => 'testsalt',
);

my $plugin_mock = Test::MockModule->new('Koha::Plugin::Fi::NatLib::PatronEmailer');
$plugin_mock->mock( retrieve_data => sub { my ($self, $key) = @_; return $stored{$key}; } );
$plugin_mock->mock( store_data    => sub { my ($self, $data) = @_; @stored{keys %$data} = values %$data; return $self; } );

my $plugin = Koha::Plugin::Fi::NatLib::PatronEmailer->new( { enable_plugins => 1 } );

# Basic built-in notice email
my $email = $plugin->generate_email(
    { borrowernumber => 10, email => 'line@example.org' },
    $stored{body}, $stored{subject}, 0, undef, 0
);
ok( $email, 'email is generated' );
is( $email->{borrowernumber}, 10, 'borrowernumber is set' );
is( $email->{to_address}, 'line@example.org', 'line email wins over the patron email' );
is( $email->{from_address}, 'library@example.org', 'from_address defaults to KohaAdminEmailAddress' );
is( $email->{content}, 'PROCESSED(Dear [% firstname %])', 'body is processed' );
is( $email->{subject}, 'PROCESSED(Notice subject)', 'subject is processed' );
is( $email->{status}, 'pending', 'not unsubscribed -> pending' );
is( $email->{module}, 'BUILT_IN', 'module is BUILT_IN for the plugin notice' );
is( $email->{patron_branchcode}, 'OPENB', 'patron_branchcode is returned (needed by the cron calendar check)' );
unlike( $email->{content}, qr/unsubscribe/, 'no unsubscribe link when not requested' );

# Unsubscribe link
$email = $plugin->generate_email( { borrowernumber => 10 }, $stored{body}, $stored{subject}, 0, undef, 1 );
my $hash = md5_hex( 'testsalt' . 12345 );
like( $email->{content},
    qr{https://opac.example.org/api/v1/contrib/patronemailer/patrons/unsubscribe/$hash/10/_/BUILT_IN/BUILT_IN},
    'unsubscribe link is appended with the correct format' );

# Unsubscribed patron (notice-specific key)
$stored{ 'unsub-10-BUILT_IN,BUILT_IN' } = 1;
$email = $plugin->generate_email( { borrowernumber => 10 }, $stored{body}, $stored{subject}, 0, undef, 0 );
is( $email->{status}, 'deleted', 'unsubscribed patron -> deleted' );
delete $stored{ 'unsub-10-BUILT_IN,BUILT_IN' };

# Globally unsubscribed patron
$stored{ 'unsub-10-__ALL__' } = 1;
$email = $plugin->generate_email( { borrowernumber => 10 }, $stored{body}, $stored{subject}, 0, undef, 0 );
is( $email->{status}, 'deleted', 'globally unsubscribed patron -> deleted' );
delete $stored{ 'unsub-10-__ALL__' };

# Patron email fallback
$email = $plugin->generate_email( { borrowernumber => 10 }, $stored{body}, $stored{subject}, 0, undef, 0 );
is( $email->{to_address}, 'patron@example.org', 'falls back to the patron email when the line has none' );

# From address from the line
$email = $plugin->generate_email(
    { borrowernumber => 10, email => 'line@example.org', from => 'sender@example.org' },
    $stored{body}, $stored{subject}, 0, undef, 0
);
is( $email->{from_address}, 'sender@example.org', 'line from address wins' );

# Unknown patron
$email = $plugin->generate_email( { borrowernumber => 99 }, $stored{body}, $stored{subject}, 0, undef, 0 );
ok( !$email, 'no email is generated for an unknown patron' );

done_testing();

1;
