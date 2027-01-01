# Fisherman

Know your odds every time you cast. For World of Warcraft: Forever.

`100% catch, 30% skill-up (33%) in Duskwood (134:66*+)`

- **Catch chance** for your skill, gear and lure in the current zone
- **Skill-up chance** per catch, next to your actual rate this session
- **Color-coded skill and bonus**, so you can see when more fishing gear is wasted
- **Bonus marks** for uncommon fish (`*`), rare fish (`**`) and Luremaster (`+`)
- **Trunk alerts** in rainbow letters, with session and lifetime trunk rates
- **Pool tracking** on the world map and minimap, colored by how likely each pool is to be up
- **Tournament countdown** to the Stranglethorn Fishing Extravaganza, beside your buff bar
- **One line per cast you keep**, even if you recast at a pool

Mouse over a pool before you fish it so Fisherman can save it.

## Commands

- `/fisherman`: turn messages on or off
- `/fisherman pools`: show or hide saved pools
- `/fisherman forget`: remove the nearest saved pool
- `/fisherman tournament`: show or hide the tournament timer

Odds and respawn times come from Classic research. Blizzard hasn't published Forever's, so treat them as good estimates.

Source and bug reports: [GitHub](https://github.com/lapt0r/fisherman)

## Patch notes

### 1.9.0 - 2026-12-31

**Feature**

- Countdown to the Stranglethorn Fishing Extravaganza beside the buff bar

**Enhancement**

- Pools due back within 3 minutes are yellow, then turn green
- Respawn estimates adapt to each zone when pools come back early

### 1.8.0 - 2026-12-31

**Feature**

- Pool dots are colored by how likely the pool is to be up: green likely, blue unknown, red unlikely

**Performance**

- The minimap dots do almost no work while you stand still or have no pools nearby

### 1.7.2 - 2026-12-31

**Enhancement**

- Saved pools are now dots on the world map too, instead of fishing icons

### 1.7.1 - 2026-12-31

**Enhancement**

- Saved pools are now simple dots on the minimap at every distance

### 1.7.0 - 2026-12-31

**Feature**

- Initial public release for World of Warcraft: Forever
- Prints catch chance, skill-up chance and session skill-up rate shortly after each cast
- Marks camp fishing buffs and the Luremaster perk
- Announces trunks, with session and lifetime trunk rates
- Remembers fishing pools and marks them on the world map and minimap
