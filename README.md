# Coffer
Family expenses, income and resale profit. A static site with its own Supabase project.

- `config.js`: the Supabase address and public key
- `supabase/setup.sql`: run once in a new Supabase project, then `owner-code.sql` for the owner's first login
- In Supabase, Authentication: turn off "Confirm email". Sign-up stays on; the database refuses anyone without an invite
- `android/`: the Android app, built by the "Build Android app" workflow
- When a file changes, raise the number in `sw.js`
