import { modifier, type FunctionBasedModifier } from 'ember-modifier';
import {
  peekValue,
  setValue,
  type ComponentNode,
  type Signal,
} from '@a2ui/web_core';
import {
  createAccessibilityTargets,
  type AccessibilityTargets,
} from '@a2ui/web_core/universal';

/** A modifier that marks its element for the host's accessibility attributes. */
export type AccessibilityTargetModifier = FunctionBasedModifier<{
  Element: Element;
  Args: { Positional: []; Named: Record<string, never> };
}>;

/**
 * A node's accessibility targets (see `bindHostAccessibility` in
 * `@a2ui/web_core/universal`) and the modifiers a Glimmer component uses to
 * set them: `accessibilityTarget` on the element that carries the label,
 * description and validation state, `validationErrorsTarget` on the element
 * that shows the validation errors.
 */
export interface HostTargets extends AccessibilityTargets {
  readonly accessibilityTarget: AccessibilityTargetModifier;
  readonly validationErrorsTarget: AccessibilityTargetModifier;
}

function targetModifier(
  signal: Signal<Element | null>,
): AccessibilityTargetModifier {
  return modifier((element: Element) => {
    setValue(signal, element);
    return () => {
      if (peekValue(signal) === element) setValue(signal, null);
    };
  });
}

// One set per node, so the host and the component share it and re-renders
// keep the same modifiers.
const hostTargets = new WeakMap<ComponentNode, HostTargets>();

export function hostTargetsOf(node: ComponentNode): HostTargets {
  let targets = hostTargets.get(node);
  if (!targets) {
    const base = createAccessibilityTargets();
    targets = {
      ...base,
      accessibilityTarget: targetModifier(base.target),
      validationErrorsTarget: targetModifier(base.errors),
    };
    hostTargets.set(node, targets);
  }
  return targets;
}
