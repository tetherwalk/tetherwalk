// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { sendOuts, namesTwo } from '../harness/lib/sendout.mjs';

// invented lines in the shape of each language; only the nickname and the word for "and" matter
const CASES = {
  en: ['TRAINER sent/out RATTATA!', 'TRAINER sent/out RATTATA and !'],
  es: ['RATTATA es la/opci~n de JOVEN!', 'RATTATA y / son la opci~n!'],
  fr: ['RATTATA est/envoy~ par GAMIN!', 'RATTATA et / sont envoy~s!'],
  de: ['RATTATA wird/in den Kampf geschickt!', 'RATTATA und / werden geschickt!'],
  it: ['TEENAGER manda/in campo RATTATA!', 'RATTATA e / mandati in campo!'],
};

test('the send-out of one and of two is told apart in every language, not only in English', () => {
  for (const [lang, [one, two]] of Object.entries(CASES)) {
    const found = sendOuts(['Go! TORCHIC!', one], 'RATTATA');
    assert.deepEqual(found, [one], lang);
    assert.equal(namesTwo(one, lang), false, `${lang} one`);
    assert.equal(namesTwo(two, lang), true, `${lang} two`);
  }
});

test('no nickname, no line; an unknown language is an error', () => {
  assert.deepEqual(sendOuts(['x'], ''), []);
  assert.throws(() => namesTwo('x', 'xx'));
});
