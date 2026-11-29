const test = require('node:test');
const assert = require('node:assert');
const { calculerMontant, transitionValide } = require('../src/logic');

test('PARA500 : 500 x 2.000 = 1000.000', () => {
  assert.strictEqual(calculerMontant(500, 2), 1000);
});

test('montant sans derive flottante', () => {
  assert.strictEqual(calculerMontant(3, 0.1), 0.3);
});

test('le statut ne recule pas', () => {
  assert.ok(transitionValide('PROPOSEE', 'VALIDEE'));
  assert.ok(transitionValide('VALIDEE', 'ENVOYEE'));
  assert.ok(transitionValide('LIVREE', 'LIVREE'));
  assert.ok(!transitionValide('ENVOYEE', 'VALIDEE'));
  assert.ok(!transitionValide('PAYEE', 'PROPOSEE'));
});
