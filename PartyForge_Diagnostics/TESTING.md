# PartyForge tester guide

Thanks for helping. These tests check what WoW Forever lets addons do so that PartyForge can be designed around it. The diagnostics addon does nothing until you type a command, and party actions happen only when you click a button. Nothing searches, posts in chat or invites anyone on its own.

PartyForge itself takes part in the OpenGroup network, so OpenGroup users can find you without either of you changing anything. It exchanges invisible addon messages with OpenGroup and PartyForge users (your guild, group, friends, players they introduce, players near you and authors of group posts in public chat), and receives and passes on their group listings. If OpenGroup is also installed, PartyForge only listens.

## Install

1. Close the game.
2. Unzip into `World of Warcraft/_forever_/Interface/AddOns/` so you have `AddOns/PartyForge` and `AddOns/PartyForge_Diagnostics`.
3. Start the game and make sure both are enabled on the character select AddOns screen.

## What is recorded

Tests are saved in `WTF/Account/<account>/SavedVariables/PartyForge_Diagnostics.lua` when you log out or `/reload`. They include the client build, test results, timings, and the character names of testers involved in pings, invites and ready checks. Group browser captures record which fields were readable and the length of listing notes, not player names or note text. OpenGroup observation records only message types and sizes, and OpenGroup network snapshots record counts, shards, levels and versions, not the names of OpenGroup users; for listings they record shard, activity, size, hops, age and the length of the title and note, not the leader or the text. Chat messages are never recorded.

PartyForge keeps the OpenGroup and PartyForge users it has heard from (name, shard, level, version, last seen; up to a week) in `SavedVariables/PartyForge.lua` so it can reconnect next time, unless you turn that off in its settings. The same file keeps your PartyForge settings.

## Tests

Do these with at least one other tester. Use a partner on a different shard or server cluster if you can.

1. **Start clean:** `/pfdiag clear`, then `/pfdiag inventory`.
2. **Whisper ping:** `/pfdiag ping PartnerName` five times, a few seconds apart. Your partner does the same to you.
3. **Group pings:** in a party, `/pfdiag ping party` three times. In a guild, `/pfdiag ping guild` three times.
4. **Party actions:** `/pfdiag party` opens a small panel (Esc closes it). Type your partner's name in Target, then:
   - **Invite**; your partner accepts with Blizzard's normal popup. Leave the party.
   - **Invite in 1s**; note whether the invite arrives. Leave the party.
   - Your partner invites you; click **Accept invite** in the panel instead of the popup. Leave.
   - Your partner invites you; click **Accept invite in 1s**. Leave if it worked.
   - In a party of three or more: **Ready check**; one person answers Ready, one Not ready, one ignores it. Then try **Ready check in 1s**.
   - Click each **Role** button once.
5. **OpenGroup (optional):** `/pfdiag opengroup on`, play normally for 10 minutes or more, then `/pfdiag opengroup off`.
6. **OpenGroup network:** after a few minutes online, `/pfdiag og` shows your shard, how many OpenGroup users and listings PartyForge knows, its message counts and how many hellos it sent to possible users (nearby, chat, /who and others). If anyone on OpenGroup is advertising a group, it should appear in the listing lines. Check the shard matches the number after Trade or LookingForGroup in your chat. Then `/pfdiag og log`. `/pfdiag listings` shows the listings PartyForge has heard, and `/pfdiag listings log` records them without names or text. If your partner runs OpenGroup, `/pfdiag og ping PartnerName` and look for the reply in `/pfdiag og`.
7. **Game catalog:** open the game's Group Finder once, close it, then `/pfdiag catalog`. It records the dungeon list, group sizes, level ranges, classes and roles the game reports (no player names). If it says 0 activities, open the Group Finder and run it again.
8. **Group browser (optional):** search in the group browser, wait a few seconds, then `/pfdiag native snapshot`. If you are inside a dungeon, do it again there.
9. **Browser window:** `/pf` opens PartyForge's window. Check it lists groups from chat and, after you click its Search button, from the game's Group Finder, as cards under Groups and Players headers. Hover a card and check its details appear beside the window. Click Whisper on a card and check the chat box opens with a message to the leader without sending it. Collapse a header, try the filters and sort, resize and move the window, `/reload` and reopen it. Note anything that looks wrong, overlaps or shows a Lua error, with the UI suite you use (default, ElvUI or EllesmereUI).
10. **Settings:** click the gear on PartyForge's window (or `/pf settings`) and check the Settings tab opens. Open Options > AddOns > PartyForge and check its button closes Options and opens the Settings tab. Change Look to PartyForge, accept the reload, and check the window's new look; then try Forever and, if you use one, your UI suite. Drag the Window scale slider and let go, use its arrows, and click Reset position. Turn chat posts off and on, then OpenGroup network off and on, and check the window's Sources filter and status line follow. Under Whispers, check the previews show your own level, spec and class, and typing changes them. Reword the asking message and check a group card's Whisper uses it; then click its Reset. Click Restore defaults. Try opening the tab during combat. Note any Lua error or "action blocked" message.
11. **Your own listing:** with OpenGroup itself not installed, open PartyForge's window and check it opens on the Browse Groups tab, then click the Create Listing tab under the window. Check the roles your class can't play are greyed out and the note's info icon explains where notes show. Choose a dungeon, a role, a title and a note, and click Post. Check the green strip above the editor says you are listed and the tab now reads Edit Listing, then open the game's own Group Finder and check you appear there (without the note). A partner running PartyForge or OpenGroup should see your listing with its note within a few seconds. Switch to Browse Groups and back and check your changes are still there; change the note and click Update. Check Cancel takes you back to Browse Groups. Then join a group and check the strip no longer shows an OpenGroup listing and your partner's list drops you. Leave the group, post again and click Delist, and check you are gone from the game's Group Finder and from your partner's list. Run `/pfdiag og` while listed and once more after delisting, then `/pfdiag og log`. Note any Lua error or "action blocked" message.
12. **Asking to join:** needs a partner running PartyForge or OpenGroup, not in your group. Your partner forms a group of two and lists it (in PartyForge's Create Listing tab or OpenGroup). On your own, find their card in Browse Groups: it should say Ask to join. Click it, check the whisper box opens to the leader with your level, spec, class and roles (for example "Level 57 Holy Priest (Healer)"), and press Enter (with WIM, the message should appear in WIM's window for the leader). The button should now say Asked. If your partner runs PartyForge, they should get a chat line saying you ask to join, their listing tab should read Edit Listing (1), and the request should show at the top of that tab with Invite and Dismiss; Invite should send you a normal game invite. Run `/pfdiag og` on both sides and note whether the "your spec reads as" line names your spec correctly. Note any Lua error.
13. `/reload` and send the SavedVariables file above to the organiser.

`/pfdiag status` shows how many entries are stored (up to 200).
