# Changelog
All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.0.4] - 2026-12-17
### Fixed
- Works on both Koha 25.11 (Koha::Calendar) and 26.12+ (Koha::Library::Calendar); minimum_version is now 25.11.

## [0.0.3] - 2026-12-17
### Added
- Scheduled notices can be edited from the plugin configuration page: the new Edit link opens the tool with the schedule prefilled; submitting replaces the schedule, and unchecking scheduling removes it.

## [0.0.2] - 2026-12-17
### Added
- Scheduled notices can now respect Koha's library calendars. When scheduling a notice, check "Use calendar" and select the calendars to check: emails are not generated on days when all of the selected calendars are closed, neither when running the tool manually nor in the nightly cron. The calendars can be specific libraries, each recipient's home library, or the library of the selected notice.
- Unit tests covering the calendar helpers, scheduling, the nightly cron and email generation (t/).
### Changed
- The step 2 email preview is now a DataTable (search, sorting, pagination) styled like the rest of Koha. The emails are carried to the final step as a single JSON payload instead of per-row hidden inputs, so paging the table cannot drop queued messages.
### Fixed
- Scheduled notices using the plugin's own notice (built-in) no longer crash the nightly cron.
- The nightly cron and the tool now flush the library calendar cache before checking, so freshly added or removed closures are respected immediately.
- Library names are HTML-escaped on the step 2 closed-day warning (stored XSS).
- "Use calendar" can now be used for one-off runs without scheduling the notice, and the schedule checkbox on the step 2 confirmation page is functional again.
- Malformed stored schedule data no longer crashes the nightly cron, scheduling or the configuration page (guarded JSON decoding), and the step 1 inline script carries a CSP nonce.

## [1.1.3] - 2024-04-28
### Changed
- Big rework of internal code to match with KK-Koha Dev Team plugins template.


## [1.1.2] - 2023-11-29
### Added
- Added this changelog.
- And made first release as KK-Koha Plugin version.

### Changed
- No changes in this release.

### Removed
- No removals in this release.
