Use TDD, following the red-green-refactor cycle.
Don't put literal code references in test names.
Where you can, lean on Elixir's gradual type checking to replace tests.
Don't add your coauthor line.
Before committing, run `mix precommit` and fix any issues it reports.
Do all development inside the project flake's nix shell (e.g. `nix develop -c mix test`); it provides the toolchain and the font environment variables the tests need.
