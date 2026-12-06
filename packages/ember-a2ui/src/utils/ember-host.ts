import type {
  ComponentContext,
  ComponentNode,
  SurfaceModel,
} from '@a2ui/web_core';
import {
  bindHostAccessibility,
  dispatchA2uiElementConnected,
  type A2uiWebComponentElement,
} from '@a2ui/web_core/universal';
import { HostRegistry } from './host-registry.ts';
import { hostTargetsOf } from './host-accessibility.ts';

/**
 * The custom element that stands in the DOM for a node implemented as a
 * Glimmer component (for example `<a2ui-ember-statcard>`). It holds no
 * implementation: when a Lit parent creates it and assigns `.node`, it
 * registers with its surface's `HostRegistry`, and the surface portals the
 * Glimmer content into it.
 *
 * The host applies the node's `accessibility` attributes and validation state
 * itself, so every Glimmer implementation gets them; a component marks the
 * elements they belong on with `@accessibilityTarget` and
 * `@validationErrorsTarget`.
 */
export class EmberHost extends HTMLElement implements A2uiWebComponentElement {
  /** @deprecated Assign `node` instead. */
  context?: ComponentContext;
  #node?: ComponentNode;
  #registry?: HostRegistry;
  #accessibilityNode?: ComponentNode;
  #stopAccessibility?: () => void;

  connectedCallback(): void {
    this.style.display = 'contents';
    this.#register();
    this.#bindAccessibility();
    dispatchA2uiElementConnected(this);
  }

  disconnectedCallback(): void {
    // Deferred, so re-parenting (a disconnect and a connect in the same task)
    // keeps the portal and the component's state.
    queueMicrotask(() => {
      if (!this.isConnected) {
        this.#registry?.delete(this);
        this.#registry = undefined;
        this.#unbindAccessibility();
      }
    });
  }

  set node(node: ComponentNode | undefined) {
    this.#node = node;
    this.context = node?.context;
    this.#register();
    this.#bindAccessibility();
  }

  get node(): ComponentNode | undefined {
    return this.#node;
  }

  #register(): void {
    const node = this.#node;
    if (!this.isConnected || !node) return;
    const surface = node.context?.dataContext.surface as
      SurfaceModel | undefined;
    if (!surface) return;
    const registry = HostRegistry.forSurface(surface);
    // A node from another surface moves the host to that surface.
    if (this.#registry !== registry) this.#registry?.delete(this);
    this.#registry = registry;
    registry.add(this, node);
  }

  /** Keeps the ARIA attributes in step with the node while connected. */
  #bindAccessibility(): void {
    const node = this.#node;
    if (!this.isConnected || node === this.#accessibilityNode) return;
    this.#unbindAccessibility();
    this.#accessibilityNode = node;
    if (node) {
      this.#stopAccessibility = bindHostAccessibility(
        this,
        node,
        hostTargetsOf(node),
      );
    }
  }

  #unbindAccessibility(): void {
    this.#stopAccessibility?.();
    this.#stopAccessibility = undefined;
    this.#accessibilityNode = undefined;
  }
}
