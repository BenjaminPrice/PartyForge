# PartyForge

A Dungeon Finder and Party Finder addon for WoW Forever. It is in early development; so far it has a window for browsing groups and players looking for groups, for posting your own listing, and a Dungeon Finder queue between PartyForge users.

## OpenGroup network

PartyForge takes part in the [OpenGroup](https://github.com/openmap-world/opengroup) addon network without OpenGroup being installed. It speaks OpenGroup's message format as its own client, identifying itself as `PF-<version>` (OpenGroup reads at most 16 characters) and protocol level 0.6.2. It exchanges invisible addon whispers on the `OpenGroup` prefix:

- a hello to known OpenGroup users, the guild and the party or raid at login, and to the party when it changes;
- a hello to online friends, players you whisper with and players other OpenGroup users introduce, each at most once per 30 minutes;
- a hello to players of your faction you mouse over or whose nameplates appear (outside instances, never in combat, one every 2 seconds, each once per session), to authors of group posts in LookingForGroup, Trade, General and World chat, and to up to 15 names from a /who you run (PartyForge never runs /who itself). Only the author's name and whether the line looks like a group post are used; chat text is not kept;
- answers to hellos and pings, and introductions of up to 20 known users;
- group listings from OpenGroup users, passed on as OpenGroup does: each new or refreshed listing goes to up to 3 known users (other shards first) for at most two hops, and up to 5 fresh listings go to anyone who says hello;
- digests from OpenGroup users who report other shards: those shards' Group Finder groups and LookingForGroup posts. These are received only; PartyForge does not report its own shard.

Listings are kept in memory only: up to 300, each for 5 minutes after its leader last sent it. A listing that arrives second-hand gets a hello to its leader and is dropped after a minute unless the leader confirms it. Removals (delists) are applied and passed on the same way.

Your own listing (see [Your listing](#your-listing)) is sent the way OpenGroup sends its own: to 25 live OpenGroup users in turn every 90 seconds, to each user who says hello, and as a delist to the 40 most recently heard users. Every post, change and delist takes a new sequence number, saved between sessions. A party leader's listing carries the party's size, classes, levels and the roles it still needs, and party changes are sent at most every 45 seconds.

Sending is limited to a burst of 8 messages, then one per second; each sender gets a burst of 20 incoming messages, then one per second. Known users (name, shard, level, version, last heard) are kept for up to a week, at most 600, in `SavedVariables/PartyForge.lua`. "No player named …" lines caused by these whispers are hidden. When OpenGroup is installed too, PartyForge only listens.

## Activity catalog

At login PartyForge reads the activities the game's Group Finder offers (dungeons, raids, quests and zones, battlegrounds, custom), using the game's own activity IDs and names in your language. Nothing is hard-coded: an ID the game does not offer shows as an unknown activity. Common English nicknames (BRD, LBRS, UBRS, Strat UD, SM Cath, DM East and so on) map to those IDs; ambiguous ones such as "DM" map to every activity they can mean. Dungeons of five or ten players are the ones later matchmaking may use. Addons can read it through `PartyForge.Catalog` (`get`, `list`, `name`, `byAlias`, `matchable`).

## Discovered listings

Every listing PartyForge hears about is kept in one store, in memory only. Its sources are OpenGroup listings, the results of searches you run in the game's own Group Finder, group posts in the LookingForGroup, Trade, General and World channels, and what OpenGroup users on other shards report of their own shard's Group Finder and LookingForGroup chat. Each listing records:

- what it is: a group, a player looking for a group, a warlock summon, or a battleground-queue offer or request;
- its activities, named from the catalog, and the roles a group needs or a player plays (roles a listing doesn't state stay unknown);
- the original title and note, telling apart a missing note, an empty one and a source that can't carry one;
- how fresh it is, and whether it came from its leader or second-hand.

Group Finder results are read only when you search; PartyForge never searches by itself. Each search replaces the previous results, and results leave 5 minutes after their search. A one-person listing is a player looking for a group, with the roles they play; larger ones are groups, with each member's class, level and role. The game shows no title for these listings, so the title is marked unavailable. Inside dungeons and raids the game hides result details from addons; PartyForge then keeps the last readable results until they expire. A Group Finder result and an OpenGroup listing with the same leader and a shared activity are linked to each other, not merged.

Group posts in chat are read with the same rules OpenGroup uses: whether the author seeks players or a group, the activities named (the game's own names or common shorthand; a name that means several, such as "DM", is narrowed to the ones that suit your level), the roles asked for or played, the group size ("3/5", "LF2M") and level ranges ("50+", "48-52"). Anything inferred rather than stated, such as a role guessed from a class name, is marked as a guess and treated as uncertain by filters. The post's words are kept as the listing's note (without links or colours, up to 255 bytes). Each author has one listing, replaced by their next group post and dropped 10 minutes after it. Your own posts, ignored players, sales and service ads, and other channels are left out. Nothing from chat is sent to other players.

Reports from other shards are second-hand and marked with the shard and the OpenGroup user who reported them. A reporter's next digest replaces what it reported before; Group Finder groups leave after 5 minutes and chat posts after 10, counted from when the reporter saw them. A relayed chat post never replaces one you saw yourself, and a post you see yourself replaces a relayed one.

Addons can read the store through `PartyForge.Discovery` (`list(filter)`, `get(key)`, `revision()`, `sources()`, and `parsePost(text)` to see what a chat line would become). Filters cover kind, activity, source, role and level. Listings included only because a role or level range is unknown are flagged as uncertain.

## Browser window

`/pf` or `/partyforge` opens and closes the window; the key binding "Toggle PartyForge" (under AddOns in Key Bindings, unbound by default) does the same, and Escape closes it. `/pf reset` puts it back in the middle of the screen at its default size. It can be moved and resized, and remembers where it was and the filters you chose.

- **Top bar:** words to find in names, activities, titles and notes; activities (by category, or the dungeons and raids that suit your level); a role; sources (Group Finder, OpenGroup, chat, other shards); Reset; and a Search button that runs the game's Group Finder search in the chosen category when you click it (off in combat and inside instances). Below it: the sort order. "Suitable for my level" in the activity menu picks the dungeons and raids for your level.
- **Cards:** groups and players under their own headers, which collapse with a click. Each card shows the name in class colour and level, activity, the title or first line of the note, roles (counts of members by role, or the roles needed or played), group size, coloured source badges ("GF", "OG", "Chat", "Shard N") and age. A group seen from several sources shows once with every badge; what you saw yourself is preferred over reports. Anything guessed from chat wording is marked. Listings whose role or level range is unknown stay in the list.
- **Hover:** details appear beside the window: members, title, every distinct message from its sources, activities with level ranges, the leader's zone, and where and when each source saw it. Nothing is shown for a listing without a message.
- **Whisper** opens the chat box with an editable message; nothing is sent until you press Enter. When a whisper-window addon such as WIM takes the whisper into its own window, the message is put in that window's input box instead. To a group's leader it asks to join, with your level, spec, class and the roles you would fill (for example "Level 57 Holy Priest (Healer)"); the roles are those of your saved listing, or every role your class plays, narrowed to the roles the group needs. **Invite** is offered for players looking for a group. **Ask to join** is offered for OpenGroup groups: it sends the leader your class, level and roles through OpenGroup, so their OpenGroup or PartyForge shows the request, and opens the same whisper; the button then reads Asked. Asking is off while you are in a group, while OpenGroup itself is installed (ask from OpenGroup) and while the OpenGroup network is off. All of these are off for your own listings.
- **Status line:** each source's state.

Tabs under the window switch between **Browse Groups** (where the window opens), **Create Listing**, the listing editor, and **Settings**; see below. The gear button on the window switches to Settings and back. Addons can call `PartyForge.UI.toggle()`, `isShown()`, `openSettings()` and `skin()`.

## Your listing

The **Create Listing** tab, named **Edit Listing** while you are listed as in the game's Group Finder, holds the listing editor:

- **Activities** show their suggested levels, and the menu starts with the dungeons and raids for your level.
- **On your own:** up to three activities from one Group Finder category, the roles you play (roles your class can't play are greyed out), a title of up to 40 characters and a note of up to 60. Your level and class are added for you.
- **As a party leader:** activities, title and note. The roles your group needs come from your party's assigned roles, as in the game's Group Finder (one tank, one healer and three damage; members without a role count as damage), along with the party's size, classes and levels. Only the leader can post for a party.

**Post** lists you on the OpenGroup network, where OpenGroup and PartyForge users see it, and in the game's own Group Finder. The game reads a listing's note only from its own window, so the Group Finder shows your activities and roles without the note (the info icon by the note says so). Posting to the game's Group Finder needs your click, so it happens only from Post, Update and Delist, never on its own; if the game refuses it, your OpenGroup listing stays up and the window says so. While you are listed, a green strip at the top of the tab shows what is listed, when OpenGroup users last got it and whether the Group Finder has it, with **Delist**. Changes you haven't posted stay while you switch tabs; **Cancel** drops them and goes back to Browse Groups. Delist takes the listing off both; PartyForge never removes a Group Finder listing you made in the game's own window.

While your group is listed, players who ask to join appear at the top of the listing tab, under the green strip, with their class, level, roles and when they asked, and **Invite** and **Dismiss** buttons. A chat line tells you when someone new asks, and the tab reads **Edit Listing (2)** while two are waiting. Invite is the game's normal invite from your click; nothing is automatic. A request is dropped after 10 minutes, when you dismiss it, when the player joins your group, or when your group is no longer listed.

Your OpenGroup listing is withdrawn by itself when it no longer fits: you join a group after listing on your own, or your group's leader changes, the group fills or breaks up. The game's Group Finder listing follows the game's own rules. Posting is off in combat, while OpenGroup itself is installed (it lists you instead) and while the OpenGroup network is turned off in settings; turning the network off drops your listing, which OpenGroup users then forget within 5 minutes.

## Dungeon Finder

The **Dungeon Finder** tab queues you, on your own, for five-player dungeons with other PartyForge users. Choose the roles you play (roles your class can't play are greyed out) and the dungeons, listed for your level or all of them, and click **Join Queue**. While queued the tab shows what you queued for, as what, how long you have waited and how many PartyForge players it has heard in the queue for each role, with **Leave Queue**. There is no wait estimate: PartyForge only knows the players it hears. Your choice is kept for next time. Joining a party takes you out of the queue.

Queued players tell each other, on the `PartyForgeQ` addon prefix, through whispers to known PartyForge users, the guild, the party and a hidden channel (`PartyForgeQueue`, joined only while you are queued and kept out of your chat windows). Each player is announced again every minute and forgotten 150 seconds after last heard. Users who have the OpenGroup network on pass each queue entry on once, to a few other PartyForge users. There is no server: a player's client sees only the players it hears.

When a tank, a healer and three damage players are queued for the same dungeon, the one who has waited longest puts the group together. Everyone gets a ready window in the middle of the screen, with the ready check sound and the game's taskbar icon flashing: the dungeon, your role, the five players and whether each has joined, and 60 seconds to click **Join** or **Decline**. The window stays up through combat and only your click answers it. Declining, or letting the time run out, takes you out of the queue. Players who joined keep their place while the empty slot is offered to the next player in the queue, for up to two minutes. Nobody is invited until all five have joined; then the player who waited longest leads, and clicks **Invite 4 players** to send the game's normal invites. Everyone else is told who will invite them, and the window says when the party is complete.

## Settings

PartyForge's settings are on the **Settings** tab of its window, opened by the tab, the gear button or `/pf settings`. Options > AddOns > PartyForge has a button that leads there. Changes are saved straight away; **Restore defaults** puts every setting back.

- **Look:** Automatic (EllesmereUI if it is loaded, otherwise ElvUI, otherwise the game's look), Forever (the game's own look), PartyForge (flat charcoal panels with an ember accent, drawn with the game's fonts and icons), EllesmereUI or ElvUI (listed only while that suite is loaded). EllesmereUI's per-addon skin setting still applies. A new look takes effect after a reload, which PartyForge offers to do. If a look raises an error, PartyForge stops using it for the session and falls back to the game's look.
- **Window scale** (70–130%; applied when you let go of the slider) and **Reset position** for the window's position and size.
- **Sources:** Group Finder results, the OpenGroup network, group posts in public chat, and groups from other shards (which arrive through the OpenGroup network). Turning one off removes its listings straight away. With the OpenGroup network off, PartyForge sends nothing to anyone, passes nothing on and ignores OpenGroup messages until it is turned back on. A source that is off shows as unavailable in the window's Sources filter.
- **Whispers:** reword the two whispers PartyForge writes for you: asking to join a group and inviting a player. `{activity}`, `{leader}`, `{level}`, `{spec}`, `{class}`, `{roles}` and `{me}` insert values (`{leader}` and `{roles}` when asking only); text in `[brackets]` is left out when a value inside it is missing, so `[ ({roles})]` disappears when no roles are known. Each message shows a preview with your own details and has a Reset. The default asking message is `Hi! I'd like to join your {activity} group. Level {level} {spec} {class}[ ({roles})].`
- **Role names:** the words PartyForge uses for the three roles on its screens and in its whispers: Tank, Tanking, Tanker or Prot; Healer, Heals, Heal or Healing; Damage, DPS or Damage dealer; or a name of your own (up to 20 characters).
- **Privacy:** whether to remember OpenGroup users between sessions (on by default; turning it off removes the saved list), and **Forget all** to drop every known user now.

## Installation

Copy the `PartyForge` folder into `World of Warcraft/_forever_/Interface/AddOns/`.

## Development

Tooling is pinned with Nix (flakes enabled):

```sh
nix develop
make check
```

`make check` runs luacheck, a StyLua format check, the busted test suite (Lua 5.1), and builds `dist/PartyForge-<version>.zip`. The archive contains only the files listed in `PartyForge.toc` plus the license, and the build fails if anything else ends up in it.

Individual targets: `make lint`, `make format`, `make format-check`, `make test`, `make package`.

## Diagnostics addon

`PartyForge_Diagnostics` is a separate development addon that records what the game client exposes to addons. It is never included in the release archive. `make package` also builds `dist/PartyForge-testers-<version>.zip` with both addons and a tester guide (`PartyForge_Diagnostics/TESTING.md`).

| Command | Effect |
|---|---|
| `/pfdiag inventory` | Records the client build, which group finder, chat and party APIs exist, and chat restriction state |
| `/pfdiag native on` / `off` | While on, each search you run in the game's group browser records, per result, whether each field was readable, empty or hidden, plus activity IDs, group size, listing age and assigned role counts |
| `/pfdiag native snapshot` | Records the same information for the group browser's current results immediately |
| `/pfdiag ping <Name>` / `party` / `raid` / `guild` | Sends a small addon message on the `PFDiag` prefix; other testers running the addon answer automatically. Records the send result and each reply's round-trip time |
| `/pfdiag party` | Opens a panel of party actions (invite, leave, ready check and answers, role, accept and decline invites), each also available one second after the click where relevant. Records the game events that follow each action, plus incoming invites and ready checks while the panel has been opened |
| `/pfdiag chatlog on` / `off` | While on, keeps the last 200 LookingForGroup and Trade lines with what PartyForge's chat reader made of them, without author names, for tuning the reader. `/pfdiag clear` deletes them |
| `/pfdiag catalog` | Records the game's Group Finder catalog (categories, activity groups, activities with names, sizes, level ranges and difficulty) and its classes, specializations and roles, plus your own available roles (and whether the game treats them as suggestions), class and level |
| `/pfdiag listings` | Shows the discovered listings (who, kind, activities, roles, title, note, age and source) and each source's state: Group Finder results kept, time since the search, whether reading is paused, failed searches, chat posts, and groups and posts reported from other shards |
| `/pfdiag listings log` | Records them and the source state without names or title and note text (statuses and lengths only) |
| `/pfdiag search [category]` | Asks the game's Group Finder to search a category (2 = dungeons by default, 114 = raids) from the slash command, and records over 5 seconds whether the call ran, whether results or a failure came back, and any action the game blocked |
| `/pfdiag og` | Shows the OpenGroup network state: shard, known users, listings, queue and message counts, ping replies |
| `/pfdiag og log` | Records that state, without OpenGroup users' names or listing titles and notes |
| `/pfdiag og ping <Name>` | Sends an OpenGroup ping; OpenGroup and PartyForge users reply |
| `/pfdiag opengroup on` / `off` | Counts messages received on the `OpenGroup` prefix by type, size and channel, without content or senders |
| `/pfdiag queue` | Shows the Dungeon Finder queue: whether you are queued, for what and as what, the hidden channel's state and send counts, the players heard, message counts and the group the match engine would make |
| `/pfdiag queue join <dungeon or id>, ...` / `leave` | Joins or leaves the queue from the command line, as the roles you would fill (those picked in the listing editor, or all your class plays) |
| `/pfdiag queue log` | Records the queue state without other players' names |
| `/pfdiag status` | Shows the number of stored entries |
| `/pfdiag clear` | Deletes stored entries |

The diagnostics addon does nothing until you type a command. It never searches, posts chat or performs party actions on its own; it only sends `PFDiag` addon messages for pings and their automatic replies. Entries include tester character names from pings, invites and ready checks. Group browser captures keep no player names, GUIDs or locations, and only the length of listing titles and notes. Up to 200 entries are kept in `WTF/Account/<account>/SavedVariables/PartyForge_Diagnostics.lua`, written when you log out or `/reload`.

## License

MIT. See [LICENSE](LICENSE).
