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

# Guards the version/date placeholders that the release CI (.github/workflows/
# main.yml) and build.sh substitute when building a .kpz release. If these
# lines disappear, tagged releases ship with version => '{VERSION}'.

use Test::More;
use FindBin qw($Bin);

my $pm_file = "$Bin/../Koha/Plugin/Fi/NatLib/PatronEmailer.pm";
open my $fh, '<', $pm_file or plan skip_all => "cannot read $pm_file";
my $content = do { local $/; <$fh> };
close $fh;

like( $content, qr/^our \$VERSION = "\{VERSION\}"; #PLACEHOLDER$/m,
    'VERSION placeholder present for the release builds' );
like( $content, qr/^our \$DATE_UPDATED = "\d{4}-\d{2}-\d{2}"; #PLACEHOLDER$/m,
    'DATE_UPDATED placeholder present for the release builds' );
like( $content, qr/date_updated\s+=>\s+\$DATE_UPDATED,/m,
    'metadata date_updated uses the DATE_UPDATED variable' );

done_testing();

1;
