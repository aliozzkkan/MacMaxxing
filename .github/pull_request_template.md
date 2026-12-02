## Summary

What changes and why? Link the issue it fixes, if any.

## Checks

- [ ] `swift build` passes and the relevant `swift test --filter ...` tests pass
- [ ] New logic has tests; preference tests use `InMemoryTestDefaults`
- [ ] `python3 scripts/check_swift_quality.py` and `python3 -m unittest discover -s scripts/tests` pass
- [ ] Localization checks pass if user-visible strings changed
- [ ] `./scripts/release_check.sh` passes if packaging or release behaviour changed

## UI changes

- [ ] Not applicable
- [ ] Checked at every supported size (widgets: including `2x3` and `2x4`) and in light/dark appearance
- [ ] Render tests added or updated (see `docs/TESTING.md`)
- [ ] Screenshots attached, with no personal data

## Safety

- [ ] No secrets, signing or catalog keys, or personal data are committed
- [ ] `PRIVACY.md` is updated if data or permissions change
- [ ] Third-party code keeps its license and is listed in `THIRD_PARTY_NOTICES.md`

## Notes

Remaining risks or follow-up work, if any.
