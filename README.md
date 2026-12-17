This plugin takes a csv file containing patron information or a koha report and sends emails to the patrons based on the fields in the data.

You can choose to specify a template in the tool configuration or use an existing Koha notice.

The plugin will record the letter code in the database as "PEP\_" + letter code  or "PEP_BUILT_IN" for a notice specified in the tool

The CSV file must

- Start with a header line which names the columns used
- Contain a column titled `borrowernumber` containing the card numbers of the patrons to be emailed.
- Contain a column titled `email` containing the email addresses to be emailed ( if a patron has no email the letter will be queued as a print notice'

When configuring the email, template toolkit syntax is used to display any column names in the csv file.

For example, given the file 'Mailer-Report.csv':

    borrowernumber, email, firstname, surname, fines, libraryname
    10,aaron@example.com,Aaron,Spelling, 0.40, "The Spelling Schoool"
    11,donna@example.com,"Donna Karen E",Moore, 3.80, "Motivation International"
    12,bernice@example.com,Bernice,Documents, -785.00, "Sarbanes Oxley"
    13,lou@example.com,Lou,Segusi, 39.99, "Dewey Cheatem and Howe"

If you set the following email text under configuration:

    Dear [% firstname %] [% surname %],

    You have a balance of $[% fines %]

    Please pay these at [% libraryname %]

Then click the `Run Tool` link, you will be prompted to upload `Mailer-Report.csv`, which will send an email to each borrower in the file. Make sure that the variables being expanded (e.g. `[% firstname %]`) *exactly* match the column headers.

For example, an email containing the following content would be sent to Aaron Spelling's email address: 

    Dear Aaron Spelling,

    You have a balance of $0.40

    Please pay these at The Spelling Schoool

# Details

## Running the tests
The unit tests are hermetic: they do not need a database or a running Koha
installation. Koha source code is only needed to load the modules from; if
KOHA_CONF is not set, a minimal stub configuration from t/ is used
automatically.

    prove -v t/

If the Koha source tree is not in PERL5LIB, point KOHA_PATH at it:

    KOHA_PATH=/path/to/koha prove -v t/

In koha-testing-docker (CI) the paths are detected automatically.
t/05-templates.t renders the templates through C4::Templates and therefore
requires a real KOHA_CONF; it skips itself automatically when none is
available.

## Releasing
1. Commit your work to `main`.
2. Run `./hypernova-release.sh` - it computes the next version from the
   latest v* tag, renames the CHANGELOG [Unreleased] section and tags the
   release. `--push` pushes everything, `--build` also builds the .kpz
   locally for a preview, `--minor`/`--major` change the bump level.
3. Pushing the tag makes GitHub Actions build and publish the release
   automatically.

## Deployment
Koha loads the plugin from the unpacked copy under the plugins directory
(`custom-plugins/Koha/Plugin/...`), not from this git repository. After making
changes here, rebuild the .kpz with `local_build.sh` and upload it in
Koha (Administration -> Manage plugins -> Upload), or copy the changed files
from `Koha/` into the unpacked copy. Otherwise the running plugin keeps using
the previously uploaded version.

To send the emails:
* Run the desired report
* Save the results as CSV
  * Click 'Download->Comma separated text'
  * Save the file on your computer
* Run the plugin
 * Browse to More->Tools->Tool plugins
 * Click Actions -> Configure
 * Ensure the message is setup as you wish
 * Click Actions -> Run
 * Upload the CSV file you saved in step 2

## Scheduling reports

This plugin is able to use the `plugins_nightly.pl` cronjob.

It allows you to create an SQL report and have it email patrons daily.

To do it:
1. Create a SQL report
2. Navigate to Tools->[KK-fork] Patron Emailer
3. Enter report id
4. Choose a notice
5. Check "Schedule this notice to be run daily"
   Existing schedules can be edited or removed later from the plugin
   configuration page with the Edit link.
6. Optionally check "Use calendar" and select the calendars to check.
   Emails will not be generated on days when all of the selected calendars are closed,
   neither when running the tool manually nor in the nightly cron.
   "Patron's home library" checks each recipient's own library calendar,
   "Notice's library" checks the calendar of the library the selected notice belongs to.
