import { module, test } from 'qunit';
import { setupRenderingTest } from 'test-app/tests/helpers';
import { render, click, fillIn, waitUntil, settled } from '@ember/test-helpers';
import { A2uiSession, A2uiSurfaces, type ActionEnvelope } from 'ember-a2ui';
import { scaffoldSimpleLoginForm } from '../fixtures/scaffold-simple-login-form';

module('Automation | supported protocols', function (hooks) {
  setupRenderingTest(hooks);

  for (const version of ['v0.9', 'v0.9.1', '1.0']) {
    test(`${version} rendering, binding, action and deletion`, async function (assert) {
      const actions: ActionEnvelope[] = [];
      const session = new A2uiSession({
        onAction: (_action, envelope) => {
          actions.push(envelope);
        },
      });
      try {
        await render(
          <template><A2uiSurfaces @session={{session}} /></template>,
        );
        const messages = JSON.stringify(scaffoldSimpleLoginForm)
          .replaceAll('"version":"1.0"', `"version":"${version}"`)
          .replaceAll(
            'specification/v1_0/',
            version === '1.0' ? 'specification/v1_0/' : 'specification/v0_9/',
          );
        session.processMessages(
          version === '1.0'
            ? messages
            : messages.replaceAll('"@path"', '"path"'),
        );
        await settled();
        await waitUntil(() =>
          document.querySelector('a2ui-basic-textfield input'),
        );
        assert.strictEqual(session.surfaces.length, 1);
        const surface = session.getSurface('gallery-simple-login-form');
        assert.strictEqual(surface?.protocolVersion, version);
        assert.dom('.a2ui-surface').includesText('Login');
        await fillIn('a2ui-basic-textfield input', 'alice');
        await waitUntil(
          () =>
            surface?.dataModel.get<{ username?: string }>('/').username ===
            'alice',
        );
        assert.strictEqual(
          surface?.dataModel.get<{ username?: string }>('/').username,
          'alice',
        );
        await click('a2ui-basic-button button');
        await waitUntil(() => actions.length > 0);
        assert.strictEqual(actions.length, 1);
        assert.strictEqual(
          actions[0]?.version,
          version === '1.0' ? '1.0' : 'v0.9',
        );
        assert.propContains(actions[0]?.action, {
          name: 'login_submitted',
          context: { user: 'alice' },
        });
        assert.false('catalogId' in (actions[0]?.action ?? {}));
        session.processMessages({
          version,
          deleteSurface: { surfaceId: 'gallery-simple-login-form' },
        });
        assert.strictEqual(session.surfaces.length, 0);
      } finally {
        session.dispose();
      }
    });
  }
});
