const fs = require('node:fs');
const vm = require('node:vm');
const test = require('node:test');
const assert = require('node:assert/strict');

function loadStorefront() {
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
  return vm.runInContext(
    '({ baseWeight, packPrice, cleanCatalog, checkoutPricing, cartKey, parseCartKey, cartRows, PRODUCTS, cart, isHoneyProduct, hasKnownHoneyWeight, normalizeFavorites })',
    context
  );
}

test('baseWeight parses kilograms, grams and decimal comma safely', () => {
  const api = loadStorefront();
  assert.equal(api.baseWeight({ weight: '1 кг' }), 1000);
  assert.equal(api.baseWeight({ weight: '500 г' }), 500);
  assert.equal(api.baseWeight({ weight: '0,5 кг' }), 500);
  assert.equal(api.baseWeight({ weight: '1.25 кг' }), 1250);
  assert.equal(api.baseWeight({ cat: 'Мёд', weight: 'уточняется' }), 1000);
  assert.equal(api.baseWeight({ cat: 'Мёд', weight: '' }), 1000);
});

test('packPrice scales from the actual base pack price and rounds to kopecks', () => {
  const api = loadStorefront();
  assert.equal(api.packPrice({ price: 900, weight: '1 кг' }, 500), 450);
  assert.equal(api.packPrice({ price: 520, weight: '250 г' }, 500), 1040);
  assert.equal(api.packPrice({ price: 333, weight: '500 г' }, 300), 199.8);
  assert.equal(api.packPrice({ price: 500, cat: 'Мёд', weight: 'уточняется' }, 500), 250);
});

test('catalog removes duplicate and excluded categories without dropping canonical honey', () => {
  const api = loadStorefront();
  const cleaned = api.cleanCatalog([
    { id: 'honey-sweet-clover', name: 'Мёд донниковый', cat: 'Мёд' },
    { id: 'vk-honey-donnik', name: 'Мёд донниковый', cat: 'Мёд' },
    { id: 'bee-bread', name: 'Перга', cat: 'Пыльца и перга' },
    { id: 'cream-honey-classic', name: 'Крем-мёд классический', cat: 'Крем-мёд', price: 999, weight: '1 кг' },
    { id: 'cream-mix', name: 'Крем-мёд в ассортименте', cat: 'Крем-мёд' }
  ]);
  assert.deepEqual(Array.from(cleaned, p => p.id), ['honey-sweet-clover', 'cream-honey-classic']);
  assert.equal(cleaned[1].price, 75);
  assert.equal(cleaned[1].weight, '100 г');
});

test('cart keys keep different honey pack sizes as separate positions', () => {
  const api = loadStorefront();
  assert.equal(api.cartKey('honey-buckwheat', 250), 'honey-buckwheat::250');
  assert.deepEqual(
    JSON.parse(JSON.stringify(api.parseCartKey('honey-buckwheat::750'))),
    { id: 'honey-buckwheat', weight: 750 }
  );
  assert.deepEqual(
    JSON.parse(JSON.stringify(api.parseCartKey('gift-cozy'))),
    { id: 'gift-cozy', weight: 0 }
  );
});

test('cart rows preserve honey weight and cap displayed quantity at 99', () => {
  const api = loadStorefront();
  api.PRODUCTS.push({ id: 'test-honey', name: 'Тестовый мёд', cat: 'Мёд', price: 500, weight: '500 г' });
  api.PRODUCTS.push({ id: 'test-gift', name: 'Подарок', cat: 'Подарки', price: 1000, weight: '1 шт.' });
  api.cart['test-honey::250'] = 2;
  api.cart['test-honey::500'] = 120;
  api.cart['test-gift'] = 1;
  const rows = api.cartRows();
  assert.equal(rows.find(row => row.key === 'test-honey::250').weight, 250);
  assert.equal(rows.find(row => row.key === 'test-honey::250').n, 2);
  assert.equal(rows.find(row => row.key === 'test-honey::500').n, 99);
  assert.equal(rows.find(row => row.key === 'test-gift').weight, 0);
});

test('all honey uses the same pack-size selector, including products with unspecified base weight', () => {
  const api = loadStorefront();
  const known = { id: 'known', cat: 'Мёд', weight: '500 г' };
  const unknown = { id: 'unknown', cat: 'Мёд', weight: 'уточняется' };
  assert.equal(api.isHoneyProduct(known), true);
  assert.equal(api.hasKnownHoneyWeight(known), true);
  assert.equal(api.hasKnownHoneyWeight(unknown), true);
  assert.equal(api.baseWeight(unknown), 1000);
  assert.equal(api.isHoneyProduct({ id: 'gift', cat: 'Подарки', weight: '1 шт.' }), false);
  assert.equal(api.hasKnownHoneyWeight({ id: 'gift', cat: 'Подарки' }), false);
});

test('gift discount applies to no more than the first three gift sets', () => {
  const api = loadStorefront();
  api.PRODUCTS.push({ id: 'gift-cozy', price: 1000 });
  api.cart['gift-cozy'] = 4;
  const pricing = api.checkoutPricing(4000, 'Самовывоз');
  assert.equal(pricing.giftDiscount, 1050);
  assert.equal(pricing.extraDiscount, 200);
  assert.equal(pricing.total, 2750);
});

test('checkout percentage discounts start at 1,500 rubles and differ by fulfillment', () => {
  const api = loadStorefront();
  assert.equal(api.checkoutPricing(1499, 'Самовывоз').extraDiscount, 0);
  assert.equal(api.checkoutPricing(1500, 'Самовывоз').extraDiscount, 75);
  assert.equal(api.checkoutPricing(1500, 'Доставка').extraDiscount, 150);
  assert.equal(api.checkoutPricing(1499, 'Доставка').extraDiscount, 0);
});

test('delivery fee decreases to zero at 2,000 rubles', () => {
  const api = loadStorefront();
  assert.equal(api.checkoutPricing(0, 'Доставка').deliveryFee, 150);
  assert.equal(api.checkoutPricing(1000, 'Доставка').deliveryFee, 75);
  assert.equal(api.checkoutPricing(1999, 'Доставка').deliveryFee, 0.07);
  assert.equal(api.checkoutPricing(2000, 'Доставка').deliveryFee, 0);
  assert.equal(api.checkoutPricing(1000, 'Самовывоз').deliveryFee, 0);
});


test('favorites remove unknown IDs and duplicates without counting phantom entries', () => {
  const api = loadStorefront();
  const result = api.normalizeFavorites(['honey-sunflower', 'deleted-product', 'honey-sunflower', '', null, 'honey-buckwheat']);
  assert.deepEqual(Array.from(result), ['honey-sunflower', 'honey-buckwheat']);
});
