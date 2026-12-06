---
'ember-a2ui': minor
---

Update `@a2ui/web_core` to 0.17.0 and `@a2ui/markdown-it` to 0.2.5. Changes that reach apps through the basic catalog and `MessageProcessor` include:

- A `v0.9.1` surface reports protocol version `v0.9.1` instead of `v0.9`. Actions sent from it still use `"v0.9"`.
- The v1.0 `TextField` requires `value`.
- `Modal` opens in a native `<dialog>`, so it renders in the top layer and closes on Escape.
- Basic catalog components put `accessibility.label` and `description` on their inner semantic elements instead of the custom element host.
- `MessageProcessor.dispose()`, and so `A2uiSession.dispose()`, disposes every surface.

See the [`@a2ui/web_core` changelog](https://github.com/google/A2UI/blob/main/typescript/core/web_core/CHANGELOG.md) for the full list.
