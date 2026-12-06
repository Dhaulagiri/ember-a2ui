---
'ember-a2ui': minor
---

Apply a node's `@accessibility` attributes and validation state to Glimmer components hosted through `defineEmberComponent`, with `bindHostAccessibility` from `@a2ui/web_core`, as `@a2ui/react` does. Components receive `@accessibilityTarget` and `@validationErrorsTarget` modifiers to mark the elements that carry them. Hosts and the elements `A2uiNode` creates now dispatch `a2ui-element-connected`, and `A2uiNode` assigns only `node` to universal elements, since their `context` property is deprecated.
