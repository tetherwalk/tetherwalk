// SPDX-License-Identifier: GPL-3.0-or-later

// The opponents' send-out line of a lone trainer, told apart in any language: it is the battle text that carries the nickname
// of the Pokémon that is there, and it names a second one when it joins two with the language's "and" (sent out A and B).
const AND = { en: /\band\b/, es: /\by\b/, fr: /\bet\b/, de: /\bund\b/, it: /\be\b/ };

/** The texts (decoded, lines split by "/") that name `nick`, decoded the same way. */
export const sendOuts = (texts, nick) => (nick ? texts.filter((x) => x.replace(/\//g, ' ').includes(nick)) : []);

/** Whether a send-out line in the language of the ROM joins two names. */
export function namesTwo(text, lang) {
  const and = AND[lang];
  if (!and) throw new Error(`sendout: no "and" for language ${lang}`);
  return and.test(text.replace(/\//g, ' '));
}
