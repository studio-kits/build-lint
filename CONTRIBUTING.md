# Contributing

- Open an issue before a big change, so nobody wastes their time.
- Add a test for every bug you fix or rule you add.
- Run the Python tests, and the Blender or Studio tests if you touched that code.
- Keep the Python tools free of extra packages.
- A check must not change the place. Only buttons that say so may edit, and each edit must be one undo step.
- Never include API keys, asset IDs you don't own, or other people's models.

To add an audit rule, describe it in `Audit.RULES`, report it in `check`, and add a case to `tests/studio_test.luau`.
