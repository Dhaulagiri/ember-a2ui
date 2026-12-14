# ember-a2ui

## 0.2.1

### Patch Changes

- 6d8e981: Update web_core to 0.18.0 and markdown-it to 0.2.6, with release-matched conformance fixtures. Core now preserves non-root null values on v0.9 and v0.9.1 surfaces, fixes numeric string bindings and v1 catalog mixins, and validates expression identifiers and boolean check results more strictly. ChoicePicker sizes to its content in rows; set weight to fill a row or use CSS width to retain full width. Supported protocols remain v0.9, v0.9.1 and v1.0.

## 0.2.0

### Minor Changes

- f1e6c85: Apply a node's `@accessibility` attributes and validation state to Glimmer components hosted through `defineEmberComponent`, with `bindHostAccessibility` from `@a2ui/web_core`, as `@a2ui/react` does. Components receive `@accessibilityTarget` and `@validationErrorsTarget` modifiers to mark the elements that carry them. Hosts and the elements `A2uiNode` creates now dispatch `a2ui-element-connected`, and `A2uiNode` assigns only `node` to universal elements, since their `context` property is deprecated.
- f1e6c85: Add `processorOptions` to `A2uiSession`, passed to `MessageProcessor` as is, so an app can set `outboundListener` (agent function calls and errors), `validationConfig` and the processor's other options.
- f1e6c85: Update `@a2ui/web_core` to 0.17.0 and `@a2ui/markdown-it` to 0.2.5. Changes that reach apps through the basic catalog and `MessageProcessor` include:

  - A `v0.9.1` surface reports protocol version `v0.9.1` instead of `v0.9`. Actions sent from it still use `"v0.9"`.
  - The v1.0 `TextField` requires `value`.
  - `Modal` opens in a native `<dialog>`, so it renders in the top layer and closes on Escape.
  - Basic catalog components put `accessibility.label` and `description` on their inner semantic elements instead of the custom element host.
  - `MessageProcessor.dispose()`, and so `A2uiSession.dispose()`, disposes every surface.

  See the [`@a2ui/web_core` changelog](https://github.com/google/A2UI/blob/main/typescript/core/web_core/CHANGELOG.md) for the full list.

## 0.1.1

### Patch Changes

- 4b3e9d1: Include `CHANGELOG.md` in the published package.

## 0.1.0

Initial experimental release.

- `A2uiSession`, wrapping `@a2ui/web_core`'s `MessageProcessor` with tracked
  `surfaces`, `onAction` envelopes and `getClientMetadata()`.
- `A2uiSurfaces`, `A2uiSurface` and `A2uiNode` Glimmer components rendering the
  A2UI basic catalog (18 components).
- Protocol support for v1.0, v0.9 and v0.9.1 messages (v0.8 is not supported).
- `defineEmberComponent` and `extendBasicCatalog` for custom Glimmer catalog
  entries.
- A2UI Explorer demo app and QUnit integration tests.
