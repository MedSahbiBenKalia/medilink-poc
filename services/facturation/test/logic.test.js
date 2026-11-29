const test = require('node:test');
const assert = require('node:assert');
const { calculerFacture, validerActes } = require('../src/logic');

const tarifs = new Map([['CONS', 50], ['RADIO', 120], ['NUIT', 200], ['CHIR-A', 800], ['CHIR-B', 3500]]);
const regles = { seuilControle: 3000, tauxOrganisme: 0.8 };

test('IPG-0001 nominal : 1200 / 960 / 240, pas de controle', () => {
  const r = calculerFacture([{ codeActe: 'CHIR-A', quantite: 1 }, { codeActe: 'NUIT', quantite: 2 }], tarifs, regles);
  assert.strictEqual(r.montantTotal, 1200);
  assert.strictEqual(r.partOrganisme, 960);
  assert.strictEqual(r.partPatient, 240);
  assert.strictEqual(r.aControler, false);
  assert.strictEqual(r.anomalie, null);
  assert.deepStrictEqual(r.lignes.map((l) => l.montant), [800, 400]);
});

test('IPG-0003 : 4500 DT -> a controler', () => {
  const r = calculerFacture([{ codeActe: 'CHIR-B', quantite: 1 }, { codeActe: 'NUIT', quantite: 5 }], tarifs, regles);
  assert.strictEqual(r.montantTotal, 4500);
  assert.strictEqual(r.aControler, true);
  assert.match(r.anomalie, /3000/);
});

test('exactement 3000 DT : pas de controle (seuil strict)', () => {
  const r = calculerFacture([{ codeActe: 'CHIR-A', quantite: 3 }, { codeActe: 'NUIT', quantite: 3 }], tarifs, regles);
  assert.strictEqual(r.montantTotal, 3000);
  assert.strictEqual(r.aControler, false);
});

test('code inconnu -> a controler avec anomalie, facture quand meme calculee', () => {
  const r = calculerFacture([{ codeActe: 'XXX', quantite: 1 }, { codeActe: 'CONS', quantite: 1 }], tarifs, regles);
  assert.strictEqual(r.aControler, true);
  assert.match(r.anomalie, /XXX/);
  assert.strictEqual(r.montantTotal, 50);
});

test('les deux parts font toujours le total (pas de derive d arrondi)', () => {
  const t = new Map([['A', 0.333]]);
  const r = calculerFacture([{ codeActe: 'A', quantite: 7 }], t, regles);
  assert.strictEqual(Math.round((r.partOrganisme + r.partPatient) * 1000), Math.round(r.montantTotal * 1000));
});

test('le prix du client est ignore si le code est connu', () => {
  const r = calculerFacture([{ codeActe: 'NUIT', quantite: 1, prixUnitaire: 1 }], tarifs, regles);
  assert.strictEqual(r.montantTotal, 200);
});

test('validerActes', () => {
  assert.ok(validerActes([]));
  assert.ok(validerActes([{ codeActe: 'NUIT', quantite: 0 }]));
  assert.strictEqual(validerActes([{ codeActe: 'NUIT', quantite: 2 }]), null);
});
