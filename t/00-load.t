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

use Test::More;
use File::Find;
use FindBin;
# Minimal config stub so Koha modules load without a configured installation.
BEGIN { $ENV{KOHA_CONF} = "$FindBin::Bin/koha-conf.xml" unless $ENV{KOHA_CONF} && -e $ENV{KOHA_CONF}; }

# The plugin root (this repository), so Koha::Plugin::... modules can be loaded
my $lib = "$FindBin::Bin/..";

# Koha core location: environment variable, or known CI / dev locations
my @koha_paths = grep { $_ && -e "$_/C4/Context.pm" }
    ( $ENV{KOHA_PATH}, '/kohadevbox/koha', '/home/koha/Koha' );
plan skip_all => 'No Koha core installation found (set KOHA_PATH)' unless @koha_paths;

unshift( @INC, $lib, $koha_paths[0], "$koha_paths[0]/misc/translator/", "$koha_paths[0]/t/lib/" );

my @modules;
find(
    {
        bydepth  => 1,
        no_chdir => 1,
        wanted   => sub {
            my $m = $_;
            return unless $m =~ s/[.]pm$//;
            $m =~ s{^.*/Koha/}{Koha/};
            $m =~ s{/}{::}g;
            push @modules, $m;
        },
    },
    "$lib/Koha"
);

plan skip_all => 'No plugin modules found' unless @modules;

plan tests => scalar @modules;
use_ok($_) || BAIL_OUT("***** PROBLEMS LOADING FILE '$_'") for @modules;

1;
