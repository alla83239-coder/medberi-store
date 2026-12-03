const fs = require('node:fs');
const vm = require('node:vm');
const test = require('node:test');
const assert = require('node:assert/strict');

const context = {
  window: { medberiSupabase: null, addEventListener() {} },
  document: {
    body: { dataset: { page: '' } },
    addEventListener() {},
    querySelectorAll() { return []; }
  },
  localStorage: { getItem() { return null; }, setItem() {} },
  URLSearchParams,
  Intl,
  Date,
  Math,
  Number,
  String,
  Object,
  Array,
  JSON,
  console
};
vm.createContext(context);
vm.runInContext(fs.readFileSync('MedBeri/app.js', 'utf8'), context);
const api = vm.runInContext('({ baseWeight, packPrice, cleanCatalog, checkoutPricing, PRODUCTS, cart })', context);

test('baseWeight parses kilograms, grams and decimal comma', () => {
  assert.equal(api.baseWeight({ weight: '1 кг' }), 1000);
  assert.equal(api.baseWeight({ weight: '500 г' }), 500);
  assert.equal(api.baseWeight({ weight: '0,5 кг' }), 500);
  assert.equal(api.baseWeight({ weight: 'уточняется' }), 0);
});

test('packPrice scales from the actual base pack price', () => {
  assert.equal(api.packPrice({ price: 900, weight: '1 кг' }, 500), 450);
  assert.equal(api.packPrice({ price: 520, weight: '250 г' }, 500), 1040);
  assert.equal(api.packPrice({ price: 500, weight: 'уточняется' }, 500), 500);
});

test('catalog hides duplicate donnik entry but keeps canonical product', () => {
  const cleaned = api.cleanCatalog([
    { id: 'honey-sweet-clover', name: 'Мёд донниковый', cat: 'Мёд' },
    { id: 'vk-honey-donnik', name: 'Мёд донниковый', cat: 'Мёд' }
  ]);
  assert.deepEqual(Array.from(cleaned, p => p.id), ['honey-sweet-clover']);
});

test('gift discount applies to first three gift sets only', () => {
  api.PRODUCTS.push({ id: 'gift-cozy', price: 1000 });
  api.cart['gift-cozy'] = 4;
  const pricing = api.checkoutPricing(4000, 'Самовывоз');
  assert.equal(pricing.giftDiscount, 1050);
  assert.equal(pricing.extraDiscount, 200);
  assert.equal(pricing.total, 2750);
});
