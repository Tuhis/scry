# Data contract: what Scry exports

Audience: authors of apps that read Scry's data, and agents changing it.
The machine-readable version of this document is
[`schema/ScryDB.schema.json`](../schema/ScryDB.schema.json); a complete real
example is [`tests/golden/Scry.lua`](../tests/golden/Scry.lua). Both are enforced
by `./dev check`, so they cannot drift from what the addon writes.

## Where the data is

```
<WoW>/_forever_/WTF/Account/<ACCOUNT>/SavedVariables/Scry.lua
```

One file per WoW account, covering all characters on it. It is a Lua source file
containing these assignments:

- `ScryDB`: **the contract**, described here.
- `ScryDevDB`: debugging data for the development tooling. Not part of the
  contract; may change at any time. Ignore it.
- `ScrySettings`: the player's addon settings (`/scry`). Not part of the
  contract; ignore it.
- `ScryCache`: the addon's own bookkeeping (for example which items the server
  had no data for). Not part of the contract; ignore it.

## When it changes

The game rewrites the file only when the UI is reloaded (`/reload`), on logout
and on exit. It is never updated while playing, and a client crash loses the
session's changes. Apps should watch the file's modification time. The game
replaces the whole file; read it after the write settles and tolerate a
momentarily missing or partial file.

## Reading it

The file is plain Lua table syntax: string keys as `["key"] = value`, array
items as `value, -- [n]`, strings double-quoted with backslash escapes, numbers,
`true`/`false`, nested tables. Either evaluate it with a sandboxed Lua 5.1
interpreter, or use a SavedVariables parser for your language.

For reference, this repository's own conversion: `./dev sv` prints `ScryDB` as
JSON (`./dev sv --file path/to/Scry.lua` for any copy of the file). The JSON
Schema describes that JSON form.

## Structure (schemaVersion 3)

```jsonc
{
  "schemaVersion": 3,
  "meta": {
    "addonVersion": "0.1.0",
    "gameVersion": "1.60.1",   // client that last wrote the file
    "interface": 16001,
    "updatedAt": 1700003600    // last change to any section
  },
  "names": {                   // ID -> display name, see "Names" below
    "locale": "enUS",
    "items": { "2589": "Linen Cloth" },
    "spells": { "143": "Fireball", "2330": "Elixir of Minor Fortitude" },
    "skills": { "171": "Alchemy" },
    "factions": { "72": "Stormwind" },
    "currencies": { "3485": "Renown" },
    "achievements": { "9001": "Keeper of the Flame" },
    "traitNodes": { "7001": "Improved Fireball" },
    "maps": { "1453": "Stormwind City" },
    "specs": { "63": "Fire" },
    "quests": { "7": "Kobold Camp Cleanup" },
    "npcs": { "1250": "Tharynn Bouden" },
    "skillLineAbilities": { "2330": 15201 }   // recipe spell ID -> Battle.net recipe ID, see "Recipe IDs"
  },
  "characters": {
    "Player-1234-0ABCDEF1": {  // the character's GUID (WoW: Forever has no realms)
      "character": {           // one section per addon module
        "name": "Thrall",
        "class": "SHAMAN",     // locale-independent token
        "race": "Orc",         // locale-independent token
        "faction": "Horde",    // Alliance | Horde | Neutral
        "level": 70,
        "guid": "Player-1234-0ABCDEF1",
        "sex": "male",         // male | female | other
        "xp": 1500, "xpMax": 20000, "restedXp": 300,
        "zone": 1453,          // UI map ID; absent where the client has no map
        "bindLocation": "Stormwind City",   // hearthstone, localized name
        "guild": { "name": "Scryers", "rank": "Officer", "rankIndex": 1 },  // absent without a guild
        "hardcore": false,
        "experiencePreset": "enhanced",     // classic | enhanced
        "updatedAt": 1700003600
      },
      "money": { "copper": 1234567, "updatedAt": 1700003600 },
      "bags": {                // backpack, bags, reagent bag
        "items": { "2589": 24, "6948": 1 },  // item ID -> total count
        "slots": { "total": 22, "free": 18 },
        "vendorValue": 462,    // copper a vendor would pay for everything
        "updatedAt": 1700003600
      },
      "bank": { /* same shape as bags; snapshot of the last bank visit */ },
      "skills": {
        "lines": { "171": { "rank": 150, "maxRank": 225 } },  // skill line ID
        "updatedAt": 1700003600
      },
      "professions": {
        "known": {
          "171": {             // profession (skill line) ID
            "recipes": [2329, 2330],   // known recipe spell IDs, ascending
            "difficulty": { "2329": "trivial", "2330": "easy" },  // optimal | medium | easy | trivial
            "scannedAt": 1700003600    // when this profession's window was read
          }
        },
        "updatedAt": 1700003600
      },
      "merchants": {           // what merchants sell for copper, see "Merchants" below
        "npcs": {              // merchant NPC ID
          "1250": { "faction": "Alliance", "map": 1429, "seenAt": 1700003600 }  // Alliance | Horde | Neutral
        },
        "items": {             // item ID: one entry however many merchants sell it
          "2320": { "price": 10, "stack": 1, "npcs": [1250, 3002], "limited": true }  // price: copper for `stack` units
        },
        "updatedAt": 1700003600
      },
      "trainers": {            // what trainers teach, see "Trainers" below
        "npcs": {              // trainer NPC ID
          "1346": { "faction": "Alliance", "map": 1453, "type": "tradeskills", "complete": true, "seenAt": 1700003600 }
        },
        "spells": {            // spell ID taught: one entry however many trainers teach it
          "3915": { "cost": 10, "skill": 1, "skillLine": 197, "npcs": [1346] },        // a recipe
          "3911": { "cost": 500, "level": 10, "skill": 50, "npcs": [1346] },           // a rank-up (Journeyman)
          "24440": { "trainingPoints": 7, "level": 8, "npcs": [3688] }                 // a pet trainer's skill
        },
        "updatedAt": 1700003600
      },
      "itemInfo_274": {        // WoW: Forever's own items 274000-274999, see "Item info" below
        "locale": "enGB",      // client language of name and lines
        "items": {             // item ID (25000 and up), in this section's range
          "274638": {
            "name": "Sandfury Pauldrons",
            "quality": 3,      // Enum.ItemQuality; absent when the client reported none
            "itemLevel": 44,
            "requiredLevel": 39,               // absent when none
            "classID": 4, "subclassID": 3,     // Enum.ItemClass, subclass (armor: 3 = mail); -1 for none (WoW Token)
            "equipLoc": "INVTYPE_SHOULDER",    // absent for items that are not worn
            "bindType": 1,     // Enum.ItemBind: 0 none, 1 on pickup, 2 on equip, 3 on use, 4 quest
            "sellPrice": 1532, // copper; absent when it cannot be sold
            "stats": { "ITEM_MOD_AGILITY_SHORT": 9, "ITEM_MOD_STAMINA_SHORT": 8, "RESISTANCE0_NAME": 220 },
            "lines": [         // the tooltip as the game draws it, in order
              { "left": "Sandfury Pauldrons", "leftColor": "0070dd" },
              { "left": "Binds when picked up" },
              { "left": "Shoulder", "right": "Mail" },
              { "left": "Equip: Improves your chance to hit by 1%.", "leftColor": "1eff00" }
            ],                 // colours rrggbb, absent for white; right absent when empty
            "seenAt": 1700003600   // when this entry was last written
          }
        },
        "updatedAt": 1700003600
      },
      "spells": {
        "player": { "143": { "passive": false, "rank": 2 }, "11103": { "passive": true } },
        "pet": { "17253": { "passive": false, "rank": 3 } },  // absent if no pet was seen
        "updatedAt": 1700003600
      },
      "legacy": {              // WoW: Forever Legacy system
        "points": { "earned": 7, "max": 50, "unspent": 3, "spent": 4 },
        "trees": { "1187": { "5001": 1 }, "1188": {}, "1189": {} },  // tree ID -> node ID -> rank
        "challenges": {        // completed Legacy Challenges, by achievement ID
          "9001": { "earnedByMe": true, "points": 10, "date": "2026-11-22" }
        },
        "updatedAt": 1700003600
      },
      "equipment": {
        "slots": { "1": { "itemID": 10504, "link": "|cff0070dd|Hitem:10504:...|h[Green Lens]|h|r" } },
        "updatedAt": 1700003600
      },
      "talents": {
        "specID": 63,          // absent when no specialization is chosen
        "nodes": { "7001": 5 },             // talent node ID -> rank
        "loadout": "CAEAAAAA...",           // importable in the talent window
        "updatedAt": 1700003600
      },
      "reputations": { "factions": { "72": { "standing": 5, "value": 4200 } }, "updatedAt": 1700003600 },
      "currencies": { "amounts": { "3485": 12 }, "updatedAt": 1700003600 },
      "quests": { "completed": [7, 54, 783], "updatedAt": 1700003600 },
      "pvp": { "honorableKills": 12, "highestRank": 0, "updatedAt": 1700003600 },
      "played": { "total": 360000, "thisLevel": 1200, "updatedAt": 1700003600 }
    }
  }
}
```

### Section notes

| Section | Updated | Notes |
|---|---|---|
| `character` | login, level up, XP gain, zone change, guild change, logout | |
| `money` | login, whenever money changes | |
| `bags` | login, whenever bag contents change | `vendorValue` counts items whose price the client has not loaded yet as 0; it corrects itself within the session. The game has no market prices: price `items` yourself for auction value. |
| `bank` | **only while the bank window is open** | Character bank tabs. Absent until the first bank visit with the addon. |
| `skills` | login, skill change | Skill levels of professions are here; skill lines under a collapsed header in the game's skill window may be missing. |
| `professions` | **only when that profession's window is opened**, plus each newly learned recipe | A profession is absent until its window was opened once. Check `scannedAt`. `difficulty` is each recipe's colour for the character's skill at `scannedAt` (optimal = orange, medium = yellow, easy = green, trivial = grey); it goes stale as the skill rises until the window is opened again, and is absent for professions last read by an addon version without it. |
| `merchants` | **only while a merchant window is open** | Absent until the first merchant visit with the addon. Entries are added and updated, never removed. See "Merchants" below. |
| `itemInfo_<N>` | whenever the character comes across one of WoW: Forever's own items with an ID from N × 1000 to N × 1000 + 999, and in the background (lookup) | One section per 1000 item IDs, absent until its first item. Spread over the account's characters: merge all of them. Entries are added and updated, never removed. See "Item info" below. |
| `spells` | login, spellbook change | Known spells only. `rank` is absent for spells without ranks. `pet` keeps the last seen pet's spells. |
| `legacy` | login, tree or point change; `challenges` a few seconds after login and on completion | `points.unspent`/`spent` are absent if the client did not report the point currency. Only nodes with a rank and completed challenges are listed. |
| `equipment` | login, equipment change | Slot IDs: 1 head, 2 neck, 3 shoulder, 4 shirt, 5 chest, 6 waist, 7 legs, 8 feet, 9 wrist, 10 hands, 11-12 rings, 13-14 trinkets, 15 back, 16 main hand, 17 off hand, 18 ranged, 19 tabard. |
| `talents` | login, talent or spec change | |
| `reputations` | login, reputation change | `standing`: 1 Hated, 2 Hostile, 3 Unfriendly, 4 Neutral, 5 Friendly, 6 Honored, 7 Revered, 8 Exalted. Factions under a collapsed header may be missing. |
| `currencies` | login, currency change | |
| `quests` | login, quest turn-in | |
| `pvp` | login, PvP kill | `highestRank` is the game's `PvPRanks` enum (0 none, 5-18 = rank 1-14). |
| `played` | **only when the player types `/played`** | Absent until then. |

Maps keyed by an ID (`items`, `lines`, `known`, `player`, `trees`, `slots`, ...)
are objects with numeric string keys in JSON, also when empty.

### Names

The sections above hold IDs only. `names` is the lookup table that turns them
into text, one map per kind of ID:

| Map | Names the IDs in |
|---|---|
| `items` | `bags.items`, `bank.items`, `equipment.slots[].itemID`, `merchants.items`, `itemInfo_<N>.items` |
| `spells` | `spells.player`, `spells.pet`, `professions.known[].recipes` (recipes are spells) |
| `skills` | `skills.lines`, `professions.known` |
| `factions` | `reputations.factions` |
| `currencies` | `currencies.amounts` |
| `achievements` | `legacy.challenges` |
| `traitNodes` | `talents.nodes`, `legacy.trees[]` |
| `maps` | `character.zone`, `merchants.npcs[].map` |
| `specs` | `talents.specID` |
| `quests` | `quests.completed` |
| `npcs` | `merchants.npcs`, `merchants.items[].npcs` (NPC IDs) |

- Names are in the game client's language, given by `names.locale`. When the
  player switches language the whole table is dropped and collected again.
- The table is shared by all characters and only grows: a name is added when the
  addon exports an ID and the client knows its name. It is **best effort**: an ID
  can be missing (the client loads item and quest names from the server on
  demand, usually within the same session). Fall back to showing the ID.
- All ranks of a spell share one name; the rank is in `spells`.
- Equipment names are the base item's name; the full name with a random suffix
  ("... of the Hierophant") is inside `equipment.slots[].link`.

### Merchants

`merchants` collects what the merchants this character has talked to sell for
copper. It is game data rather than character state, but it is kept per
character because what a character can reach (faction, reputation) differs.

- `items` has one entry per item ID. `price` is copper for `stack` units,
  exactly as the merchant window shows it: divide by `stack` for a unit price.
  When merchants or visits show different prices, the highest unit price is
  kept, since a reputation discount lowers what one character sees.
  WoW: Forever does discount (10% seen in game), so a price recorded only by
  characters with a discount is up to 10% below the merchant's base price.
- Only items bought with copper alone are recorded: anything with an extended
  cost (honor, tokens, items, currencies) and anything priced 0 is left out.
  Buyback is not read. Every item class is recorded, not only crafting
  materials: filter on your side. Size measured in game: about 72 bytes per
  item in the file (one merchant with 37 items took 2.7 KB, names excluded).
- `limited` is `true` when a merchant had the item in limited supply on any
  visit (the game restocks such items over time); absent otherwise.
- `npcs` lists the IDs of the merchants seen selling the item, ascending; each
  is a key of `merchants.npcs`. `npcs[].faction` is the merchant's faction,
  `Neutral` when the game reports none. `npcs[].map` is the zone the character
  was in, absent where the client has no map. `seenAt` is the last visit.
- Nothing is ever removed: an item a merchant stopped selling keeps its entry.
  The merchant window may filter its list (by class, for gear); items hidden
  by the filter are not seen.

### Trainers

`trainers` collects what the trainers this character has talked to teach:
profession recipes and rank-ups (Journeyman, Expert, ...), class spells (each
rank is its own spell ID) and pet skills. Like `merchants`, it is game data kept
per character, read only while a trainer window is open.

- `spells` has one entry per spell ID taught. The spell ID is the recipe ID of
  `professions.known[].recipes`; join it to Battle.net through
  `names.skillLineAbilities` where that has it.
- `cost` is copper as the trainer window shows it (0 = free). When trainers or
  visits show different costs, the highest is kept, since a reputation discount
  lowers what one character sees (merchants discount; whether trainers do is
  not verified). Pet trainers charge training points: `trainingPoints` instead
  of `cost`.
- `level` is the required character level (pet level at a pet trainer), absent
  when 1. `skill` is the required rank in the profession, absent when none.
  `skillLine` is the profession of a recipe, as `professions.known` keys it
  (e.g. 197 Tailoring); it is absent for what the client does not report as a
  recipe, such as rank-ups and class spells. Required abilities (a previous
  rank, a talent) are not recorded.
- `npcs` lists the trainers seen teaching it, ascending; each is a key of
  `trainers.npcs`. `npcs[].type` is the trainer kind (`general` for class
  trainers, `tradeskills`, `pet`). `faction`, `map` and `seenAt` are as in
  `merchants`.
- **Every service, whatever the window's filters.** The trainer window lists only
  the services its Available / Unavailable / Used filters let through. Scry turns
  all three on while it reads and puts the player's choice back straight after,
  so the list includes recipes the character cannot learn yet and ones it already
  knows. `npcs[].complete` is `false` when a filter would not turn on, and the
  read may then be missing services.
- Nothing is ever removed: a spell a trainer stopped teaching keeps its entry.
- Size estimate (not measured in game): about 80 bytes per spell in the file
  plus its name. A character with two professions that has visited its own class
  trainer has a few hundred spells (~30 KB); every profession and class trainer
  of a faction is at most ~2000 (~160 KB).

### Item info

The `itemInfo_<N>` sections describe **WoW: Forever's own items**: the gear, quest items, recipes
and so on that Forever added. Battle.net's game data API has Classic's items
(namespaces `static-classic1x` and `static-forever`) but not Forever's new ones,
and the game hides new items from its data files until they are revealed, so the
game client is the only source. Classic's items are not recorded.

- **Which items: by ID.** Every item with an ID from 25000 to 400000, of every
  item class. Classic's items end below 25000 (the highest in a community
  dungeon loot table of 1,812 items is 24102); Forever's new items are in the
  2xxxxx range (the lowest in that table is 226404, the highest 287068). The gap
  in between may hold a few items Classic Era added after 1.12; they are
  recorded too. 400000 leaves room for new items; a selftest warns when the
  highest item the client knows comes within 50000 of it.
- **How items get in.** Items the character comes across: equipped, in bags
  or bank, sold by a merchant, in a loot window or a loot roll, in any item
  tooltip shown (hovered or a chat link clicked), linked in chat, or loaded by
  the client for any other reason. Plus a **background lookup** (the setting
  "Look up WoW: Forever's items in the background", on by default): after login
  the addon walks the ID range through the client's own item table, which needs
  no server traffic, and asks the server for the items it has no data for, at
  most 1 request a second and 4 unanswered at a time, never in combat. An item
  the server gives no data for (hidden until revealed) is not asked for again
  for a week; coming across it still records it.
- **Sections of 1000 IDs.** A character's items are kept in sections named
  `itemInfo_<N>`, N being the item ID divided by 1000 and rounded down:
  `itemInfo_274` holds items 274000 to 274999, `itemInfo_122` the WoW Token
  (122284). Each has the shape above and its own `updatedAt`, which changes only
  when that section does: a new item makes one section new, not the whole table,
  so a reader that fetches sections by `updatedAt` (the Mumisija bot, a few KB a
  second) fetches only what changed. Scry 0.5.0 (schemaVersion 2) kept one
  section, `itemInfo`; the upgrade to schemaVersion 3 splits every character's into
  these, the entries keeping their `seenAt`.
- **Complete or absent.** An entry is written only once the client has the
  item's data; the section never holds a half-filled entry.
- **Split across characters.** The section is per character like every other
  one, but an item is written to the logged-in character's section only when
  no character on the account already has the same data for it in the same
  language (line colours are not compared: they depend on the character), and
  the character's own entry is not already the same. To get the full table, **merge the `itemInfo_<N>` sections of
  all characters and keep, per item, the entry with the newest `seenAt`**. Entries
  are added and updated, never removed: when an item changes (a hotfix), the
  character that sees the change writes the new entry with a newer `seenAt`,
  and the old one stays where it was.
- `seenAt` is when the entry was written: first recorded, or found changed.
  Seeing an unchanged item again does not touch it.
- `name` and `lines` are in the client's language (`locale`). A character
  whose client language changes drops the `items` of each of its sections at
  login, and collects them again.
- `stats` holds C_Item.GetItemStats as is: locale-independent tokens such as
  `ITEM_MOD_STAMINA_SHORT`, `ITEM_MOD_AGILITY_SHORT`, `RESISTANCE0_NAME` (armor),
  `ITEM_MOD_DAMAGE_PER_SECOND_SHORT` (a weapon's damage per second, not a whole
  number). Empty for an item without stats. It is the base item: random
  suffixes ("of the Bear") are not included.
- `lines` is the tooltip in the game's order, as drawn **for the character that
  recorded it**: a requirement the character does not meet (level, class, an
  armor type it cannot wear) is in the game's red, and lines such as
  "Already known" depend on the character. Lines without text (blank lines,
  separators) and the sell price (drawn as coins; see `sellPrice`) are left out.
  `left` is `""` for a line with only a right text. A line the client gives no
  colour is recorded in the colour the game draws it in, `NORMAL_FONT_COLOR`
  (gold, `ffd100`).
- Size: about 1.1 KB per piece of gear in the file (the 8-line tooltip in
  `tests/golden/Scry.lua`), 0.35 KB for an item with a one-line tooltip. How
  many items the client knows is not measured yet: the dev build logs the
  count after each lookup.

### Recipe IDs

A recipe has two IDs. The game, and so `professions.known[].recipes` and
`names.spells`, uses the recipe's **spell ID**. Battle.net's game data API uses
the **skill line ability ID** and does not carry the spell ID: Runed Copper Rod
is spell `7421` in the game and `/data/wow/recipe/4291` in the API.
`names.skillLineAbilities` maps the first to the second, for every recipe the
addon has exported.

- It is static game data, the same for every character and language. Unlike the
  name maps it is kept when `names.locale` changes.
- It is filled while a profession window is open. Recipes saved by an addon
  version without it are missing until that profession's window is opened again.

### General

- Characters are keyed by GUID, which is unique and never changes. WoW: Forever
  has rulesets (Normal, PvP, ...) instead of realms; the ruleset is not exported
  because the client API does not expose it.
- All timestamps are Unix seconds (server time).
- Every section carries its own `updatedAt`; a section is only as fresh as the
  last time that character was logged in with the addon enabled.
- A character entry exists once the character has logged in with the addon;
  sections appear as their module first records data, so treat every section as
  optional.

## Compatibility promise

- `schemaVersion` only changes for breaking changes (removed or renamed fields,
  changed types or meaning). Apps should refuse, or handle explicitly, a
  `schemaVersion` they do not know.
- Within a schema version, changes are additive: new sections, new optional
  fields. Apps should ignore fields they do not know. (The schema itself forbids
  unknown fields; that strictness is for the addon's own checks, to force every
  addition to be declared.)
- The addon migrates data from older schema versions on load, so the file never
  mixes versions.

## Shape rules

Lua tables do not distinguish arrays from maps, and an empty table is both. To
keep every consumer's parser in agreement, the addon follows these rules:

- A table is either a **list** (keys exactly `1..n`) or a **map** (anything
  else), never a mix.
- Maps keyed by numeric IDs (recipe IDs, NPC IDs) are fine and efficient in
  Lua. Consumers must treat them as maps even when the IDs happen to be
  `1..n`; the schema says which is which (`type: object` vs `type: array`),
  and `./dev sv` uses the schema to decide.
- Only strings, finite numbers, booleans and tables are stored.
- IDs and locale-independent tokens are stored rather than localized names.

## Apps writing to the addon

Not implemented. If it is needed later: the game overwrites the whole file on
every reload or logout, so an app can only safely write while the game is not
running, and data for the addon should go into a separate SavedVariable (for
example `ScryInbox`) that the app owns and the addon only reads, never into
`ScryDB`. That variable would get its own schema and section in this document.
