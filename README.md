# The Summoners Union

A WoW addon for warlocks who are tired of getting invited to "help out", spending ten minutes
summoning the whole group, and then getting kicked the second the last person is through the
portal.

It remembers who did it, warns you the next time they invite you or show up in your group, and
shares flags with other people running the addon.

## Features

- Counts your Ritual of Summoning casts while you're in a group. If you get kicked (or the
  group disbands) within 20 minutes of your last summon, a popup asks if you want to flag the
  leader, or the leader and their guild. Leaving on your own doesn't trigger it, a leader who
  traded you money doesn't count, and nothing gets flagged unless you click.
- If you're leading a party and someone leaves within 5 minutes of you summoning them, it asks
  if they paid. Click Flag player to flag them, or They paid to forget about it. Meant for
  summon services where people take the summon and leave. Kicking someone yourself or the
  group breaking up doesn't count, and raids are left alone. It skips anyone who traded you
  money (any amount), and never asks if your summon price is free. If they paid less than
  they agreed to, it shows how much they gave you.
- Warlocks (level 20+) can list themselves as offering summons with `/su summons on 5g`.
  Other people running the addon in your guild, group or the union channel see you in the
  Summons tab of the list window, with your price, zone and a short note, and can send you a
  request. You get a popup with Invite and Decline, and if they're flagged it says so. If you
  invite them and they leave without paying, the "did they pay?" popup reminds you what they
  agreed to. Your listing pauses while you're AFK, in combat, in an instance or in a raid,
  and warlocks you've flagged, or that are flagged on your list, don't show up. It's off by
  default.
- Raid warning when a flagged player invites you or joins your group, same for members of a
  flagged guild. It tells you how many times they've been flagged and by how many people,
  e.g. "flagged 6 times by 4 union members". Optional auto-decline (off by default).
- Red line on flagged players' tooltips.
- Flag someone by hand with `/su flag` and `/su flagguild`, or right-click their portrait (or
  party/raid frame) and use The Summoners Union entry. Works on any class.
- Flags get shared with other users in your guild and group through hidden addon messages,
  dungeon finder groups included. There's also a hidden union channel for everyone on your
  realm. It's opt-in, but joining it gives the best results, since reports then reach every
  user on the realm instead of just your guild and groups. You're asked once after you
  install, and `/su share channel on` joins it any time. Whenever users meet
  (guild at login, a group when you join it, the channel) they swap their whole lists,
  including reports they got from other people, so everyone's list fills in on its own.
  New reports are also passed on as they happen: when you get one you haven't seen, your
  addon sends it to your other channels a few seconds later, so it reaches everyone online
  quickly. People who are offline get it from the next sync.
- Reports show what class the person who filed them was playing, so you can tell a warlock
  who actually got summon-kicked from someone flagging by hand.
- Export/import your list as text to pass it to friends or your guild.
- Options panel under Options > AddOns (or `/su options`) and a minimap button. Left click
  opens the list, right click opens the options.

## Commands

| Command | What it does |
|---|---|
| `/su` | Open the list (everything, your players, your guilds, community reports) |
| `/su options` | Open the options panel |
| `/su flag [name] [reason]` | Flag a player (your target if you don't give a name). Type two part names as `First-Last` |
| `/su flagguild [guild]` | Flag a guild (your target's guild if you don't give one) |
| `/su unflag <name>`, `/su unflagguild <guild>` | Remove your flag |
| `/su check [name]` | Look someone up |
| `/su list` | Print your flags to chat |
| `/su export`, `/su import` | Share your list as text |
| `/su share guild\|group\|channel on\|off` | Where your flags get shared (`/su share channel on` recommended) |
| `/su distrust <name>`, `/su trust <name>` | Ignore (or stop ignoring) everything from one person |
| `/su purge all\|channel\|relays\|since <hours>` | Clear reports from other people (all, only from the union channel, only passed-on ones, or only recent ones). Your own flags stay |
| `/su set window <minutes>` | How soon after your last summon a kick counts (default 20) |
| `/su set minsummons <n>` | Summons needed before a kick counts (default 1) |
| `/su set leftprompt on\|off` | Ask if someone who left right after your summon paid (default on) |
| `/su set leftwindow <minutes>` | How soon after your summon they have to leave (default 5) |
| `/su set threshold <n>` | How many people you know need to report someone before you see it (default 2) |
| `/su set strangers <n>` | ...or how many people in all, counting ones you don't know (default 4) |
| `/su set strangers on\|off` | Off ignores strangers' reports completely, only people you know count |
| `/su set autodecline on\|off` | Decline invites from flagged players |
| `/su set relays on\|off` | Count reports other people pass on, not just first hand ones (default on) |
| `/su set forward on\|off` | Pass new reports on to your other channels (default on) |
| `/su set expiry <days>` | Ignore other people's reports after this long (default 180, 0 = never) |
| `/su set flagexpiry <days>` | Forget your own flags after this long, checked at login (default 0 = never) |
| `/su set reasons on\|off` | Show the reasons you gave next to your flags in the list (default on) |
| `/su summons on [price]` | List yourself as offering summons (warlocks, level 20+). Price like `5g`, `50s` or `5g50s`, a plain number is gold |
| `/su summons off` | Stop offering summons |
| `/su summons price <price>`, `/su summons note <text>` | Change your price, or add a short note like "at the Org bank" |
| `/su summons hide\|show` | Hide or show warlocks offering summons in the list (default show) |
| `/su minimap` | Show/hide the minimap button |
| `/su test` | Show the kick popup without flagging anything |
| `/su test left` | Show the leave popup without flagging anything |

## Abuse and false reports

A shared list is only useful if people can't spam it, so:

- You can only share a flag on someone you've been in a group with in the last 7 days (or
  a member of that guild). Flags from the kick popup always qualify. Anything else stays
  private: it still warns you, but nobody else sees it.
- Anyone who files more than 10 new reports in one day gets ignored automatically. You get
  a message, and `/su trust <name>` undoes it.
- Same for anyone sending more than 60 messages a minute (the addon itself never sends more
  than 50). Every player's addon checks this on its own end, so changing your own copy
  doesn't get around it.
- Someone else's report only warns you once 2 people you know have reported the same
  player, or 4 people in all (`/su set threshold`, `/su set strangers`). People you know
  are your guild, your group, and anyone you've grouped with in the last 30 days. The
  grouped-with rule above only runs on the sender's side and nobody can check it, so
  strangers on the union channel need more reports. Everyone who reported directly is one
  source, and
  everything one person passes on counts as that one person, whoever it says it's from.
  One first hand report from a guildmate is enough, unless you `/su set trustguild off`.
- If someone passes on a report in your name that you never made, your addon withdraws it
  as soon as it sees it.
- One person counts once per player. Their count of grievances is capped at 5, one person
  can pass on at most 3 reports about the same player, and at most 300 reports are stored
  from anyone.
- `/su distrust <name>` drops everything that person reported or passed on.
  `/su set relays off` ignores passed-on reports altogether. Passing reports on is capped
  at 30 a minute, and spam that trips the daily limit is never passed on.
- Removing a flag sends a retraction that spreads like the reports do, and old copies
  can't bring it back. A passed-on retraction only counts if it comes from whoever passed
  you that report.
- If bad reports get in anyway, `/su purge` (or Clear community reports in the options)
  throws away what other people sent you and keeps your own flags. It can also clear just
  what came over the union channel, just passed-on reports, or just what arrived in the
  last few hours.
- Reports expire after 180 days. Your own flags stay until you remove them, unless you set
  `/su set flagexpiry`.
- Nothing is ever posted in chat, flagged players are never messaged, and nobody gets told
  they were flagged. The addon never kicks or reports anyone. Warnings only show for you.

The addon is open source, so someone could change their copy to skip the checks on their
own flags. That's why the checks that matter (thresholds, caps, flood detection) happen on
the receiving end.

## Other addons

- [The Scab List](https://github.com/OrganicCarrots/TheScabList) catches ninja looters.
- [Solidarity](https://github.com/OrganicCarrots/Solidarity) lets you vouch for good players
  you meet in dungeons and raids.

If you run them together they share one list window and minimap button.

## Game versions

Classic Era (incl. Hardcore and SoD), TBC Anniversary, MoP Classic, WoW Forever and Retail.
Summon kicking is mostly a Classic thing but it runs everywhere.

## Development

- `./test.sh` runs the tests under Lua 5.1 against a mocked WoW API. Uses Docker if you don't
  have lua5.1 installed.
- `./build.sh [version]` builds a zip in `dist/` if you want to install it by hand.
- Pushing a `v*` tag runs the tests and uploads to CurseForge with the
  [BigWigs packager](https://github.com/BigWigsMods/packager). Needs the `CF_API_KEY` secret
  and `## X-Curse-Project-ID:` in the TOC.

If you like it and want to say thanks: https://buymeacoffee.com/organiccarrots

MIT licensed. Not affiliated with Blizzard.
