// Runs A2UI's framework adapter conformance suites against ember-a2ui: the
// cases @a2ui/lit and @a2ui/react run, from conformance/core/adapter_conformance.yaml,
// conformance/core/accessibility.yaml and conformance/adapter/adapter_conformance_v0_9.yaml.
// It follows @a2ui/lit's harness at the same commit
// (typescript/renderers/lit/src/tests/adapter_harness.ts), with the surface
// rendered by `<A2uiSurface>` instead of `<a2ui-surface>`.
// `scripts/sync-conformance.py` updates the suites.
import type { TOC } from '@ember/component/template-only';
import { tracked } from '@glimmer/tracking';
import { module, test } from 'qunit';
import type Assert from 'qunit';
import { getRootElement, render, settled } from '@ember/test-helpers';
import {
  A2uiSession,
  A2uiSurface,
  defineEmberComponent,
  extendBasicCatalog,
  z,
  type ComponentNode,
  type EmberComponentSignature,
  type SurfaceModel,
} from 'ember-a2ui';
import type { FunctionImplementation, ValidationConfig } from '@a2ui/web_core';
import { A2uiClientMessageSchema } from '@a2ui/web_core/v0_9';
import { RendererToAgentMessageSchema } from '@a2ui/web_core/v1_0';
import { setupRenderingTest } from 'test-app/tests/helpers';
import {
  accessibilityCases,
  adapterCases,
  adapterV09Cases,
  source,
} from './suites';

type QUnitAssert = typeof Assert.assert;
type Json = Record<string, unknown>;

interface ExpectedAccessibilityNode {
  label?: string;
  description?: string;
  live?: string;
  hidden?: boolean;
  role?: string;
  checked?: boolean;
}

interface AccessibilityAssertions {
  accessibilityTree?: Record<string, ExpectedAccessibilityNode>;
  axeCore?: string[];
}

interface AccessibilityStep {
  messages: unknown[];
  assertions: AccessibilityAssertions;
}

interface AccessibilityTestCase {
  name: string;
  description?: string;
  messages?: unknown[];
  assertions?: AccessibilityAssertions;
  steps?: AccessibilityStep[];
}

interface ExpectedViewNode {
  id: string;
  type?: string;
  state?: string;
  occupiesLayout?: boolean;
  text?: string;
  value?: unknown;
  url?: string;
  name?: string;
  axis?: string;
  badgeText?: string;
  isValid?: boolean;
  validationErrors?: string[];
  validationResults?: unknown[];
  hints?: string[];
  children?: ExpectedViewNode[];
}

interface ExpectedAction {
  name: string;
  surfaceId: string;
  sourceComponentId: string;
  context?: Json;
}

interface ExpectedError {
  code?: string;
  surfaceId?: string;
  message?: string;
}

interface AdapterStep {
  op:
    | 'process_messages'
    | 'user_input'
    | 'user_gesture'
    | 'programmatic_invoke'
    | 'unmount_surface';
  messages?: unknown[];
  targetNode?: string;
  inputValue?: unknown;
  userActivation?: boolean;
  expectViewTree?: ExpectedViewNode;
  expectDataModel?: Json;
  expectSameViewIdentity?: string[];
  expectNewViewIdentity?: string[];
  expectDisposedNodes?: string[];
  expectSurfaceRemoved?: boolean;
  expectActions?: ExpectedAction[];
  expectErrors?: ExpectedError[];
  expectOutbound?: Json[];
  expectAccessibilityTree?: Record<string, ExpectedAccessibilityNode>;
  expectThemeAbsent?: boolean;
  expectActiveSubscriptions?: number;
}

interface SecondaryCatalogSpec {
  catalogId: string;
  protocolVersion?: string;
  components?: Json;
  functions?: Json;
}

interface AdapterTestCase {
  name: string;
  description?: string;
  protocolVersion?: string;
  strictMode?: boolean;
  catalogs?: SecondaryCatalogSpec[];
  steps: AdapterStep[];
}

type RecordedError = { code: string; message: string; surfaceId: string };

/**
 * What ember-a2ui doesn't support yet, keyed by `<case>` or
 * `<case>/<op | step key | view tree key | assertion key>`, each with the
 * reason. A matching case runs as a todo, which must still fail, so a fix
 * shows up as a failure until its entry goes. The entries are @a2ui/lit's,
 * since both draw the basic catalog with the same universal elements.
 */
const KNOWN_GAPS: Record<string, string> = {
  'validation_results_error_disables_warning_allows/hints':
    'SHOULD in the framework adapter specification; the universal TextField does not show hints',
};

function collectKeys(value: unknown, out: Set<string>) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return;
  for (const [key, inner] of Object.entries(value)) {
    out.add(key);
    if (key === 'children' && Array.isArray(inner)) {
      inner.forEach((child) => collectKeys(child, out));
    }
  }
}

/** The KNOWN_GAPS key a case matches, if any. */
function gapFor(name: string, steps: Json[]): string | undefined {
  if (KNOWN_GAPS[name]) return name;
  for (const step of steps) {
    const keys = new Set(Object.keys(step));
    if (typeof step['op'] === 'string') keys.add(step['op']);
    collectKeys(step['expectViewTree'], keys);
    collectKeys(step['assertions'], keys);
    for (const key of keys) {
      if (KNOWN_GAPS[`${name}/${key}`]) return `${name}/${key}`;
    }
  }
  return undefined;
}

/* The catalogs: the basic catalog plus the suite's test function */

const BASIC_CATALOG_IDS: Record<string, string> = {
  '1.0': 'https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json',
  'v0.9': 'https://a2ui.org/specification/v0_9/catalogs/basic/catalog.json',
};

// The function local `functionCall` cases call.
const incrementCounter = {
  name: 'incrementCounter',
  returnType: 'void',
  schema: z.object({
    path: z.string().optional(),
    targetPath: z.string().optional(),
    step: z.any().optional(),
    amount: z.any().optional(),
  }),
  execute: (
    args: {
      path?: string;
      targetPath?: string;
      step?: number;
      amount?: number;
    },
    context: {
      dataModel: {
        get(path: string): unknown;
        set(path: string, value: unknown): void;
      };
    },
  ) => {
    const path = args.path ?? args.targetPath ?? '/counter';
    const current = Number(context.dataModel.get(path) ?? 0);
    context.dataModel.set(path, current + (args.step ?? args.amount ?? 1));
  },
} as unknown as FunctionImplementation;

// A secondary catalog's components are drawn by a Glimmer component, which
// covers ember-a2ui's own hosting of custom catalog entries.
const Badge: TOC<EmberComponentSignature<{ badgeText?: string }>> = <template>
  <span class="a2ui-custom-badge">{{@props.badgeText}}</span>
</template>;

// Functions a secondary catalog declares without a handler, so the processor
// routes calls to them to the agent.
function declaredFunctions(spec: SecondaryCatalogSpec) {
  return Object.entries(spec.functions ?? {}).map(([name, definition]) => {
    const record = definition as Json;
    return {
      name,
      returnType: record['returnType'] ?? 'any',
      schema: z.object({}).passthrough(),
      allowedCallers: record['allowedCallers'],
      requiresUserActivation: record['requiresUserActivation'],
    } as unknown as FunctionImplementation;
  });
}

function buildCatalogs(protocolVersion: string, testCase?: AdapterTestCase) {
  const version = protocolVersion.startsWith('v0.9') ? 'v0.9' : '1.0';
  return [
    extendBasicCatalog(BASIC_CATALOG_IDS[version]!, [], {
      version,
      functions: [incrementCounter],
    }),
    ...(testCase?.catalogs ?? []).map((spec) =>
      extendBasicCatalog(
        spec.catalogId,
        Object.keys(spec.components ?? {}).map((name) =>
          defineEmberComponent({
            name,
            schema: z.object({ badgeText: z.string().optional() }),
            component: Badge,
          }),
        ),
        {
          version: spec.protocolVersion?.startsWith('v0.9') ? 'v0.9' : '1.0',
          includeBasic: false,
          functions: declaredFunctions(spec),
        },
      ),
    ),
  ];
}

function validationConfigFor(
  strictMode: boolean | undefined,
): ValidationConfig | undefined {
  if (strictMode === undefined) return undefined;
  const allow = !strictMode;
  return {
    allowOrphanComponents: allow,
    allowDanglingReferences: allow,
    allowMissingRoot: allow,
    allowUnknownElements: allow,
  };
}

/* Reading the rendered view */

type A2uiElement = HTMLElement & {
  node?: ComponentNode;
  context?: {
    componentModel: { id: string; properties: Json };
    dataContext: {
      path: string;
      resolveAction(
        action: unknown,
        options: { userActivation: boolean },
      ): void;
    };
  };
  activeIndex?: number;
  isOpen?: boolean;
};

function allElements(container: Element): A2uiElement[] {
  return Array.from(container.querySelectorAll<A2uiElement>('*'));
}

function findByComponentId(
  container: Element,
  componentId: string,
): A2uiElement | undefined {
  return allElements(container).find(
    (el) => el.context?.componentModel.id === componentId,
  );
}

function findForNode(
  container: Element,
  target: ComponentNode,
): A2uiElement | undefined {
  return allElements(container).find(
    (el) =>
      el.node === target ||
      (el.node === undefined &&
        el.context?.componentModel.id === target.componentId &&
        el.context.dataContext.path === target.dataPath),
  );
}

// A node's props are a signal; web_core's default is a Preact signal.
function propsOf(node: ComponentNode): Json {
  return (node.props as unknown as { value: Json }).value;
}

function isNode(value: unknown): value is ComponentNode {
  return (
    typeof value === 'object' &&
    value !== null &&
    'componentId' in value &&
    'props' in value
  );
}

// A ResolvedBinding (or WritableBinding) holds a bound prop's value.
function unwrap(value: unknown): unknown {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    return value;
  }
  const keys = Object.keys(value);
  return keys.includes('value') &&
    keys.every((key) => ['value', 'set', 'path'].includes(key))
    ? (value as { value: unknown }).value
    : value;
}

// The children a node shows: a Tabs node its active tab's child, and a Modal
// node its trigger, plus its content while open.
function childrenOf(node: ComponentNode, container?: Element): ComponentNode[] {
  const props = propsOf(node);
  if (Array.isArray(props['children'])) {
    return props['children'].filter(isNode);
  }
  if (isNode(props['child'])) {
    return [props['child']];
  }
  if (Array.isArray(props['tabs'])) {
    const el = container ? findForNode(container, node) : undefined;
    const tab = (props['tabs'] as { child?: unknown }[])[el?.activeIndex ?? 0];
    return tab && isNode(tab.child) ? [tab.child] : [];
  }
  if (isNode(props['trigger'])) {
    const el = container ? findForNode(container, node) : undefined;
    const open =
      el?.isOpen === true || Boolean(el?.querySelector('.a2ui-modal-content'));
    return open && isNode(props['content'])
      ? [props['trigger'], props['content']]
      : [props['trigger']];
  }
  return [];
}

function rootNode(container: Element): ComponentNode | undefined {
  return findByComponentId(container, 'root')?.node;
}

function resolveIdentity(container: Element, path: string) {
  if (path === 'root') {
    return findByComponentId(container, 'root');
  }
  const match = /^root\/children\/(\d+)$/.exec(path);
  const root = rootNode(container);
  if (match && root) {
    const child = childrenOf(root)[Number(match[1])];
    return child ? findForNode(container, child) : undefined;
  }
  return findByComponentId(container, path);
}

function snapshotIdentities(container: Element) {
  const map = new Map<string, HTMLElement>();
  const root = rootNode(container);
  if (!root) {
    return map;
  }
  const rootEl = resolveIdentity(container, 'root');
  if (rootEl) {
    map.set('root', rootEl);
  }
  childrenOf(root).forEach((child, index) => {
    const el = findForNode(container, child);
    if (el) {
      map.set(`root/children/${index}`, el);
    }
  });
  return map;
}

function snapshotNodes(container: Element) {
  const map = new Map<string, ComponentNode>();
  const visit = (node: ComponentNode, path: string) => {
    map.set(path, node);
    map.set(node.componentId, node);
    childrenOf(node).forEach((child, index) =>
      visit(child, `${path}/children/${index}`),
    );
  };
  const root = rootNode(container);
  if (root) visit(root, 'root');
  return map;
}

// Lit elements finish rendering asynchronously, after Ember settles.
async function settle(container: Element) {
  for (let pass = 0; pass < 3; pass++) {
    await settled();
    for (const el of [container, ...allElements(container)]) {
      const lit = el as unknown as { updateComplete?: Promise<boolean> };
      if (lit.updateComplete) {
        await lit.updateComplete;
      }
    }
  }
}

/* Assertions */

function assertViewTree(
  assert: QUnitAssert,
  container: Element,
  actual: ComponentNode | undefined,
  expected: ExpectedViewNode,
) {
  const at = `"${expected.id}"`;
  assert.ok(actual, `${at} has a node`);
  if (!actual) return;
  assert.strictEqual(actual.componentId, expected.id, `${at} id`);
  if (expected.type !== undefined) {
    assert.strictEqual(actual.type, expected.type, `${at} type`);
  }
  if (expected.state !== undefined) {
    assert.strictEqual(actual.state, expected.state, `${at} state`);
  }
  const el = findForNode(container, actual);
  if (expected.occupiesLayout !== undefined) {
    const occupies =
      el !== undefined &&
      !el.hidden &&
      window.getComputedStyle(el).display !== 'none';
    assert.strictEqual(
      occupies,
      expected.occupiesLayout,
      `${at} occupies layout`,
    );
  }
  if (actual.state === 'resolved') {
    assert.ok(el, `${at} is mounted`);
  }
  const props = propsOf(actual);
  if (expected.text !== undefined) {
    assert.strictEqual(unwrap(props['text']), expected.text, `${at} text`);
    assert.ok(el?.textContent?.includes(expected.text), `${at} shows its text`);
  }
  if (expected.value !== undefined) {
    assert.deepEqual(unwrap(props['value']), expected.value, `${at} value`);
  }
  if (expected.url !== undefined) {
    assert.strictEqual(unwrap(props['url']), expected.url, `${at} url`);
    const media = el?.querySelector('img, video, audio');
    if (media) {
      assert.strictEqual(
        media.getAttribute('src'),
        expected.url,
        `${at} shows its url`,
      );
    }
  }
  if (expected.name !== undefined) {
    assert.strictEqual(unwrap(props['name']), expected.name, `${at} name`);
  }
  if (expected.axis !== undefined) {
    assert.strictEqual(unwrap(props['axis']), expected.axis, `${at} axis`);
  }
  if (expected.badgeText !== undefined) {
    assert.strictEqual(
      unwrap(props['badgeText']),
      expected.badgeText,
      `${at} badgeText`,
    );
    assert.ok(
      el?.textContent?.includes(expected.badgeText),
      `${at} shows its badge`,
    );
  }
  if (expected.isValid !== undefined) {
    assert.strictEqual(props['isValid'], expected.isValid, `${at} isValid`);
    const field = el?.querySelector('.a2ui-textfield');
    if (field) {
      assert.strictEqual(
        field.classList.contains('a2ui-invalid'),
        !expected.isValid,
        `${at} draws its validity`,
      );
    }
  }
  if (expected.validationErrors !== undefined) {
    assert.deepEqual(
      props['validationErrors'],
      expected.validationErrors,
      `${at} validationErrors`,
    );
  }
  if (expected.validationResults !== undefined) {
    assert.deepEqual(
      props['validationResults'],
      expected.validationResults,
      `${at} validationResults`,
    );
  }
  for (const hint of expected.hints ?? []) {
    assert.ok(el?.textContent?.includes(hint), `${at} shows hint "${hint}"`);
  }
  if (expected.children !== undefined) {
    const children = childrenOf(actual, container);
    assert.strictEqual(
      children.length,
      expected.children.length,
      `${at} child count`,
    );
    expected.children.forEach((child, index) => {
      assertViewTree(assert, container, children[index], child);
    });
  }
}

function isInNestedComponent(host: Element, candidate: Element) {
  for (
    let current: Element | null = candidate;
    current && current !== host;
    current = current.parentElement
  ) {
    const el = current as A2uiElement;
    if (el.context || el.node) return true;
  }
  return false;
}

// An attribute on the host or, as the universal elements put labels on their
// inner semantic element, on an element inside it that no nested component
// owns.
function ownAttribute(el: HTMLElement, name: string) {
  const own = el.getAttribute(name);
  if (own) return own;
  for (const inner of Array.from(el.querySelectorAll(`[${name}]`))) {
    if (
      !isInNestedComponent(el, inner) &&
      !inner.matches('.a2ui-filter-input, .a2ui-modal-close')
    ) {
      const value = inner.getAttribute(name);
      if (value) return value;
    }
  }
  return undefined;
}

function accessibleLabel(el: HTMLElement) {
  return (
    ownAttribute(el, 'aria-label') ||
    el.querySelector('button')?.textContent?.trim() ||
    el.querySelector('label')?.textContent?.trim() ||
    el.textContent?.trim() ||
    undefined
  );
}

function semanticRole(el: HTMLElement) {
  const role = el.getAttribute('role');
  if (role) return role;
  if (el.querySelector('button')) return 'button';
  if (el.querySelector('input[type="checkbox"]')) return 'checkbox';
  if (el.querySelector('input[type="radio"]')) return 'radiogroup';
  if (
    el.querySelector(
      'input:not([type="checkbox"]):not([type="radio"]):not([type="range"]), textarea',
    )
  ) {
    return 'textbox';
  }
  return undefined;
}

function assertAccessibility(
  assert: QUnitAssert,
  container: Element,
  componentId: string,
  expected: ExpectedAccessibilityNode,
) {
  const el = findByComponentId(container, componentId);
  const at = `"${componentId}"`;
  assert.ok(el, `${at} is mounted`);
  if (!el) return;
  if (expected.label !== undefined) {
    assert.strictEqual(accessibleLabel(el), expected.label, `${at} label`);
  }
  if (expected.description !== undefined) {
    assert.strictEqual(
      ownAttribute(el, 'aria-description'),
      expected.description,
      `${at} description`,
    );
  }
  if (expected.live !== undefined) {
    assert.strictEqual(
      el.getAttribute('aria-live'),
      expected.live,
      `${at} live`,
    );
  }
  if (expected.hidden !== undefined) {
    assert.strictEqual(
      el.getAttribute('aria-hidden'),
      String(expected.hidden),
      `${at} hidden`,
    );
  }
  if (expected.role !== undefined) {
    assert.strictEqual(semanticRole(el), expected.role, `${at} role`);
  }
  if (expected.checked !== undefined) {
    const box = el.querySelector<HTMLInputElement>('input[type="checkbox"]');
    assert.strictEqual(box?.checked, expected.checked, `${at} checked`);
  }
}

// The attribute-level subset @a2ui/lit checks in place of axe-core.
function assertAxeRules(
  assert: QUnitAssert,
  container: Element,
  rules: string[],
) {
  if (rules.includes('button-name')) {
    for (const button of Array.from(container.querySelectorAll('button'))) {
      const host = button.closest('a2ui-basic-button');
      const name =
        button.getAttribute('aria-label') ||
        host?.getAttribute('aria-label') ||
        button.textContent?.trim();
      assert.ok(name, 'a rendered button has an accessible name');
    }
  }
  if (rules.includes('aria-valid-attr-value')) {
    for (const node of Array.from(container.querySelectorAll('[aria-live]'))) {
      const value = node.getAttribute('aria-live');
      assert.ok(
        value !== null && ['off', 'polite', 'assertive'].includes(value),
        `aria-live is valid: ${String(value)}`,
      );
    }
  }
}

function countSubscriptions(surface: SurfaceModel) {
  const model = surface as unknown as {
    componentsModel: {
      onCreated: { listeners: Set<unknown> };
      onDeleted: { listeners: Set<unknown> };
    };
    dataModel: { subscriptions: Map<string, Set<unknown>> };
  };
  return (
    model.componentsModel.onCreated.listeners.size +
    model.componentsModel.onDeleted.listeners.size +
    model.dataModel.subscriptions.size
  );
}

/* Outbound envelopes */

function actionEnvelope(action: Json, version: string): Json {
  const payload: Json = {
    name: action['name'],
    surfaceId: action['surfaceId'],
    sourceComponentId: action['sourceComponentId'],
    timestamp: action['timestamp'],
    context: action['context'] ?? {},
  };
  if (action['userMessage'] !== undefined) {
    payload['userMessage'] = action['userMessage'];
  }
  if (action['metadata'] !== undefined) {
    payload['metadata'] = action['metadata'];
  }
  return { version, action: payload };
}

function errorEnvelope(error: Json, surfaceId: string, version: string): Json {
  const payload: Json = { code: error['code'], message: error['message'] };
  if (typeof error['functionCallId'] === 'string') {
    payload['functionCallId'] = error['functionCallId'];
  } else {
    payload['surfaceId'] =
      typeof error['surfaceId'] === 'string' ? error['surfaceId'] : surfaceId;
  }
  if (typeof error['path'] === 'string') {
    payload['path'] = error['path'];
  }
  return { version, error: payload };
}

function isMatchAny(value: unknown) {
  return (
    typeof value === 'object' &&
    value !== null &&
    !Array.isArray(value) &&
    Object.keys(value).length === 1 &&
    (value as Json)['$match'] === 'any'
  );
}

function assertMatches(
  assert: QUnitAssert,
  actual: unknown,
  expected: unknown,
  where: string,
) {
  if (isMatchAny(expected)) {
    assert.ok(actual !== undefined && actual !== null, `${where} is set`);
  } else if (Array.isArray(expected)) {
    assert.ok(Array.isArray(actual), `${where} is an array`);
    const items = Array.isArray(actual) ? (actual as unknown[]) : [];
    assert.strictEqual(items.length, expected.length, `${where} length`);
    expected.forEach((item, index) =>
      assertMatches(assert, items[index], item, `${where}[${index}]`),
    );
  } else if (typeof expected === 'object' && expected !== null) {
    const record =
      typeof actual === 'object' && actual !== null ? (actual as Json) : {};
    assert.deepEqual(
      Object.keys(record).sort(),
      Object.keys(expected).sort(),
      `${where} keys`,
    );
    for (const [key, value] of Object.entries(expected)) {
      assertMatches(assert, record[key], value, `${where}.${key}`);
    }
  } else {
    assert.strictEqual(actual, expected, where);
  }
}

// `{"$ref": "lastCallId"}` in a message stands for the id of the last
// `callAgentFunction` the renderer sent.
function substituteLastCallId(value: unknown, lastCallId: string): unknown {
  if (Array.isArray(value)) {
    return value.map((item) => substituteLastCallId(item, lastCallId));
  }
  if (value && typeof value === 'object') {
    const record = value as Json;
    if (record['$ref'] === 'lastCallId' && Object.keys(record).length === 1) {
      return lastCallId;
    }
    return Object.fromEntries(
      Object.entries(record).map(([key, inner]) => [
        key,
        substituteLastCallId(inner, lastCallId),
      ]),
    );
  }
  return value;
}

/* A mounted surface */

class Mount {
  @tracked surface: SurfaceModel | undefined;
}

class Session {
  readonly session: A2uiSession;
  mount = new Mount();
  /** The surface the case created, kept after it is unmounted or deleted. */
  surface: SurfaceModel | undefined;
  actions: ExpectedAction[] = [];
  errors: RecordedError[] = [];
  outbound: Json[] = [];
  lastCallId = '';
  priorIdentities = new Map<string, HTMLElement>();
  priorNodes = new Map<string, ComponentNode>();

  constructor(
    readonly protocolVersion: string,
    testCase?: AdapterTestCase,
  ) {
    this.session = new A2uiSession({
      catalogs: buildCatalogs(protocolVersion, testCase),
      processorOptions: {
        validationConfig: validationConfigFor(testCase?.strictMode),
        outboundListener: (message) => {
          const record = structuredClone(message) as unknown as Json;
          this.outbound.push(record);
          const call = record['callAgentFunction'] as Json | undefined;
          if (typeof call?.['functionCallId'] === 'string') {
            this.lastCallId = call['functionCallId'];
          }
        },
      },
    });
    this.session.processor.model.onSurfaceDeleted.subscribe((id) => {
      if (this.surface?.id === id) this.mount.surface = undefined;
    });
  }

  /** Mounts the suite's surface once a message has created it. */
  async ensureMounted(container: Element, assert: QUnitAssert) {
    if (this.mount.surface) {
      return;
    }
    const surface =
      this.session.getSurface('adapter_surface') ??
      this.session.getSurface('a11y_surface') ??
      this.session.surfaces[0];
    assert.ok(surface, 'the messages create the surface');
    if (!surface) return;
    surface.onAction.subscribe((action) => {
      this.actions.push({
        name: action.name,
        surfaceId: action.surfaceId,
        sourceComponentId: action.sourceComponentId,
        context: action.context,
      });
      this.outbound.push(actionEnvelope(action, this.protocolVersion));
    });
    surface.onError.subscribe((error) => {
      this.errors.push({
        code: error.code,
        message: error.message,
        surfaceId: surface.id,
      });
      this.outbound.push(
        errorEnvelope(error, surface.id, this.protocolVersion),
      );
    });
    this.surface = surface;
    this.mount.surface = surface;
    await settle(container);
  }
}

async function renderSession(state: Session) {
  const { mount: surfaceHost } = state;
  await render(
    <template>
      {{#if surfaceHost.surface}}
        <A2uiSurface @surface={{surfaceHost.surface}} />
      {{/if}}
    </template>,
  );
}

// A step's input value as the text an input element takes.
function inputText(value: unknown, fallback = ''): string {
  if (typeof value === 'string') return value;
  if (typeof value === 'number' || typeof value === 'boolean') {
    return String(value);
  }
  return fallback;
}

function dispatch(target: Element, type: string) {
  target.dispatchEvent(new Event(type, { bubbles: true, composed: true }));
}

async function userInput(
  assert: QUnitAssert,
  container: Element,
  host: A2uiElement,
  step: AdapterStep,
) {
  const tag = host.localName;
  const at = `"${step.targetNode}"`;
  if (tag === 'a2ui-checkbox' || typeof step.inputValue === 'boolean') {
    const box = host.querySelector<HTMLInputElement>('input[type="checkbox"]');
    assert.ok(box, `${at} has a checkbox`);
    if (!box) return;
    box.checked = Boolean(step.inputValue);
    dispatch(box, 'change');
    return;
  }
  if (tag === 'a2ui-choicepicker' || Array.isArray(step.inputValue)) {
    const values = (
      Array.isArray(step.inputValue) ? step.inputValue : [step.inputValue]
    ).map(String);
    const options = Array.from(
      host.querySelectorAll<HTMLInputElement>('input.a2ui-option-input'),
    );
    assert.ok(options.length > 0, `${at} has options`);
    for (const option of options) {
      const check = values.includes(option.value);
      if (option.type === 'radio' ? check : option.checked !== check) {
        option.checked = check;
        dispatch(option, 'change');
      }
    }
    return;
  }
  if (tag === 'a2ui-tabs') {
    const index = Number(step.inputValue ?? 0);
    const tab = host.querySelectorAll<HTMLButtonElement>(
      'button.a2ui-tab-button',
    )[index];
    assert.ok(tab, `${at} has tab ${index}`);
    tab?.click();
    return;
  }
  if (tag === 'a2ui-slider') {
    const slider = host.querySelector<HTMLInputElement>('input[type="range"]');
    assert.ok(slider, `${at} has a range input`);
    if (!slider) return;
    slider.value = inputText(step.inputValue, '0');
    dispatch(slider, 'input');
    return;
  }
  if (tag === 'a2ui-datetimeinput') {
    const raw = inputText(step.inputValue);
    const [datePart, timePart] = raw.includes('T') ? raw.split('T') : [raw, ''];
    const date = host.querySelector<HTMLInputElement>('input[type="date"]');
    if (date && datePart) {
      date.value = datePart.slice(0, 10);
      dispatch(date, 'change');
      await settle(container);
    }
    const time = host.querySelector<HTMLInputElement>('input[type="time"]');
    if (time && timePart) {
      time.value = timePart.slice(0, 5);
      dispatch(time, 'change');
    }
    return;
  }
  const input = host.querySelector<HTMLInputElement>('input, textarea');
  assert.ok(input, `${at} has an input`);
  if (!input) return;
  input.value = inputText(step.inputValue);
  input.dispatchEvent(new Event('input', { bubbles: true }));
}

async function performStep(
  assert: QUnitAssert,
  container: Element,
  state: Session,
  step: AdapterStep,
) {
  if (step.op === 'process_messages') {
    if (state.mount.surface) {
      state.session.processMessages(step.messages ?? []);
      return;
    }
    // Mount as soon as the surface exists, so later messages in the step
    // reach a mounted view, as they do in @a2ui/lit's harness.
    for (const message of step.messages ?? []) {
      state.session.processMessages([message]);
      if (
        typeof message === 'object' &&
        message &&
        'createSurface' in message
      ) {
        await state.ensureMounted(container, assert);
      }
    }
    return;
  }
  if (step.op === 'unmount_surface') {
    state.mount.surface = undefined;
    return;
  }
  const host = step.targetNode
    ? findByComponentId(container, step.targetNode)
    : undefined;
  assert.ok(host, `"${step.targetNode}" is mounted`);
  if (!host) return;
  if (step.op === 'user_input') {
    await userInput(assert, container, host, step);
    return;
  }
  if (step.op === 'user_gesture') {
    const target = host.querySelector('button') ?? host;
    // A gesture can run openUrl; keep it from opening a window.
    const open = window.open.bind(window);
    window.open = () => null;
    try {
      target.click();
    } finally {
      window.open = open;
    }
    return;
  }
  if (step.op === 'programmatic_invoke') {
    const action = host.context?.componentModel.properties['action'];
    assert.ok(action && host.context, `"${step.targetNode}" has an action`);
    host.context?.dataContext.resolveAction(action, {
      userActivation: Boolean(step.userActivation),
    });
  }
}

function assertOutbound(
  assert: QUnitAssert,
  state: Session,
  step: AdapterStep,
) {
  const isV09 = /^v?0\.9/.test(state.protocolVersion);
  state.outbound.forEach((envelope, index) => {
    const parsed = isV09
      ? A2uiClientMessageSchema.safeParse(envelope)
      : RendererToAgentMessageSchema.safeParse(envelope);
    assert.ok(
      parsed.success,
      `outbound[${index}] is a valid envelope${
        parsed.success ? '' : `: ${JSON.stringify(parsed.error.issues)}`
      }`,
    );
  });
  if (step.expectOutbound !== undefined) {
    assert.strictEqual(
      state.outbound.length,
      step.expectOutbound.length,
      'outbound count',
    );
    step.expectOutbound.forEach((expected, index) =>
      assertMatches(
        assert,
        state.outbound[index],
        expected,
        `outbound[${index}]`,
      ),
    );
  }
}

function verifyStep(
  assert: QUnitAssert,
  container: Element,
  state: Session,
  step: AdapterStep,
) {
  if (step.expectViewTree) {
    assertViewTree(assert, container, rootNode(container), step.expectViewTree);
  }
  const surface = state.surface;
  if (step.expectDataModel) {
    assert.deepEqual(
      surface?.dataModel.get('/'),
      step.expectDataModel,
      'data model',
    );
  }
  for (const path of step.expectSameViewIdentity ?? []) {
    const before = state.priorIdentities.get(path);
    const after = resolveIdentity(container, path);
    assert.ok(before && after, `"${path}" has a view before and after`);
    assert.strictEqual(after, before, `"${path}" keeps its view`);
  }
  for (const path of step.expectNewViewIdentity ?? []) {
    const before = state.priorIdentities.get(path);
    const after = resolveIdentity(container, path);
    assert.ok(before && after, `"${path}" has a view before and after`);
    assert.notStrictEqual(after, before, `"${path}" gets a new view`);
  }
  for (const id of step.expectDisposedNodes ?? []) {
    const node = state.priorNodes.get(id);
    assert.ok(node, `"${id}" had a node`);
    assert.true(node?.disposed, `"${id}" is disposed`);
    assert.strictEqual(
      findByComponentId(container, id),
      undefined,
      `"${id}" is unmounted`,
    );
  }
  if (step.expectSurfaceRemoved) {
    assert.ok(surface, 'the case created a surface');
    if (surface) {
      assert.strictEqual(
        state.session.getSurface(surface.id),
        undefined,
        'the surface is gone',
      );
      const disposed = surface as unknown as {
        isDisposed?: boolean;
        disposed?: boolean;
      };
      assert.true(
        Boolean(disposed.isDisposed ?? disposed.disposed),
        'the surface is disposed',
      );
    }
    assert.strictEqual(
      allElements(container).filter((el) => el.node || el.context).length,
      0,
      'the view is unmounted',
    );
  }
  if (step.expectActions !== undefined) {
    assert.deepEqual(state.actions, step.expectActions, 'actions');
  }
  if (step.expectErrors !== undefined) {
    assert.strictEqual(
      state.errors.length,
      step.expectErrors.length,
      'error count',
    );
    step.expectErrors.forEach((expected, index) => {
      const actual = state.errors[index];
      if (!actual) return;
      if (expected.code !== undefined) {
        assert.strictEqual(actual.code, expected.code, 'error code');
      }
      if (expected.surfaceId !== undefined) {
        assert.strictEqual(
          actual.surfaceId,
          expected.surfaceId,
          'error surface',
        );
      }
      if (expected.message !== undefined) {
        assert.ok(
          actual.message.includes(expected.message),
          `error message has "${expected.message}"`,
        );
      }
    });
  }
  assertOutbound(assert, state, step);
  for (const [id, expected] of Object.entries(
    step.expectAccessibilityTree ?? {},
  )) {
    assertAccessibility(assert, container, id, expected);
  }
  if (step.expectThemeAbsent && surface) {
    assert.deepEqual(surface.theme ?? {}, {}, 'the surface has no theme');
    for (const el of allElements(container)) {
      const style = (el.getAttribute('style') ?? '').toLowerCase();
      assert.ok(
        el.style.getPropertyValue('--a2ui-color-primary') === '' &&
          !style.includes('#ff00aa') &&
          !style.includes('255, 0, 170'),
        'no theme color reaches the view',
      );
    }
  }
  if (step.expectActiveSubscriptions !== undefined && surface) {
    assert.strictEqual(
      countSubscriptions(surface),
      step.expectActiveSubscriptions,
      'active subscriptions',
    );
  }
}

/* The suites */

// A case matching a known gap runs as `test.todo`, which passes while the
// case fails and fails once it passes, so a fix can't go unnoticed.
function testFor(
  testCase: { name: string; description?: string },
  steps: Json[],
) {
  const gap = gapFor(testCase.name, steps);
  return gap
    ? test.todo.bind(null, `${testCase.name} (known gap: ${KNOWN_GAPS[gap]})`)
    : test.bind(null, `${testCase.name}: ${testCase.description ?? ''}`);
}

function accessibilitySteps(testCase: AccessibilityTestCase) {
  return (
    testCase.steps ?? [
      {
        messages: testCase.messages ?? [],
        assertions: testCase.assertions ?? {},
      },
    ]
  );
}

function adapterModule(suite: string, cases: unknown[]) {
  module(suite, function () {
    for (const testCase of cases as AdapterTestCase[]) {
      testFor(
        testCase,
        testCase.steps as unknown as Json[],
      )(async function (assert) {
        const state = new Session(testCase.protocolVersion ?? '1.0', testCase);
        await renderSession(state);
        const container = getRootElement();
        try {
          for (const original of testCase.steps) {
            const step = original.messages
              ? {
                  ...original,
                  messages: substituteLastCallId(
                    original.messages,
                    state.lastCallId,
                  ) as unknown[],
                }
              : original;
            state.actions = [];
            state.errors = [];
            state.outbound = [];
            state.priorIdentities = snapshotIdentities(container);
            state.priorNodes = snapshotNodes(container);
            await performStep(assert, container, state, step);
            await settle(container);
            verifyStep(assert, container, state, step);
          }
        } finally {
          state.session.dispose();
        }
      });
    }
  });
}

module(
  `Conformance | A2UI framework adapter (${source.repo}@${source.commit})`,
  function (hooks) {
    setupRenderingTest(hooks);

    module('core/accessibility.yaml', function () {
      for (const testCase of accessibilityCases as AccessibilityTestCase[]) {
        const steps = accessibilitySteps(testCase);
        testFor(
          testCase,
          steps as unknown as Json[],
        )(async function (assert) {
          const state = new Session('1.0');
          await renderSession(state);
          const container = getRootElement();
          try {
            for (const step of steps) {
              state.session.processMessages(step.messages);
              await state.ensureMounted(container, assert);
              await settle(container);
              for (const [id, expected] of Object.entries(
                step.assertions.accessibilityTree ?? {},
              )) {
                assertAccessibility(assert, container, id, expected);
              }
              if (step.assertions.axeCore) {
                assertAxeRules(assert, container, step.assertions.axeCore);
              }
            }
          } finally {
            state.session.dispose();
          }
        });
      }
    });

    adapterModule('core/adapter_conformance.yaml', adapterCases);
    adapterModule('adapter/adapter_conformance_v0_9.yaml', adapterV09Cases);

    test('every known gap matches a case in the suites', function (assert) {
      const matched = new Set<string>();
      for (const testCase of accessibilityCases as AccessibilityTestCase[]) {
        const gap = gapFor(
          testCase.name,
          accessibilitySteps(testCase) as unknown as Json[],
        );
        if (gap) matched.add(gap);
      }
      for (const testCase of [
        ...adapterCases,
        ...adapterV09Cases,
      ] as AdapterTestCase[]) {
        const gap = gapFor(testCase.name, testCase.steps as unknown as Json[]);
        if (gap) matched.add(gap);
      }
      for (const key of Object.keys(KNOWN_GAPS)) {
        assert.ok(matched.has(key), `"${key}" matches a case`);
      }
      assert.ok(adapterCases.length > 0, 'the suites have cases');
    });
  },
);
