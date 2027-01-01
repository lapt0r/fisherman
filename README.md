# Fisherman

A World of Warcraft: Forever addon that prints your real fishing odds in chat, a moment after you cast:

`100% catch, 30% skill-up (33%) in Duskwood (134:66*+)`

- **Catch chance** for your skill, gear and lure in the zone you are standing in
- **Skill-up chance** per catch, with this session's actual rate in parentheses: green above the estimate, yellow equal, red below
- **Your skill and bonus** (`134:66`), colored by catch chance: red below 80%, yellow 80-99%, green at 100%. If the bonus is green, more of it is wasted here.
- **Bonus marks**: `*` uncommon fish (Fishing Rack), `**` rare fish (Fishing Hut), `+` a chance at extra fish (Luremaster with a lure on)

It waits about two seconds before printing, so recasting at a pool gives you one line, not five.

When you fish up a trunk it prints its name in rainbow letters, with your trunk rate per catch this session and all time. The session rate is green when it beats your lifetime rate, white when equal and red when behind.

## Fishing pools

Fisherman remembers the pools you fish and marks them with dots on the world map and minimap. Mouse over a dot on the world map for details.

The color is a guess at whether the pool is up:

- **Red**: probably not up. You fished it recently.
- **Yellow**: should be back within 3 minutes.
- **Green**: probably up. You just saw it, or it has had time to come back.
- **Blue**: no idea. It hasn't been fished by you lately, and others may have.

Blizzard doesn't publish respawn times. These use Classic research: about 65 minutes in most zones, and about 6 in the lowest level ones.

If you come back to a pool and it has already returned early, Fisherman shortens its estimate for that zone, in case respawns are faster when it is busy. The change wears off over a few hours.

Move the mouse over a pool before you fish it. That is how Fisherman knows it is a pool, because the game does not say where a catch came from. Spots are estimated from where you stood and get more accurate each time you fish the pool.

## Stranglethorn Fishing Extravaganza

A countdown to the next tournament sits to the left of the buff bar, with its times read from the in-game calendar. It doubles in size and turns orange five minutes before the start, and red at three. Click the name to open the event in the calendar, or shift-click to link it in chat.

## Commands

- `/fisherman` - turn the messages on or off
- `/fisherman on`, `/fisherman off`
- `/fisherman pools` - show or hide saved pools on your maps
- `/fisherman forget` - remove the saved pool closest to you
- `/fisherman tournament` - show or hide the tournament timer

## Where the numbers come from

Blizzard has not published Forever's fishing formulas. Fisherman uses Classic's as the community has reconstructed them, so treat the percentages as good estimates:

- Catch chance is skill - zone skill + 5, reaching 100% at 95 points over the zone. Zone skills are those in the [CMaNGOS](https://github.com/cmangos/classic-db) Classic database.
- Skill-up chance is one point per (skill / 25 - 2) catches.
- Areas that are new in Forever have no known fishing skill yet, and the message says so.

If your results differ clearly over a long session, please open an issue with your numbers.

## Changelog

See [PATCH_NOTES.md](PATCH_NOTES.md) for version history and updates.
