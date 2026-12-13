# Bugfix Report: Date Filters Misinterpret ISO Dates With Non-Gregorian Calendars

**Date:** 2026-12-14
**Status:** Fixed
**Ticket:** T-2082

## Description of the Issue

`DateFilterHelpers` parsed the documented `YYYY-MM-DD` machine input with a calendar copied from `Calendar.current`, keeping its identifier. On a device using the Buddhist calendar, `2026-08-03` round-trips as the same string but is Gregorian 1483-08-03. Japanese and other calendars can shift or reject dates. This affects `QueryTasksIntent`, the only caller that parses date strings. The ticket also named the visual Find Tasks absolute filters, but that intent takes `Date` parameters and never parses a string, so it was not affected.

## Investigation Summary

- Specs (`specs/shortcuts-friendly-intents/requirements.md` 1.5, 8.7; decisions 13) say absolute dates are interpreted "in the user's local timezone using Calendar.current" and that week boundaries follow the user's locale. Nothing requires parsing ISO strings in a non-Gregorian calendar; the intent is local time zone and locale-aware relative ranges.
- The "calendar identifier" comment came from T-1799 (#206).

## Discovered Root Cause

`localDayCalendar` started from `Calendar.current` and kept its identifier, so the `yyyy-MM-dd` formatter interpreted the year in the user's calendar era/year numbering. The round-trip validation compared strings in the same calendar, so it did not catch the mismatch.

## Resolution for the Issue

- `DateFilterHelpers.localDayCalendar` now uses a Gregorian calendar with `en_US_POSIX` and the user calendar's time zone.
- `dateFromString` takes an injectable `userCalendar` (default `.current`) so tests do not depend on the host.
- Relative ranges (start of week, month, year) are unchanged and still use the caller's calendar.

## Regression Tests

`DateFilterHelpersNonGregorianTests`: parsing under Buddhist, Japanese, Islamic Umm al-Qura, Republic of China and Persian calendars asserts the Gregorian instant; Buddhist round-trip through an ISO8601 formatter; Japanese leap-day and invalid-date handling. These use a fixed Pacific/Auckland time zone. One further case parses a range under a Buddhist calendar and checks it against `dateInRange`; it uses the host time zone because the absolute comparison does.
