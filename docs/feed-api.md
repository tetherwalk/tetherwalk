# Feed API v1

API version: v1 (stable). Minor revisions add keys only; the current one is v1.1. The room relay's wire protocol is a separate contract: `docs/protocol.md`.

The portal's OBS server is a read-only JSON feed on loopback. Plugins (such as the Pokelink plugin) poll it instead of living inside the
portal. This page lists what a plugin may read. **Nothing else is promised.**

## Rules of v1

- **Additive only.** A key listed here is never removed and never changes its JSON type inside v1. New keys may appear, so a reader ignores keys it does not know. Anything that removes or retypes a key is v2 and bumps `v`.
- **Pinned by a test.** `portal/feed-api-v1.json` holds every path and type below. `check_obs.gd` (row `feed_api_v1_every_pinned_key_keeps_its_type`, run by `node portal/check.mjs ui` inside `./check.sh`) builds a full feed and fails when a pinned key is gone or has another type. `portal/feed-api.test.mjs` fails when a pinned key or route is not documented here.
- **Absent versus empty.** Keys marked *optional* exist only in the stated case. Every other key is always present once `live` is true. With no game (`live: false`) only the top-level keys are promised: `v`, `live`, `challenge`, `me`, `partner`, `links`, `graveyard`, `deaths`, `room`, `labels`, `icons`, `tints`, `art`, `guide`, `pixel` (`me`, `partner`, `guide` and `pixel` are then `{}`, the lists `[]`).
- **Privacy is applied in the portal.** The room code and the players' names are in the feed only when the streamer turned them on. A plugin never has to hide them.
- **Types** are JSON types: `string`, `number` (unsigned 32 bit values such as `pid` fit exactly), `boolean`, `array`, `object`.

## Transport

- Server: `127.0.0.1:<OBS port>` (the streamer can change the port). Loopback only, GET and HEAD only, `Cache-Control: no-store` on every answer.
- The request's `Host` header must be `127.0.0.1:<port>` or `localhost:<port>`. Any other host is refused (DNS-rebinding guard).
- The server runs only while the streamer has the OBS view switched on. A plugin treats a refused connection as "portal not serving".
- Poll at most 4 times a second (the portal's own push rate). The document is rebuilt on every request.

## Routes

| Route | Answer | Notes |
|---|---|---|
| `GET /api/state` | `200 application/json; charset=utf-8`: the whole feed, keys below | The Feed API. |
| `GET /api/party` | `200 application/json; charset=utf-8`: the same keys cut to what one view draws, plus `v` | Other views exist (`all`, `scene`, `links`, `graveyard`, `progress`, `guide`). Plugins should use `/api/state`. |
| `GET /icon/12.png` | `200 image/png`, 32x32 party icon from the player's own ROM | Route `/icon/<species>.png`, only species listed in `icons`; `404` otherwise. With the Pokélink switch on and `Origin: https://assets.pokelink.xyz`, the response also carries `Access-Control-Allow-Origin` for that origin (themes draw the icon on a canvas); no other origin gets it. |
| `GET /art/logo.png` | `200 image/png`, a picture of the streamer | Route `/art/<name>.png`, only names listed in `art`. |
| `GET /badges.png` | `200 image/png`, the 8-badge sheet | `404` until the game sent it. |
| `GET /badge/1.png` | `200 image/png`, one badge | Route `/badge/<1-8>.png`. |
| `GET /leader/1.png` | `200 image/png`, a Gym Leader picture | Route `/leader/<n>.png`, only `n` listed in `pixel.leaders[].n`. |
| `GET /font/ink.png`, `GET /font/shadow.png` | `200 image/png`, the ROM font atlas | For the portal's own pages. |

ROM-derived pictures exist only in memory while a game runs and are forgotten when it is left. The contract test pins each route's status and content type with a sample request.

## Keys of `GET /api/state`

Paths: a dot steps into an object, `[]` into the elements of an array (`me.party[].level` is the level of each party member). *(optional)* marks a key present only in the case given. Maps whose keys are data (`labels`, `tints`, `pixel.glyphs`) are pinned as objects only. `partner` carries the same keys as `me`.


### `v`

| Path | Type | Meaning |
|---|---|---|
| `v` | number | Feed format version. Always `1` in Feed API v1. |


### `live`

| Path | Type | Meaning |
|---|---|---|
| `live` | boolean | `true` once the game has sent a snapshot of this player; `false` while no game runs (then `me`, `partner` are `{}` and the lists are empty). |


### `challenge`

| Path | Type | Meaning |
|---|---|---|
| `challenge` | object | The challenge rules in force. |
| `challenge.permadeath` | boolean | Permadeath is on. |
| `challenge.soul_link` | boolean | Soul Link is on. |


### `me`

| Path | Type | Meaning |
|---|---|---|
| `me` | object | This player (the streamer). `{}` until `live`. |
| `me.area` | string | Current area name (may be empty). |
| `me.badge_mask` | number | Bit mask of the 8 badges (bit 0 = first badge). |
| `me.badges` | number | Number of badges. |
| `me.deaths` | number | Deaths of this player. |
| `me.label` | string | Display name: "You"/"Partner" in the portal's language unless the streamer turned names on (privacy). |
| `me.lives` | number | Lives left. Present only when the lives rule is on. *(optional)* |
| `me.lives_max` | number | Lives at the start. Present only when the lives rule is on. *(optional)* |
| `me.minutes` | number | Play time in minutes. |
| `me.party` | array | The party, in slot order (0-6 entries). |
| `me.party[]` | object | One Pokemon. |
| `me.party[].egg` | boolean | It is an egg. |
| `me.party[].gender` | string | `"male"`, `"female"`, `"genderless"` or `""` (unknown). |
| `me.party[].held_item` | number | Held item id of the game (`0` none or unknown). |
| `me.party[].item_name` | string | v1.1. Name of the held item, read from the ROM (title case, in the ROM's language); `""` for none or when the ROM cannot say. |
| `me.party[].hp` | number | Current HP. |
| `me.party[].level` | number | Level. |
| `me.party[].max` | number | Maximum HP. |
| `me.party[].name` | string | Species name (may be empty). |
| `me.party[].nature` | string | v1.1. Nature name read from the ROM, in its language; `""` for an egg or when unknown. |
| `me.party[].nature_id` | number | v1.1. Nature id of the game (personality value % 25, `0` Hardy ... `24` Quirky); `-1` when unknown. |
| `me.party[].nick` | string | Nickname, `""` when none. |
| `me.party[].pid` | number | Personality value (unsigned 32 bit; `0` if the game did not send it). |
| `me.party[].shiny` | boolean | Shiny. |
| `me.party[].species` | number | National Dex number (0 unknown). |
| `me.party[].status` | array | Conditions, any of `"slp"`, `"psn"`, `"brn"`, `"frz"`, `"par"`, `"tox"`; `[]` when healthy. |
| `me.party[].status[]` | string | One condition name. |
| `me.party[].type_ids` | array | v1.1. The Pokemon's type ids (1 or 2; the game's own ids: `0` Normal ... `17` Dark, `9` is never sent); `[]` when unknown. |
| `me.party[].type_ids[]` | number | One type id. |
| `me.party[].types` | array | v1.1. The same types by name, read from the ROM (its language, title case), in the order of `type_ids`. |
| `me.party[].types[]` | string | One type name. |


### `partner`

| Path | Type | Meaning |
|---|---|---|
| `partner` | object | The partner. `{}` when there is no partner snapshot. |
| `partner.area` | string | Current area name (may be empty). |
| `partner.badge_mask` | number | Bit mask of the 8 badges (bit 0 = first badge). |
| `partner.badges` | number | Number of badges. |
| `partner.deaths` | number | Deaths of this player. |
| `partner.label` | string | Display name: "You"/"Partner" in the portal's language unless the streamer turned names on (privacy). |
| `partner.minutes` | number | Play time in minutes. |
| `partner.party` | array | The party, in slot order (0-6 entries). |
| `partner.party[]` | object | One Pokemon. |
| `partner.party[].egg` | boolean | It is an egg. |
| `partner.party[].gender` | string | `"male"`, `"female"`, `"genderless"` or `""` (unknown). |
| `partner.party[].held_item` | number | Held item id of the game (`0` none or unknown). |
| `partner.party[].item_name` | string | v1.1. Name of the held item, read from the ROM (title case, in the ROM's language); `""` for none or when the ROM cannot say. |
| `partner.party[].hp` | number | Current HP. |
| `partner.party[].level` | number | Level. |
| `partner.party[].max` | number | Maximum HP. |
| `partner.party[].name` | string | Species name (may be empty). |
| `partner.party[].nature` | string | v1.1. Nature name read from the ROM, in its language; `""` for an egg or when unknown. |
| `partner.party[].nature_id` | number | v1.1. Nature id of the game (personality value % 25, `0` Hardy ... `24` Quirky); `-1` when unknown. |
| `partner.party[].nick` | string | Nickname, `""` when none. |
| `partner.party[].pid` | number | Personality value (unsigned 32 bit; `0` if the game did not send it). |
| `partner.party[].shiny` | boolean | Shiny. |
| `partner.party[].species` | number | National Dex number (0 unknown). |
| `partner.party[].status` | array | Conditions, any of `"slp"`, `"psn"`, `"brn"`, `"frz"`, `"par"`, `"tox"`; `[]` when healthy. |
| `partner.party[].type_ids` | array | v1.1. The Pokemon's type ids (1 or 2; the game's own ids: `0` Normal ... `17` Dark, `9` is never sent); `[]` when unknown. |
| `partner.party[].type_ids[]` | number | One type id. |
| `partner.party[].types` | array | v1.1. The same types by name, read from the ROM (its language, title case), in the order of `type_ids`. |
| `partner.party[].types[]` | string | One type name. |


### `links`

| Path | Type | Meaning |
|---|---|---|
| `links` | array | Soul Link pairs by area, in the order areas were first seen. Empty until `live`. |
| `links[]` | object | One area. |
| `links[].area` | string | Area name (may be empty). |
| `links[].me` | object | This player's first Pokemon from the area, `{}` when none. |
| `links[].me.fallen` | boolean | The Pokemon has died. |
| `links[].me.level` | number | Level. |
| `links[].me.name` | string | Species name. |
| `links[].me.species` | number | National Dex number. |
| `links[].partner` | object | The partner's half, `{}` when none. |
| `links[].partner.fallen` | boolean | The Pokemon has died. |
| `links[].partner.level` | number | Level. |
| `links[].partner.name` | string | Species name. |
| `links[].partner.species` | number | National Dex number. |


### `graveyard`

| Path | Type | Meaning |
|---|---|---|
| `graveyard` | array | Every fallen Pokemon of both players (this player's first). |
| `graveyard[]` | object | One grave. |
| `graveyard[].area` | string | Area name where it fell (may be empty). |
| `graveyard[].gender` | string | `"male"`, `"female"`, `"genderless"` or `""` (unknown). |
| `graveyard[].held_item` | number | Held item id of the game (`0` none or unknown). |
| `graveyard[].level` | number | Level when it fell. |
| `graveyard[].name` | string | Species name. |
| `graveyard[].nick` | string | Nickname, `""` when none. |
| `graveyard[].pid` | number | Personality value (unsigned 32 bit; `0` when the game did not send it). |
| `graveyard[].side` | string | `"me"` or `"partner"`. |
| `graveyard[].species` | number | National Dex number. |


### `deaths`

| Path | Type | Meaning |
|---|---|---|
| `deaths` | object | Death counters. |
| `deaths.me` | number | Deaths of this player. |
| `deaths.partner` | number | Deaths of the partner. |
| `deaths.total` | number | Sum of both. |


### `room`

| Path | Type | Meaning |
|---|---|---|
| `room` | string | Room code. `""` unless the streamer turned on "show room" (privacy). |


### `labels`

| Path | Type | Meaning |
|---|---|---|
| `labels` | object | Object of display strings keyed by label id, in the portal's language. Keys may be added; do not rely on a fixed key set. |


### `icons`

| Path | Type | Meaning |
|---|---|---|
| `icons` | array | Species numbers whose 32x32 icon `/icon/<n>.png` the portal holds (read from the player's own ROM). Empty until the game sent them. |
| `icons[]` | number | A National Dex number. |


### `tints`

| Path | Type | Meaning |
|---|---|---|
| `tints` | object | Object `{"<species>": "#rrggbb"}`: the slot colour of each icon. Keys are data. |


### `art`

| Path | Type | Meaning |
|---|---|---|
| `art` | array | Names of the streamer's own pictures available as `/art/<name>.png`. |
| `art[]` | string | A picture name. |


### `guide`

| Path | Type | Meaning |
|---|---|---|
| `guide` | object | The route guide of the area the player stands in, only what the player revealed. `{}` when the game sent no guide. |
| `guide.area` | string | Area name. |
| `guide.gifts` | array | Revealed gifts. |
| `guide.gifts[]` | object | One gift. |
| `guide.gifts[].got` | boolean | Present only for gifts the game tracks: already received. *(optional)* |
| `guide.gifts[].may` | boolean | A Pokemon gift that may be given. |
| `guide.gifts[].name` | string | Gift name. |
| `guide.gifts[].qty` | number | Item gifts only: quantity. *(optional)* |
| `guide.gifts_got` | number | Gifts already received. |
| `guide.gifts_n` | number | Gifts in the area. |
| `guide.items` | array | Revealed items. |
| `guide.items[]` | object | One item. |
| `guide.items[].got` | boolean | Picked up. |
| `guide.items[].hidden` | boolean | It is a hidden item. |
| `guide.items[].name` | string | Item name. |
| `guide.items[].qty` | number | Quantity. |
| `guide.items_got` | number | Items already picked up. |
| `guide.items_n` | number | Items in the area. |
| `guide.shops` | array | Revealed shop items. |
| `guide.shops[]` | object | One item. |
| `guide.shops[].bp` | boolean | Present only for what a Battle Frontier points counter sells: the price is in Battle Points, not money. *(optional)* |
| `guide.shops[].name` | string | Item or decoration name (Emerald decoration shops are listed here too). |
| `guide.shops[].price` | number | Price. |
| `guide.shops_n` | number | Shop items in the area. |
| `guide.spent` | boolean | Present only if the game reports it: the area's one-off items are spent. *(optional)* |
| `guide.wild` | array | Wild encounter tables by method. |
| `guide.wild[]` | object | One method. |
| `guide.wild[].label` | string | Method label (grass, surf...). |
| `guide.wild[].mons` | array | Revealed species only. |
| `guide.wild[].mons[]` | object | One species. |
| `guide.wild[].mons[].lv` | string | Level text, e.g. `"Lv. 2-4"`. |
| `guide.wild[].mons[].name` | string | Species name. |
| `guide.wild[].mons[].p` | number | Encounter chance in percent. |
| `guide.wild[].mons[].s` | number | National Dex number. |
| `guide.wild[].n` | number | Species in the table. |


### `pixel`

| Path | Type | Meaning |
|---|---|---|
| `pixel` | object | What the ROM-font pages need; `{}` until the game sent it. Plugins normally ignore it. |
| `pixel.badges` | number | Badge set index. |
| `pixel.cell` | number | Cell size of the atlas. |
| `pixel.cols` | number | Columns of the font atlas. |
| `pixel.glyphs` | object | Object `{"<char>": [index, width]}`. Keys are data. |
| `pixel.leaders` | array | Gym Leader pictures held. |
| `pixel.leaders[]` | object | One leader. |
| `pixel.leaders[].n` | number | Leader number 1-8 (`/leader/<n>.png`). |
| `pixel.leaders[].name` | string | Leader name. |
| `pixel.v` | number | Version counter of the asset set. |


### `achievement`

| Path | Type | Meaning |
|---|---|---|
| `achievement` | object | Newest achievement unlock. Present only when the streamer turned on "show my last achievement" and there is one. *(optional)* |
| `achievement.assisted` | boolean | Unlocked with assistance (cheat or free mode). *(optional)* |
| `achievement.id` | string | Achievement id. *(optional)* |
| `achievement.t` | number | Unix time of the unlock. *(optional)* |
| `achievement.title` | string | Title in the portal's language. *(optional)* |


## Added in v1.1

Only new keys, listed in the party tables above (`types`, `type_ids`, `nature`, `nature_id`, `item_name`, for `me` and `partner`). Every v1 key is unchanged. Names come from the ROM itself (FireRed, LeafGreen and Emerald in every language; on Radical Red `types`, `type_ids` and `nature` stay empty and `nature_id` is `-1`).

In the Pokelink feed the adapter puts them where the themes read them: `translations.english.types`, `translations.english.natureName`, `translations.english.heldItemName`, the same in `translations.locale` with the ROM's own words, and `Pokemon.nature` (the nature id). English type and nature words are a fixed table (the ids are the same in every Gen 3 game); an item name goes to `english` only when the ROM is English.

Still not sent: moves, stats, ability, location and `formName` (Gen 3 has no forms the themes tell apart; a theme that reads it guards the absence).
- Icons for themes that need ROM-read icons: `/icon/<n>.png` exists only with a real game session.
