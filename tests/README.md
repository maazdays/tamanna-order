# TCM Fresh tests

Run before every change goes live:

    pip install playwright && python -m playwright install chromium
    python3 tests/run_tests.py            # everything (about 2 minutes)
    python3 tests/run_tests.py cart       # one test

The tests never touch the real database: all Supabase calls get `tests/catalog.json`
(the menu) or empty answers. They check the customer site on phone, tablet and
desktop (loading, rows and See all, cart 500 g / 1 kg / 5 kg cap, search, pages,
product sheet, checkout asks for location, Notify me, desktop header, Kannada),
plus the store app, rider app and pay page.

GitHub runs them on every push (Actions → "Site tests") and emails the owner if one fails.
When you add a new menu item, add it to `tests/catalog.json` too.
