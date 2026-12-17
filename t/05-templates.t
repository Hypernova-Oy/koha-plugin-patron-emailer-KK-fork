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

# Rendering tests for tool-step2.tt through the real C4::Templates rendering
# path. Requires a resolvable real KOHA_CONF (unlike the other test files, the
# template include chain needs a real Koha installation).

use Test::More;
use FindBin qw($Bin);
use Cwd qw( abs_path );

BEGIN {
    my $conf = $ENV{KOHA_CONF} // '';
    my $real = $conf && -e $conf ? ( abs_path($conf) // '' ) : '';
    my $stub = abs_path("$Bin/koha-conf.xml") // '';
    unless ( $real && $stub && $real ne $stub ) {
        plan skip_all => 'Rendering test needs a real KOHA_CONF (set it, or run inside a Koha environment)';
    }
}

use lib "$Bin/..";
use lib '/kohadevbox/koha';
use lib '/home/koha/Koha';

use CGI;
use Koha::Plugins;
use C4::Templates;

# badtemplatecheck() only allows templates under the configured pluginsdir,
# so render the deployed copy - the one Koha actually loads.
my $pluginsdirs = C4::Context->config('pluginsdir');
$pluginsdirs = [$pluginsdirs] unless ref $pluginsdirs;
my $plugin_dir;
for my $dir ( @$pluginsdirs ) {
    my $candidate = "$dir/Koha/Plugin/Fi/NatLib/PatronEmailer";
    if ( -e "$candidate/tool-step2.tt" ) { $plugin_dir = $candidate; last; }
}
plan skip_all => 'Plugin templates not found under the configured pluginsdir'
    unless $plugin_dir;

sub render {
    my (%vars) = @_;
    my $template = C4::Templates::gettemplate( "$plugin_dir/tool-step2.tt", 'intranet', CGI->new );
    $template->param(
        CLASS => 'X', METHOD => 'tool', koha_version => '26.12.00.002',
        letters => [], not_found => [], opts => '{}', is_html => 0,
        letter_code => 'PEP_X', today => 'Thursday, 17 December 2026',
        %vars,
    );
    return $template->output;
}

my %base_email = (
    borrowernumber => 1, subject => 'S', content => 'C',
    to_address => 'a@example.org', from_address => 'b@example.org',
    branchcode => '_', module => 'BUILT_IN', code => 'BUILT_IN',
);

# 1. Library names (DB data) must be HTML-escaped in the closed-day warning
{
    my $out = render(
        calendar_closed_today => 1,
        calendar_names        => q{Evil <script>alert(1)</script> Library},
        schedule_notice       => 0,
        use_calendar          => 1,
    );
    unlike( $out, qr/<script>/, 'calendar_names is HTML-escaped (no XSS)' );
    like( $out,   qr/Evil &lt;script&gt;/, 'warning renders with escaped library name' );
    unlike( $out, qr/You can still schedule this notice/, 'no scheduling hint without schedule_notice' );
    unlike( $out, qr/Schedule report/, 'no schedule form without schedule_notice' );
    unlike( $out, qr/value="Send emails"/, 'no send button on the closed-day page' );
}

# 2. All recipients blocked -> schedule-only page, no preview
{
    my $out = render(
        sent => [], schedule_notice => 1, use_calendar => 1, calendar_blocked => 3,
    );
    unlike( $out, qr/Here is a preview of your emails/, 'no empty preview when every email was blocked' );
    like( $out, qr/all of the selected calendars are closed for every recipient/,
        'all-blocked message is shown' );
    like( $out, qr/name="schedule_notice"/, 'scheduling is still offered' );
    unlike( $out, qr/value="Send emails"/, 'no send button' );
}

# 3. Some recipients blocked -> preview with the note and a send button
{
    my $out = render(
        sent => [\%base_email], schedule_notice => 1, use_calendar => 1, calendar_blocked => 2,
    );
    like( $out, qr/Here is a preview of your emails/, 'preview is shown' );
    like( $out, qr/2 recipient\(s\) will not receive an email today/, 'blocked-recipient note is shown' );
    like( $out, qr/value="Send emails"/, 'send button is shown' );
    like( $out, qr{lib/datatables/datatables\.min}, 'DataTables assets are included' );
    like( $out, qr/patron_emailer_preview/, 'preview table has the DataTable id' );
    like( $out, qr/name="emails_json"/, 'emails are carried as a JSON payload' );
    unlike( $out, qr/name="content"/, 'no per-row hidden inputs anymore' );
}

# 4. Closed day with scheduling requested -> warning plus schedule form
{
    my $out = render(
        calendar_closed_today => 1,
        calendar_names        => 'Centerville',
        schedule_notice       => 1,
        use_calendar          => 1,
    );
    like( $out, qr/marked as closed in the calendar\(s\): Centerville/, 'warning is shown' );
    like( $out, qr/You can still schedule this notice/, 'scheduling hint is shown' );
    like( $out, qr/name="schedule_notice"/, 'schedule form is offered' );
    unlike( $out, qr/value="Send emails"/, 'no send button' );
}

# 5. tool-step1 inline scripts carry a CSP nonce
{
    my $template = C4::Templates::gettemplate( "$plugin_dir/tool-step1.tt", 'intranet', CGI->new );
    $template->param(
        CLASS => 'X', METHOD => 'tool', koha_version => '26.12.00.002',
        letters => [], subject => 'Test subject',
    );
    my $out = $template->output;
    like( $out, qr/<script nonce="[^"]*">\s*\$\(document\)/, 'step-1 inline script carries a CSP nonce' );
}



1;

# 6. configure page offers an Edit link for every scheduled notice
{
    my $template = C4::Templates::gettemplate( "$plugin_dir/configure.tt", 'intranet', CGI->new );
    $template->param(
        CLASS => 'Koha::Plugin::Fi::NatLib::PatronEmailer', METHOD => 'configure',
        koha_version => '26.12.00.002', body => 'B', subject => 'S', is_html => 0,
        delimiter => ',', salt => 'salt',
        scheduled_notices => {
            'report_id_5_notice_id_7' => {
                id => 'report_id_5_notice_id_7', report_name => 'Rep', letter_code => 'CODE',
                use_calendar => 1, calendar_libraries_names => 'Centerville', scheduled_on => '2026-12-17',
            },
        },
    );
    my $out = $template->output;
    like( $out, qr/method=tool&edit_key=report_id_5_notice_id_7/, 'Edit link points at the tool with the schedule key' );
    like( $out, qr/class=Koha%3A%3APlugin%3A%3AFi%3A%3ANatLib%3A%3APatronEmailer/, 'Edit link encodes the plugin class' );
}

# 7. tool-step1 renders prefilled controls when editing
{
    my $template = C4::Templates::gettemplate( "$plugin_dir/tool-step1.tt", 'intranet', CGI->new );
    $template->param(
        CLASS => 'X', METHOD => 'tool', koha_version => '26.12.00.002',
        letters => [ { id => 7, name => 'Letter X', branchcode => '', module => 'members',
                       message_transport_type => 'email', code => 'X' } ],
        subject => 'S',
        edit_key => 'report_id_5_notice_id_7', edit_report_id => 5, edit_notice_id => 7,
        edit_use_built_in => 0, edit_add_unsubscribe_link => 1, edit_use_calendar => 1,
        calendar_options => [
            { value => '__PATRON__', label => "Patron's home library", selected => 1 },
            { value => 'CPL', label => 'Centerville', selected => 1 },
            { value => 'MPL', label => 'Midway', selected => 0 },
        ],
    );
    my $out = $template->output;
    like( $out, qr/You are editing an existing schedule/, 'editing notice is shown' );
    like( $out, qr/name="edit_key" value="report_id_5_notice_id_7"/, 'edit_key is carried in the form' );
    like( $out, qr/name="report_id" value="5"/, 'report id is prefilled' );
    like( $out, qr/value="7" selected="selected"/, 'the scheduled notice is preselected' );
    unlike( $out, qr/id="use_built_in"[^>]*checked/, 'built-in checkbox unchecked for notice schedules' );
    like( $out, qr/id="add_unsubscribe_link"[^>]*checked="checked"/, 'unsubscribe checkbox is prefilled' );
    like( $out, qr/id="schedule_notice"[^>]*checked="checked"/, 'scheduling checkbox is prefilled' );
    like( $out, qr/id="use_calendar"[^>]*checked="checked"/, 'calendar checkbox is prefilled' );
    like( $out, qr/value="CPL" selected="selected"/, 'selected calendar stays selected' );
    unlike( $out, qr/value="MPL" selected="selected"/, 'other calendars are not selected' );
}

done_testing();
